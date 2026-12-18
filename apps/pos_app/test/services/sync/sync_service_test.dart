import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/services/sync/sync_service.dart';
import 'package:pos_app/services/sync/sync_status_store.dart';

void main() {
  group('SyncService', () {
    test('同步成功后记录对端向量与新鲜状态', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      appendEvents(server, 3);
      final pair = _MemoryChannelPair();
      final serverFuture = SyncServerSession(
        ledger: server,
        timeout: const Duration(seconds: 5),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(pair.server);
      var now = DateTime.utc(2026, 12, 13, 8);
      final service = SyncService(
        ledger: client,
        clock: () => now,
        clientFactory: () =>
            SyncClient(ledger: client, timeout: const Duration(seconds: 5)),
      );

      final result = await service.syncWith('peer-1', pair.client);
      await serverFuture;

      expect(result.received, 3);
      final status = service.statusFor('peer-1');
      expect(status.lastAttemptAt, now);
      expect(status.lastSuccessAt, now);
      expect(status.consecutiveFailures, 0);
      expect(status.lastError, isNull);
      expect(status.peerVector, <String, int>{'server-device': 3});
      expect(service.stateFor('peer-1', now: now), SyncLinkState.fresh);

      now = now.add(const Duration(minutes: 10));
      expect(service.stateFor('peer-1', now: now), SyncLinkState.stale);
    });

    test('同步失败后记录错误与连续失败次数', () async {
      final ledger = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final service = SyncService(ledger: ledger);
      final channel = _FailingChannel();

      await expectLater(
        service.syncWith('peer-2', channel),
        throwsA(isA<SyncException>()),
      );

      final status = service.statusFor('peer-2');
      expect(status.consecutiveFailures, 1);
      expect(status.lastError, contains('injected failure'));
      expect(service.stateFor('peer-2'), SyncLinkState.unreachable);
    });

    test('拉取不完整不记成功且累计失败次数', () async {
      final ledger = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final now = DateTime.utc(2026, 12, 13, 8);
      final service = SyncService(ledger: ledger, clock: () => now);
      final pair = _MemoryChannelPair();
      final serverFuture = _fakeServer(
        pair.server,
        remoteVector: const <String, int>{'server-device': 5},
      );

      final result = await service.syncWith('peer-3', pair.client);
      await serverFuture;

      expect(result.complete, isFalse);
      expect(result.missingPeerEvents, 5);
      final status = service.statusFor('peer-3');
      expect(status.lastSuccessAt, isNull);
      expect(status.lastFailureAt, now);
      expect(status.consecutiveFailures, 1);
      expect(status.lastError, contains('incomplete'));
      expect(service.stateFor('peer-3', now: now), SyncLinkState.unreachable);
    });

    test('事件被拒绝时记录 rejected 明细且不记成功', () async {
      final ledger = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final now = DateTime.utc(2026, 12, 13, 8);
      final service = SyncService(ledger: ledger, clock: () => now);
      final pair = _MemoryChannelPair();
      final foreign = LedgerEvent.create(
        storeId: 'other-store',
        deviceId: 'server-device',
        seq: 1,
        type: 'store.settings_updated',
        payload: <String, Object?>{
          'key': 'sync.test',
          'value': <String, Object?>{'index': 1},
          'operator_id': 'test',
        },
        now: DateTime.utc(2026, 1, 1),
      );
      final serverFuture = _fakeServer(
        pair.server,
        remoteVector: const <String, int>{'server-device': 1},
        events: <Map<String, Object?>>[foreign.toJson()],
      );

      final result = await service.syncWith('peer-4', pair.client);
      await serverFuture;

      expect(result.rejected, hasLength(1));
      final status = service.statusFor('peer-4');
      expect(status.lastSuccessAt, isNull);
      expect(status.lastRejected, hasLength(1));
      expect(status.lastError, contains('rejected'));
    });

    test('同步状态落盘，新实例启动后可恢复最后同步时间', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      appendEvents(server, 1);
      final pair = _MemoryChannelPair();
      final serverFuture = SyncServerSession(
        ledger: server,
        timeout: const Duration(seconds: 5),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(pair.server);
      var now = DateTime.utc(2026, 12, 18, 8);
      final store = _MemorySyncStatusStore();
      final service = SyncService(
        ledger: client,
        clock: () => now,
        clientFactory: () =>
            SyncClient(ledger: client, timeout: const Duration(seconds: 5)),
        statusStore: store,
      );

      await service.syncWith('peer-1', pair.client);
      await serverFuture;

      final restarted = SyncService(
        ledger: client,
        clock: () => now,
        statusStore: store,
      );
      await restarted.restoreStatuses();

      final status = restarted.statusFor('peer-1');
      expect(status.lastAttemptAt, now);
      expect(status.lastSuccessAt, now);
      expect(status.consecutiveFailures, 0);
      expect(status.peerVector, <String, int>{'server-device': 1});
      expect(restarted.stateFor('peer-1', now: now), SyncLinkState.fresh);

      now = now.add(const Duration(minutes: 10));
      expect(restarted.stateFor('peer-1', now: now), SyncLinkState.stale);
    });

    test('同步失败状态落盘后新实例恢复为连接失败', () async {
      final ledger = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final now = DateTime.utc(2026, 12, 18, 8);
      final store = _MemorySyncStatusStore();
      final service = SyncService(
        ledger: ledger,
        clock: () => now,
        statusStore: store,
      );

      await expectLater(
        service.syncWith('peer-2', _FailingChannel()),
        throwsA(isA<SyncException>()),
      );

      final restarted = SyncService(
        ledger: ledger,
        clock: () => now,
        statusStore: store,
      );
      await restarted.restoreStatuses();
      final status = restarted.statusFor('peer-2');
      expect(status.consecutiveFailures, 1);
      expect(status.lastError, contains('injected failure'));
      expect(restarted.stateFor('peer-2', now: now), SyncLinkState.unreachable);
    });

    test('损坏的状态文件不阻塞恢复，按初始状态处理', () async {
      final ledger = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final store = _MemorySyncStatusStore()..content = '{broken json';
      final service = SyncService(ledger: ledger, statusStore: store);

      await service.restoreStatuses();

      expect(service.peers, isEmpty);
    });

    test('SyncPeerStatus JSON 往返保留状态字段', () {
      final status = SyncPeerStatus(peerId: 'peer-1')
        ..lastAttemptAt = DateTime.utc(2026, 12, 18, 8)
        ..lastSuccessAt = DateTime.utc(2026, 12, 18, 8)
        ..lastFailureAt = DateTime.utc(2026, 12, 18, 8, 1)
        ..consecutiveFailures = 2
        ..lastError = '出错了'
        ..lastMissingPeerEvents = 3
        ..lastRejected = const <SyncRejectedEvent>[
          SyncRejectedEvent(
            eventId: 'event-1',
            code: 'rejected',
            message: '被拒绝',
          ),
        ]
        ..peerVector = <String, int>{'server-device': 2};

      final decoded = SyncPeerStatus.fromJson(status.toJson());

      expect(decoded.peerId, 'peer-1');
      expect(decoded.lastAttemptAt, status.lastAttemptAt);
      expect(decoded.lastSuccessAt, status.lastSuccessAt);
      expect(decoded.lastFailureAt, status.lastFailureAt);
      expect(decoded.consecutiveFailures, 2);
      expect(decoded.lastError, '出错了');
      expect(decoded.lastMissingPeerEvents, 3);
      expect(decoded.lastRejected, hasLength(1));
      expect(decoded.lastRejected.single.code, 'rejected');
      expect(decoded.peerVector, <String, int>{'server-device': 2});
    });
  });
}

Future<void> _fakeServer(
  SyncMessageChannel channel, {
  required Map<String, int> remoteVector,
  List<Map<String, Object?>> events = const <Map<String, Object?>>[],
}) async {
  final helloMessage = await channel.receive(
    timeout: const Duration(seconds: 5),
  );
  final hello = SyncHello.fromJson(helloMessage);
  await channel.send(
    SyncHello(
      sessionId: hello.sessionId,
      storeId: 'store-1',
      deviceId: 'server-device',
      vector: remoteVector,
      contiguousVector: remoteVector,
    ).toJson(),
  );
  await channel.send(<String, Object?>{
    'type': SyncMessageType.events,
    'session_id': hello.sessionId,
    'batch_index': 0,
    'events': events,
    'has_more': false,
  });
  await channel.send(<String, Object?>{
    'type': SyncMessageType.eventsDone,
    'session_id': hello.sessionId,
    'batch_count': 1,
    'event_count': events.length,
  });
  while (true) {
    final message = await channel.receive(timeout: const Duration(seconds: 5));
    if (message['type'] == SyncMessageType.pushDone) {
      break;
    }
  }
  await channel.send(
    SyncAck(
      sessionId: hello.sessionId,
      vector: const <String, int>{},
      accepted: 0,
      duplicates: 0,
      rejected: const <SyncRejectedEvent>[],
    ).toJson(),
  );
}

void appendEvents(MemorySyncLedger ledger, int count) {
  ledger.appendBatch(<LedgerEvent>[
    for (var index = 1; index <= count; index++)
      LedgerEvent.create(
        storeId: ledger.storeId,
        deviceId: ledger.deviceId,
        seq: index,
        type: 'store.settings_updated',
        payload: <String, Object?>{
          'key': 'sync.test',
          'value': <String, Object?>{'index': index},
          'operator_id': 'test',
        },
        now: DateTime.utc(2026, 1, 1).add(Duration(milliseconds: index)),
      ),
  ]);
}

final class _MemoryChannelPair {
  _MemoryChannelPair() {
    client = _MemoryChannel();
    server = _MemoryChannel();
    client.peer = server;
    server.peer = client;
  }

  late final _MemoryChannel client;
  late final _MemoryChannel server;
}

final class _MemoryChannel implements SyncMessageChannel {
  _MemoryChannel? peer;
  final List<Map<String, Object?>> _inbox = <Map<String, Object?>>[];
  Completer<void>? _signal;
  bool _closed = false;

  @override
  Future<void> send(Map<String, Object?> message) async {
    final target = peer;
    if (_closed || target == null) {
      throw const SyncException(
        SyncErrorCode.transportClosed,
        'channel closed',
      );
    }
    target._inbox.add(Map<String, Object?>.from(message));
    target._wake();
  }

  @override
  Future<Map<String, Object?>> receive({Duration? timeout}) async {
    while (_inbox.isEmpty) {
      if (_closed) {
        throw const SyncException(
          SyncErrorCode.transportClosed,
          'channel closed',
        );
      }
      final signal = _signal ??= Completer<void>();
      if (timeout == null) {
        await signal.future;
      } else {
        await signal.future.timeout(
          timeout,
          onTimeout: () {
            if (identical(_signal, signal)) {
              _signal = null;
            }
            throw const SyncException(
              SyncErrorCode.transportClosed,
              'channel receive timed out',
            );
          },
        );
      }
    }
    return _inbox.removeAt(0);
  }

  void _wake() {
    final signal = _signal;
    if (signal != null && !signal.isCompleted) {
      signal.complete();
    }
    _signal = null;
  }

  @override
  Future<void> close() async {
    _closed = true;
    _wake();
    final target = peer;
    if (target != null && !target._closed) {
      target._closed = true;
      target._wake();
    }
  }
}

final class _FailingChannel implements SyncMessageChannel {
  @override
  Future<void> send(Map<String, Object?> message) {
    throw const SyncException(
      SyncErrorCode.transportClosed,
      'injected failure',
    );
  }

  @override
  Future<Map<String, Object?>> receive({Duration? timeout}) {
    throw const SyncException(
      SyncErrorCode.transportClosed,
      'injected failure',
    );
  }

  @override
  Future<void> close() async {}
}

final class _MemorySyncStatusStore implements SyncStatusStore {
  String? content;

  @override
  Future<String?> read() async => content;

  @override
  Future<void> write(String content) async {
    this.content = content;
  }
}
