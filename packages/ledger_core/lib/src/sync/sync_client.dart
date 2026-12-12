import 'dart:async';

import '../event.dart';
import '../simulation/simulated_ledger.dart' show VersionVector;
import 'sync_channel.dart';
import 'sync_ledger.dart';
import 'sync_protocol.dart';

/// 同步会话发起方（客户端）。
///
/// 流程：交换 Hello → 可选快照回拉 → 分批拉取对端缺失事件 → 分批推送
/// 本端缺失事件 → 接收 Ack。协议层只依赖 [SyncMessageChannel] 与
/// [SyncLedger]，传输与存储均可替换。
final class SyncClient {
  SyncClient({
    required SyncLedger ledger,
    this.batchSize = 500,
    this.protocolVersion = syncProtocolVersion,
    this.timeout = const Duration(seconds: 30),
    String Function()? sessionIdFactory,
  }) : _ledger = ledger,
       _sessionIdFactory = sessionIdFactory ?? _defaultSessionId;

  final SyncLedger _ledger;
  final int batchSize;
  final int protocolVersion;
  final Duration timeout;
  final String Function() _sessionIdFactory;

  /// 执行一次完整同步；传输或协议错误抛出 [SyncException]。
  Future<SyncResult> sync(SyncMessageChannel channel) async {
    final stopwatch = Stopwatch()..start();
    final sessionId = _sessionIdFactory();
    try {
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

      var message = await _receive(channel);
      _throwIfError(message);
      _expectType(message, SyncMessageType.hello);
      final remoteHello = SyncHello.fromJson(message);
      remoteHello.ensureCompatible(localProtocolVersion: protocolVersion);
      if (remoteHello.storeId != _ledger.storeId) {
        throw SyncException(
          SyncErrorCode.storeMismatch,
          'store mismatch: local ${_ledger.storeId}, '
          'remote ${remoteHello.storeId}',
          details: <String, Object?>{
            'local_store_id': _ledger.storeId,
            'remote_store_id': remoteHello.storeId,
          },
        );
      }
      if (remoteHello.sessionId != sessionId) {
        throw SyncException(
          SyncErrorCode.malformedMessage,
          'hello session_id mismatch: expected $sessionId, '
          'got ${remoteHello.sessionId}',
        );
      }

      var snapshotApplied = false;
      var received = 0;
      var duplicateEvents = 0;
      var pullBatches = 0;

      message = await _receive(channel);
      _throwIfError(message);
      if (_typeOf(message) == SyncMessageType.snapshot) {
        final snapshotMessage = SyncSnapshotMessage.fromJson(message);
        if (snapshotMessage.sessionId != sessionId) {
          throw SyncException(
            SyncErrorCode.malformedMessage,
            'snapshot session_id mismatch',
          );
        }
        _ledger.restoreSnapshot(snapshotMessage.snapshot);
        snapshotApplied = true;
        message = await _receive(channel);
        _throwIfError(message);
      }

      while (_typeOf(message) == SyncMessageType.events) {
        final batch = SyncBatch.fromJson(message, expectedSessionId: sessionId);
        final inserted = _ledger.appendBatch(batch.events);
        received += inserted;
        duplicateEvents += batch.events.length - inserted;
        pullBatches++;
        message = await _receive(channel);
        _throwIfError(message);
      }
      if (_typeOf(message) != SyncMessageType.eventsDone) {
        throw SyncException(
          SyncErrorCode.unexpectedMessage,
          'expected ${SyncMessageType.eventsDone}, '
          'got ${_typeOf(message)}',
        );
      }
      final eventsDone = SyncEventsDone.fromJson(message);
      if (eventsDone.sessionId != sessionId) {
        throw const SyncException(
          SyncErrorCode.malformedMessage,
          'events_done session_id mismatch',
        );
      }

      final localVector = _ledger.currentVector();
      var missingPeerEvents = 0;
      for (final entry in remoteHello.vector.entries) {
        final missing = entry.value - (localVector[entry.key] ?? 0);
        if (missing > 0) {
          missingPeerEvents += missing;
        }
      }
      final pullComplete = missingPeerEvents == 0;

      var sent = 0;
      var pushBatches = 0;
      final cursor = Map<String, int>.from(remoteHello.vector);
      var events = _ledger.eventsAfter(cursor, limit: batchSize);
      var batchIndex = 0;
      while (events.isNotEmpty) {
        _advanceCursor(cursor, events);
        final next = _ledger.eventsAfter(cursor, limit: batchSize);
        await channel.send(
          SyncBatch(
            sessionId: sessionId,
            batchIndex: batchIndex,
            events: events,
            hasMore: next.isNotEmpty,
          ).toJson(type: SyncMessageType.pushEvents),
        );
        sent += events.length;
        pushBatches++;
        batchIndex++;
        events = next;
      }
      await channel.send(<String, Object?>{
        'type': SyncMessageType.pushDone,
        'session_id': sessionId,
      });

      message = await _receive(channel);
      _throwIfError(message);
      _expectType(message, SyncMessageType.ack);
      final ack = SyncAck.fromJson(message);
      if (ack.sessionId != sessionId) {
        throw const SyncException(
          SyncErrorCode.malformedMessage,
          'ack session_id mismatch',
        );
      }
      duplicateEvents += ack.duplicates;

      stopwatch.stop();
      return SyncResult(
        sessionId: sessionId,
        received: received,
        sent: sent,
        duplicateEvents: duplicateEvents,
        rejected: ack.rejected,
        pullBatches: pullBatches,
        pushBatches: pushBatches,
        snapshotApplied: snapshotApplied,
        complete: pullComplete && ack.rejected.isEmpty,
        peerVector: Map<String, int>.unmodifiable(remoteHello.vector),
        missingPeerEvents: missingPeerEvents,
        duration: stopwatch.elapsed,
      );
    } on TimeoutException catch (error) {
      throw SyncException(
        SyncErrorCode.transportClosed,
        'sync timed out: $error',
      );
    } finally {
      try {
        await channel.close();
      } on Object {
        // 通道可能已被对端关闭；关闭失败不影响同步结果。
      }
    }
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

  static void _throwIfError(Map<String, Object?> message) {
    if (_typeOf(message) == SyncMessageType.error) {
      throw syncExceptionFromMessage(message);
    }
  }

  static void _expectType(Map<String, Object?> message, String expected) {
    if (_typeOf(message) != expected) {
      throw SyncException(
        SyncErrorCode.unexpectedMessage,
        'expected $expected, got ${_typeOf(message)}',
      );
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

  static int _sessionCounter = 0;

  static String _defaultSessionId() {
    final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
    return 'sync-$stamp-${_sessionCounter++}';
  }
}
