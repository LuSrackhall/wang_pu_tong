import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/services/sync/sqlite_sync_ledger.dart';

void main() {
  test('SQLite 账本完成快照恢复并按版本向量补齐尾部事件', () async {
    final serverStore = SqliteEventStore(openInMemoryLedgerDatabase())
      ..setMeta('store_id', 'store-1')
      ..setMeta('device_id', 'server-device');
    final clientStore = SqliteEventStore(openInMemoryLedgerDatabase())
      ..setMeta('store_id', 'store-1')
      ..setMeta('device_id', 'client-device');
    addTearDown(() {
      serverStore.close();
      clientStore.close();
    });
    for (var index = 0; index < 60; index++) {
      serverStore.appendNew(
        storeId: 'store-1',
        deviceId: 'server-device',
        type: 'store.settings_updated',
        payload: <String, Object?>{
          'key': 'sync.test',
          'value': <String, Object?>{'index': index},
          'operator_id': 'test',
        },
      );
    }
    final serverLedger = SqliteSyncLedger.fromEventStore(serverStore);
    final clientLedger = SqliteSyncLedger.fromEventStore(clientStore);
    const policy = SyncSnapshotPolicy(
      snapshotEventThreshold: 10,
      snapshotMaxAge: Duration(days: 3650),
    );

    final firstPair = _MemoryChannelPair();
    final firstServer = SyncServerSession(
      ledger: serverLedger,
      timeout: const Duration(seconds: 10),
      snapshotPolicy: policy,
    ).serve(firstPair.server);
    final first = await SyncClient(
      ledger: clientLedger,
      timeout: const Duration(seconds: 10),
    ).sync(firstPair.client);
    await firstServer;

    expect(first.snapshotApplied, isTrue);
    expect(clientStore.count(), 0);
    expect(clientLedger.projectionStore.isBuilt, isTrue);
    expect(clientLedger.projectionStore.projection.appliedEventCount, 60);
    final serverSnapshot = serverLedger.projectionStore.restore().snapshot();
    expect(
      clientLedger.projectionStore.projection.snapshot().contentHash,
      serverSnapshot.contentHash,
    );

    for (var index = 60; index < 65; index++) {
      serverStore.appendNew(
        storeId: 'store-1',
        deviceId: 'server-device',
        type: 'store.settings_updated',
        payload: <String, Object?>{
          'key': 'sync.test',
          'value': <String, Object?>{'index': index},
          'operator_id': 'test',
        },
      );
    }
    final secondPair = _MemoryChannelPair();
    final secondServer = SyncServerSession(
      ledger: serverLedger,
      timeout: const Duration(seconds: 10),
      snapshotPolicy: policy,
    ).serve(secondPair.server);
    final second = await SyncClient(
      ledger: clientLedger,
      timeout: const Duration(seconds: 10),
    ).sync(secondPair.client);
    await secondServer;

    expect(second.snapshotApplied, isFalse);
    expect(second.received, 5);
    expect(clientStore.count(), 5);
    expect(clientLedger.projectionStore.projection.appliedEventCount, 65);
    expect(
      clientLedger.projectionStore.projection.snapshot().contentHash,
      serverLedger.projectionStore.refresh().snapshot().contentHash,
    );
  });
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
