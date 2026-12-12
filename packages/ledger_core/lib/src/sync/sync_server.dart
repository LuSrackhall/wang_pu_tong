import 'dart:async';

import '../event.dart';
import '../hlc.dart';
import '../simulation/simulated_ledger.dart' show VersionVector;
import 'sync_channel.dart';
import 'sync_ledger.dart';
import 'sync_protocol.dart';
import 'sync_vector.dart';

/// 快照回拉策略。
///
/// 新设备（空版本向量）或落后超过事件数/时间阈值时，由服务端在 Hello
/// 之后先发送投影快照，再发送快照向量之后的事件。
final class SyncSnapshotPolicy {
  const SyncSnapshotPolicy({
    this.snapshotEventThreshold = 100000,
    this.snapshotMaxAge = const Duration(days: 30),
    this.snapshotOnEmptyPeer = true,
  });

  /// 关闭快照回拉（仅传输事件）。
  static const SyncSnapshotPolicy disabled = SyncSnapshotPolicy(
    snapshotEventThreshold: -1,
    snapshotMaxAge: Duration.zero,
    snapshotOnEmptyPeer: false,
  );

  /// 落后事件数超过该值时发送快照；负数表示不按数量触发。
  final int snapshotEventThreshold;

  /// 对端 HLC 水位落后超过该时长时发送快照。
  final Duration snapshotMaxAge;

  /// 对端是空账本（新设备）时是否发送快照。
  final bool snapshotOnEmptyPeer;

  /// 判断是否需要向对端发送快照。
  bool shouldSendSnapshot({
    required SyncLedger ledger,
    required VersionVector peerVector,
    required Hlc? peerWatermark,
    DateTime? now,
  }) {
    final localWatermark = ledger.currentHlcWatermark();
    if (localWatermark == null) {
      return false;
    }
    if (snapshotOnEmptyPeer && peerVector.isEmpty) {
      return true;
    }
    if (snapshotEventThreshold >= 0) {
      var missingEvents = 0;
      for (final entry in ledger.currentVector().entries) {
        final peerSeq = peerVector[entry.key] ?? 0;
        final delta = entry.value - peerSeq;
        if (delta > 0) {
          missingEvents += delta;
        }
      }
      if (missingEvents > snapshotEventThreshold) {
        return true;
      }
    }
    if (peerWatermark != null && snapshotMaxAge > Duration.zero) {
      final nowMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
      final lagMs = nowMs - peerWatermark.physical;
      if (lagMs > snapshotMaxAge.inMilliseconds) {
        return true;
      }
    }
    return false;
  }
}

/// 服务端处理一次同步会话的结果。
final class SyncServerOutcome {
  const SyncServerOutcome({
    required this.sessionId,
    required this.sent,
    required this.accepted,
    required this.duplicates,
    required this.rejected,
    required this.snapshotSent,
    this.failure,
  });

  final String sessionId;

  /// 拉取阶段发送给对端的事件数。
  final int sent;

  /// 推送阶段接受的事件数。
  final int accepted;

  /// 推送阶段重复事件数。
  final int duplicates;

  /// 推送阶段拒绝的事件。
  final List<SyncRejectedEvent> rejected;

  final bool snapshotSent;

  /// 协议失败原因；成功时为 null。
  final SyncException? failure;
}

/// 同步会话应答方（服务端）。
///
/// 不绑定具体传输：每次连接由传输层创建 [SyncMessageChannel] 后调用
/// [serve]。多连接并发由传输层负责。
final class SyncServerSession {
  SyncServerSession({
    required SyncLedger ledger,
    this.batchSize = 500,
    this.protocolVersion = syncProtocolVersion,
    this.timeout = const Duration(seconds: 30),
    this.snapshotPolicy = const SyncSnapshotPolicy(),
  }) : _ledger = ledger;

  final SyncLedger _ledger;
  final int batchSize;
  final int protocolVersion;
  final Duration timeout;
  final SyncSnapshotPolicy snapshotPolicy;

  /// 处理一次同步会话，直到 Ack 或协议错误。
  Future<SyncServerOutcome> serve(SyncMessageChannel channel) async {
    var sessionId = '';
    try {
      final first = await _receive(channel);
      _throwIfError(first);
      if (_typeOf(first) != SyncMessageType.hello) {
        throw SyncException(
          SyncErrorCode.unexpectedMessage,
          'expected ${SyncMessageType.hello}, got ${_typeOf(first)}',
        );
      }
      final hello = SyncHello.fromJson(first);
      sessionId = hello.sessionId;
      hello.ensureCompatible(localProtocolVersion: protocolVersion);
      if (hello.storeId != _ledger.storeId) {
        throw SyncException(
          SyncErrorCode.storeMismatch,
          'store mismatch: local ${_ledger.storeId}, '
          'remote ${hello.storeId}',
          details: <String, Object?>{
            'local_store_id': _ledger.storeId,
            'remote_store_id': hello.storeId,
          },
        );
      }

      await channel.send(
        SyncHello(
          sessionId: sessionId,
          storeId: _ledger.storeId,
          deviceId: _ledger.deviceId,
          protocolVersion: protocolVersion,
          vector: _ledger.currentVector(),
          hlcWatermark: _ledger.currentHlcWatermark(),
        ).toJson(),
      );

      var cursor = Map<String, int>.from(hello.vector);
      var snapshotSent = false;
      final shouldSendSnapshot =
          hello.snapshotSupported &&
          snapshotPolicy.shouldSendSnapshot(
            ledger: _ledger,
            peerVector: hello.vector,
            peerWatermark: hello.hlcWatermark,
          );
      final snapshot = shouldSendSnapshot ? _ledger.latestSnapshot() : null;
      if (snapshot != null) {
        await channel.send(
          SyncSnapshotMessage(
            sessionId: sessionId,
            snapshot: snapshot,
          ).toJson(),
        );
        cursor = mergeSyncVectors(cursor, snapshot.vector);
        snapshotSent = true;
      }
      final sent = await _sendEventBatches(
        channel: channel,
        sessionId: sessionId,
        cursor: cursor,
      );

      var accepted = 0;
      var duplicates = 0;
      final rejected = <SyncRejectedEvent>[];
      while (true) {
        final message = await _receive(channel);
        _throwIfError(message);
        final type = _typeOf(message);
        if (type == SyncMessageType.pushEvents) {
          final rawEvents = _parsePushBatch(message, sessionId);
          final result = _appendPushedEvents(rawEvents);
          accepted += result.accepted;
          duplicates += result.duplicates;
          rejected.addAll(result.rejected);
        } else if (type == SyncMessageType.pushDone) {
          if (message['session_id'] != sessionId) {
            throw const SyncException(
              SyncErrorCode.malformedMessage,
              'push_done session_id mismatch',
            );
          }
          await channel.send(
            SyncAck(
              sessionId: sessionId,
              vector: _ledger.currentVector(),
              accepted: accepted,
              duplicates: duplicates,
              rejected: List<SyncRejectedEvent>.unmodifiable(rejected),
            ).toJson(),
          );
          return SyncServerOutcome(
            sessionId: sessionId,
            sent: sent,
            accepted: accepted,
            duplicates: duplicates,
            rejected: List<SyncRejectedEvent>.unmodifiable(rejected),
            snapshotSent: snapshotSent,
          );
        } else {
          throw SyncException(
            SyncErrorCode.unexpectedMessage,
            'expected ${SyncMessageType.pushEvents} or '
            '${SyncMessageType.pushDone}, got $type',
          );
        }
      }
    } on SyncException catch (error) {
      await _trySendError(channel, sessionId, error);
      return SyncServerOutcome(
        sessionId: sessionId,
        sent: 0,
        accepted: 0,
        duplicates: 0,
        rejected: const <SyncRejectedEvent>[],
        snapshotSent: false,
        failure: error,
      );
    } on Object catch (error) {
      final failure = SyncException(
        SyncErrorCode.remoteError,
        'server sync failed: $error',
      );
      await _trySendError(channel, sessionId, failure);
      return SyncServerOutcome(
        sessionId: sessionId,
        sent: 0,
        accepted: 0,
        duplicates: 0,
        rejected: const <SyncRejectedEvent>[],
        snapshotSent: false,
        failure: failure,
      );
    }
  }

  Future<int> _sendEventBatches({
    required SyncMessageChannel channel,
    required String sessionId,
    required VersionVector cursor,
  }) async {
    var batchIndex = 0;
    var sent = 0;
    var events = _ledger.eventsAfter(cursor, limit: batchSize);
    while (events.isNotEmpty) {
      _advanceCursor(cursor, events);
      final next = _ledger.eventsAfter(cursor, limit: batchSize);
      await channel.send(
        SyncBatch(
          sessionId: sessionId,
          batchIndex: batchIndex,
          events: events,
          hasMore: next.isNotEmpty,
        ).toJson(type: SyncMessageType.events),
      );
      sent += events.length;
      batchIndex++;
      events = next;
    }
    await channel.send(
      SyncEventsDone(
        sessionId: sessionId,
        batchCount: batchIndex,
        eventCount: sent,
      ).toJson(),
    );
    return sent;
  }

  List<Map<String, Object?>> _parsePushBatch(
    Map<String, Object?> message,
    String sessionId,
  ) {
    if (message['session_id'] != sessionId) {
      throw const SyncException(
        SyncErrorCode.malformedMessage,
        'push_events session_id mismatch',
      );
    }
    final rawEvents = message['events'];
    if (rawEvents is! List) {
      throw const SyncException(
        SyncErrorCode.malformedMessage,
        'push_events events must be a list',
      );
    }
    return <Map<String, Object?>>[
      for (final raw in rawEvents)
        if (raw is Map)
          Map<String, Object?>.from(raw)
        else
          throw const SyncException(
            SyncErrorCode.malformedMessage,
            'push event entries must be maps',
          ),
    ];
  }

  _AppendPushedEventsResult _appendPushedEvents(
    List<Map<String, Object?>> rawEvents,
  ) {
    final accepted = <LedgerEvent>[];
    final rejected = <SyncRejectedEvent>[];
    for (final raw in rawEvents) {
      final eventId = raw['event_id'] is String
          ? raw['event_id']! as String
          : '';
      if (raw['store_id'] != _ledger.storeId) {
        rejected.add(
          SyncRejectedEvent(
            eventId: eventId,
            code: SyncErrorCode.foreignStoreEvent.wireName,
            message:
                'event $eventId belongs to store '
                '${raw['store_id']}, expected ${_ledger.storeId}',
          ),
        );
        continue;
      }
      final schemaVersion = raw['schema_version'];
      if (schemaVersion is! int ||
          !EventSchemaRegistry.isSupportedSchemaVersion(schemaVersion)) {
        rejected.add(
          SyncRejectedEvent(
            eventId: eventId,
            code: SyncErrorCode.unsupportedSchemaVersion.wireName,
            message:
                'event $eventId uses unsupported schema version '
                '$schemaVersion (supported: 1..$supportedEventSchemaVersion)',
          ),
        );
        continue;
      }
      try {
        accepted.add(LedgerEvent.fromJson(raw));
      } on UnknownEventTypeException catch (error) {
        rejected.add(
          SyncRejectedEvent(
            eventId: eventId,
            code: SyncErrorCode.unsupportedEventType.wireName,
            message: error.message,
          ),
        );
      } on FormatException catch (error) {
        rejected.add(
          SyncRejectedEvent(
            eventId: eventId,
            code: SyncErrorCode.malformedMessage.wireName,
            message: 'malformed event: ${error.message}',
          ),
        );
      }
    }
    final inserted = _ledger.appendBatch(accepted);
    return _AppendPushedEventsResult(
      accepted: inserted,
      duplicates: accepted.length - inserted,
      rejected: rejected,
    );
  }

  Future<Map<String, Object?>> _receive(SyncMessageChannel channel) async {
    try {
      return await channel.receive(timeout: timeout);
    } on SyncException {
      rethrow;
    } on TimeoutException catch (error) {
      throw SyncException(
        SyncErrorCode.transportClosed,
        'timed out waiting for sync message: $error',
      );
    } on Object catch (error) {
      throw SyncException(
        SyncErrorCode.transportClosed,
        'sync transport failed: $error',
      );
    }
  }

  Future<void> _trySendError(
    SyncMessageChannel channel,
    String sessionId,
    SyncException error,
  ) async {
    try {
      await channel.send(<String, Object?>{
        'type': SyncMessageType.error,
        if (sessionId.isNotEmpty) 'session_id': sessionId,
        'code': error.code.wireName,
        'message': error.message,
      });
    } on Object {
      // 对端可能已断开；错误无法送达时忽略。
    }
  }

  static void _throwIfError(Map<String, Object?> message) {
    if (_typeOf(message) == SyncMessageType.error) {
      throw syncExceptionFromMessage(message);
    }
  }

  static String _typeOf(Map<String, Object?> message) {
    final value = message['type'];
    return value is String ? value : '';
  }

  static void _advanceCursor(VersionVector cursor, List<LedgerEvent> events) {
    for (final event in events) {
      final current = cursor[event.deviceId] ?? 0;
      if (event.seq > current) {
        cursor[event.deviceId] = event.seq;
      }
    }
  }
}

final class _AppendPushedEventsResult {
  const _AppendPushedEventsResult({
    required this.accepted,
    required this.duplicates,
    required this.rejected,
  });

  final int accepted;
  final int duplicates;
  final List<SyncRejectedEvent> rejected;
}
