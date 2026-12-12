import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../device/device_identity.dart';
import '../event.dart';
import '../simulation/simulated_ledger.dart' show VersionVector;
import 'sync_channel.dart';
import 'sync_ledger.dart';
import 'sync_protocol.dart';

/// 同步会话发起方（客户端）。
///
/// 流程：交换 Hello（可携带 Ed25519 签名）→ 可选快照回拉 → 分批拉取
/// 对端缺失事件（含缺口补拉）→ 分批推送本端缺失事件 → 接收 Ack。
/// 协议层只依赖 [SyncMessageChannel] 与 [SyncLedger]，传输与存储均可替换。
final class SyncClient {
  SyncClient({
    required SyncLedger ledger,
    this.batchSize = 500,
    this.protocolVersion = syncProtocolVersion,
    this.timeout = const Duration(seconds: 30),
    String Function()? sessionIdFactory,
    this.deviceKeyPair,
    this.expectedPeerDeviceId,
    this.expectedPeerPublicKey,
    DateTime Function()? clock,
  }) : _ledger = ledger,
       _sessionIdFactory = sessionIdFactory ?? _defaultSessionId,
       _clock = clock ?? DateTime.now;

  final SyncLedger _ledger;
  final int batchSize;
  final int protocolVersion;
  final Duration timeout;
  final String Function() _sessionIdFactory;

  /// 本机设备密钥对；提供时 Hello 会携带签名。
  final DeviceKeyPair? deviceKeyPair;

  /// 期望的对端设备 ID；非空时校验远端 Hello。
  final String? expectedPeerDeviceId;

  /// 期望的对端公钥（base64url）；非空时校验远端 Hello 签名。
  final String? expectedPeerPublicKey;

  final DateTime Function() _clock;

  /// 握手签名允许的时间偏差。
  static const Duration clockSkewTolerance = Duration(minutes: 5);

  /// 执行一次完整同步；传输或协议错误抛出 [SyncException]。
  Future<SyncResult> sync(SyncMessageChannel channel) async {
    final stopwatch = Stopwatch()..start();
    final sessionId = _sessionIdFactory();
    try {
      await channel.send(await _buildHello(sessionId));

      var message = await _receive(channel);
      _throwIfError(message);
      _expectType(message, SyncMessageType.hello);
      final remoteHello = SyncHello.fromJson(message);
      remoteHello.ensureCompatible(localProtocolVersion: protocolVersion);
      await _validateRemoteHello(remoteHello, sessionId);

      var snapshotApplied = false;
      var received = 0;
      var duplicateEvents = 0;
      var pullBatches = 0;
      final pullRejected = <SyncRejectedEvent>[];

      message = await _receive(channel);
      _throwIfError(message);
      if (_typeOf(message) == SyncMessageType.snapshot) {
        final snapshotMessage = SyncSnapshotMessage.fromJson(message);
        if (snapshotMessage.sessionId != sessionId) {
          throw const SyncException(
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
        final batch = SyncBatch.fromJson(
          message,
          expectedSessionId: sessionId,
          storeId: _ledger.storeId,
        );
        // 乱序/重复批次由账本的缺口模型与 event_id 幂等语义吸收：
        // 高段先到会记录缺口，低段随后到达即回填；重复批次不重复计账。
        final inserted = _ledger.appendBatch(batch.events);
        received += inserted;
        duplicateEvents += batch.events.length - inserted;
        pullRejected.addAll(batch.rejected);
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

      final missingRanges = _computeMissingRanges(
        remoteHello,
        _ledger.contiguousVector(),
      );
      var missingPeerEvents = 0;
      for (final gap in missingRanges) {
        missingPeerEvents += gap.length;
      }
      final pullComplete = missingPeerEvents == 0;

      var sent = 0;
      var pushBatches = 0;
      final cursor = Map<String, int>.from(remoteHello.contiguousVector);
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

      final rejected = <SyncRejectedEvent>[...pullRejected, ...ack.rejected];

      stopwatch.stop();
      return SyncResult(
        sessionId: sessionId,
        received: received,
        sent: sent,
        duplicateEvents: duplicateEvents,
        rejected: List<SyncRejectedEvent>.unmodifiable(rejected),
        pullBatches: pullBatches,
        pushBatches: pushBatches,
        snapshotApplied: snapshotApplied,
        complete: pullComplete && rejected.isEmpty,
        peerVector: Map<String, int>.unmodifiable(remoteHello.vector),
        missingPeerEvents: missingPeerEvents,
        missingRanges: List<SyncSeqGap>.unmodifiable(missingRanges),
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

  Future<Map<String, Object?>> _buildHello(String sessionId) async {
    final keyPair = deviceKeyPair;
    String? publicKey;
    int? timestamp;
    String? nonce;
    String? signature;
    if (keyPair != null) {
      timestamp = _clock().millisecondsSinceEpoch;
      nonce = _newNonce();
      signature = await keyPair.sign(
        utf8.encode(
          syncHelloSigningMessage(
            sessionId: sessionId,
            storeId: _ledger.storeId,
            deviceId: _ledger.deviceId,
            timestamp: timestamp,
            nonce: nonce,
          ),
        ),
      );
      publicKey = keyPair.publicKey;
    }
    return SyncHello(
      sessionId: sessionId,
      storeId: _ledger.storeId,
      deviceId: _ledger.deviceId,
      protocolVersion: protocolVersion,
      vector: _ledger.currentVector(),
      contiguousVector: _ledger.contiguousVector(),
      gaps: _flattenGaps(_ledger.gapRanges()),
      hlcWatermark: _ledger.currentHlcWatermark(),
      publicKey: publicKey,
      timestamp: timestamp,
      nonce: nonce,
      signature: signature,
    ).toJson();
  }

  Future<void> _validateRemoteHello(
    SyncHello remoteHello,
    String sessionId,
  ) async {
    if (remoteHello.sessionId != sessionId) {
      throw SyncException(
        SyncErrorCode.malformedMessage,
        'hello session_id mismatch: expected $sessionId, '
        'got ${remoteHello.sessionId}',
      );
    }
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
    final expectedDeviceId = expectedPeerDeviceId;
    if (expectedDeviceId != null && remoteHello.deviceId != expectedDeviceId) {
      throw SyncException(
        SyncErrorCode.deviceMismatch,
        'peer device mismatch: expected $expectedDeviceId, '
        'got ${remoteHello.deviceId}',
      );
    }
    final expectedPublicKey = expectedPeerPublicKey;
    if (expectedPublicKey != null) {
      if (remoteHello.publicKey != expectedPublicKey) {
        throw const SyncException(
          SyncErrorCode.deviceMismatch,
          'peer public key does not match the paired device',
        );
      }
      await _verifyHelloSignature(remoteHello, expectedPublicKey);
    }
  }

  Future<void> _verifyHelloSignature(SyncHello hello, String publicKey) async {
    final timestamp = hello.timestamp;
    final nonce = hello.nonce;
    final signature = hello.signature;
    if (timestamp == null || nonce == null || signature == null) {
      throw const SyncException(
        SyncErrorCode.invalidSignature,
        'peer hello is not signed',
      );
    }
    final nowMs = _clock().millisecondsSinceEpoch;
    if ((nowMs - timestamp).abs() > clockSkewTolerance.inMilliseconds) {
      throw const SyncException(
        SyncErrorCode.invalidSignature,
        'peer hello timestamp is outside the allowed clock skew',
      );
    }
    final message = utf8.encode(
      syncHelloSigningMessage(
        sessionId: hello.sessionId,
        storeId: hello.storeId,
        deviceId: hello.deviceId,
        timestamp: timestamp,
        nonce: nonce,
      ),
    );
    final valid = await verifyDeviceSignature(
      publicKey: publicKey,
      message: message,
      signature: signature,
    );
    if (!valid) {
      throw const SyncException(
        SyncErrorCode.invalidSignature,
        'peer hello signature verification failed',
      );
    }
  }

  static List<SyncSeqGap> _flattenGaps(Map<String, List<SyncSeqGap>> ranges) {
    return <SyncSeqGap>[for (final entries in ranges.values) ...entries];
  }

  static List<SyncSeqGap> _computeMissingRanges(
    SyncHello remoteHello,
    VersionVector localContiguous,
  ) {
    final devices = <String>{
      ...remoteHello.vector.keys,
      ...remoteHello.contiguousVector.keys,
    };
    final result = <SyncSeqGap>[];
    for (final deviceId in devices) {
      final remoteMax = max(
        remoteHello.vector[deviceId] ?? 0,
        remoteHello.contiguousVector[deviceId] ?? 0,
      );
      final localSeq = localContiguous[deviceId] ?? 0;
      if (remoteMax <= localSeq) {
        continue;
      }
      var ranges = <List<int>>[
        <int>[localSeq + 1, remoteMax],
      ];
      for (final gap in remoteHello.gaps) {
        if (gap.deviceId != deviceId) {
          continue;
        }
        ranges = _subtractRange(ranges, gap.startSeq, gap.endSeq);
      }
      for (final range in ranges) {
        result.add(
          SyncSeqGap(deviceId: deviceId, startSeq: range[0], endSeq: range[1]),
        );
      }
    }
    return result;
  }

  static List<List<int>> _subtractRange(
    List<List<int>> ranges,
    int startSeq,
    int endSeq,
  ) {
    final result = <List<int>>[];
    for (final range in ranges) {
      final start = range[0];
      final end = range[1];
      if (end < startSeq || start > endSeq) {
        result.add(range);
        continue;
      }
      if (start < startSeq) {
        result.add(<int>[start, startSeq - 1]);
      }
      if (end > endSeq) {
        result.add(<int>[endSeq + 1, end]);
      }
    }
    return result;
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

  static String _newNonce() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  static int _sessionCounter = 0;

  static String _defaultSessionId() {
    final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
    return 'sync-$stamp-${_sessionCounter++}';
  }
}
