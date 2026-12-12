import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/services/sync/sync_service.dart';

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
  });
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
