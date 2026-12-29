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

  test(
    'onProjectionChanged：null 回调不抛，appendBatch 仅 inserted>0 触发，restoreSnapshot 每次触发',
    () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase())
        ..setMeta('store_id', 'store-1')
        ..setMeta('device_id', 'client-device');
      addTearDown(store.close);
      final ledger = SqliteSyncLedger(
        eventStore: store,
        projectionStore: SqliteProjectionStore(store),
      );
      final settingsEvent = LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'server-device',
        seq: 1,
        type: 'store.settings_updated',
        payload: <String, Object?>{
          'key': 'sync.test',
          'value': <String, Object?>{'index': 1},
          'operator_id': 'test',
        },
        now: DateTime.utc(2026, 12, 28, 10),
      );

      expect(ledger.appendBatch(<LedgerEvent>[settingsEvent]), 1);
      expect(ledger.appendBatch(<LedgerEvent>[settingsEvent]), 0);
      expect(
        () => ledger.restoreSnapshot(
          ledger.projectionStore.projection.snapshot(),
        ),
        returnsNormally,
      );

      var callbackCount = 0;
      final observed = SqliteSyncLedger(
        eventStore: store,
        projectionStore: ledger.projectionStore,
        onProjectionChanged: () => callbackCount++,
      );
      expect(observed.appendBatch(<LedgerEvent>[settingsEvent]), 0);
      expect(callbackCount, 0);

      final secondEvent = LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'server-device',
        seq: 2,
        type: 'store.settings_updated',
        payload: <String, Object?>{
          'key': 'sync.test',
          'value': <String, Object?>{'index': 2},
          'operator_id': 'test',
        },
        now: DateTime.utc(2026, 12, 28, 10, 0, 1),
      );
      expect(observed.appendBatch(<LedgerEvent>[secondEvent]), 1);
      expect(callbackCount, 1);

      final snapshot = ledger.projectionStore.projection.snapshot();
      observed.restoreSnapshot(snapshot);
      expect(callbackCount, 2);
      observed.restoreSnapshot(snapshot);
      expect(callbackCount, 3);
    },
  );

  test('onProjectionChanged：未预构建投影时 appendBatch 先 restore 再触发回调', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase())
      ..setMeta('store_id', 'store-1')
      ..setMeta('device_id', 'client-device');
    addTearDown(store.close);
    final projectionStore = SqliteProjectionStore(store);
    var callbackCount = 0;
    final ledger = SqliteSyncLedger(
      eventStore: store,
      projectionStore: projectionStore,
      onProjectionChanged: () => callbackCount++,
    );
    expect(projectionStore.isBuilt, isFalse);
    final event = LedgerEvent.create(
      storeId: 'store-1',
      deviceId: 'server-device',
      seq: 1,
      type: 'store.settings_updated',
      payload: <String, Object?>{
        'key': 'sync.test',
        'value': <String, Object?>{'index': 1},
        'operator_id': 'test',
      },
      now: DateTime.utc(2026, 12, 28, 10),
    );

    expect(ledger.appendBatch(<LedgerEvent>[event]), 1);
    expect(projectionStore.isBuilt, isTrue);
    expect(projectionStore.projection.appliedEventCount, 1);
    expect(callbackCount, 1);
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
