import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/services/hub/store_host_sync_server.dart';
import 'package:pos_app/services/peer/peer_sync_coordinator.dart';
import 'package:pos_app/services/sync/sqlite_sync_ledger.dart';

void main() {
  test('peer 配置启动真实 WebSocket 服务端并双向合并事件', () async {
    final deviceAKeys = await DeviceKeyPair.generate();
    final deviceBKeys = await DeviceKeyPair.generate();

    final storeA = SqliteEventStore(openInMemoryLedgerDatabase());
    storeA.setMeta('store_id', 'store-1');
    storeA.setMeta('device_id', 'device-a');
    final storeB = SqliteEventStore(openInMemoryLedgerDatabase());
    storeB.setMeta('store_id', 'store-1');
    storeB.setMeta('device_id', 'device-b');
    addTearDown(storeA.database.dispose);
    addTearDown(storeB.database.dispose);

    final ledgerA = SqliteSyncLedger.fromEventStore(storeA);
    final ledgerB = SqliteSyncLedger.fromEventStore(storeB);
    _appendStockEvents(storeA, 'device-a', 3);
    _appendStockEvents(storeB, 'device-b', 2);

    final coordinatorA = PeerSyncCoordinator(
      ledger: ledgerA,
      pairedDevices: () async => const <PairedDevice>[],
      server: StoreHostSyncServer(
        ledger: ledgerA,
        snapshotPolicy: SyncSnapshotPolicy.disabled,
        advertisedRole: StoreRole.terminal,
        identityKeyPair: deviceAKeys,
      ),
      serverPort: 0,
      syncInterval: const Duration(hours: 1),
      deviceKeyPair: deviceAKeys,
    );
    addTearDown(coordinatorA.dispose);
    final configA = StoreConfig(
      storeId: 'store-1',
      deviceId: 'device-a',
      topology: StoreTopology.peer,
    );
    await coordinatorA.applyConfig(configA);
    expect(coordinatorA.status.running, isTrue);
    expect(coordinatorA.status.port, greaterThan(0));

    final portA = coordinatorA.status.port;
    final coordinatorB = PeerSyncCoordinator(
      ledger: ledgerB,
      pairedDevices: () async => <PairedDevice>[
        PairedDevice(
          deviceId: 'device-a',
          displayName: '设备 A',
          publicKey: deviceAKeys.publicKey,
          storeId: 'store-1',
          addresses: <String>['127.0.0.1:$portA'],
          pairedAt: DateTime.utc(2026, 1, 1),
        ),
      ],
      server: StoreHostSyncServer(
        ledger: ledgerB,
        snapshotPolicy: SyncSnapshotPolicy.disabled,
        advertisedRole: StoreRole.terminal,
      ),
      serverPort: 0,
      syncInterval: const Duration(hours: 1),
      deviceKeyPair: deviceBKeys,
    );
    addTearDown(coordinatorB.dispose);
    final configB = StoreConfig(
      storeId: 'store-1',
      deviceId: 'device-b',
      topology: StoreTopology.peer,
    );
    await coordinatorB.applyConfig(configB);

    expect(coordinatorB.status.lastPassAt, isNotNull);
    expect(storeA.count(), 5);
    expect(storeB.count(), 5);
    expect(ledgerA.currentVector(), ledgerB.currentVector());

    _appendStockEvents(storeA, 'device-a', 1, startSeq: 4);
    await coordinatorB.syncNow();
    expect(storeA.count(), 6);
    expect(storeB.count(), 6);

    await coordinatorB.syncNow();
    expect(storeA.count(), 6);
    expect(storeB.count(), 6);

    await coordinatorB.applyConfig(
      configB.withTopology(StoreTopology.standalone),
    );
    expect(coordinatorB.status.running, isFalse);

    await coordinatorB.applyConfig(configB.withTopology(StoreTopology.hub));
    expect(coordinatorB.status.running, isFalse);
  });
}

void _appendStockEvents(
  SqliteEventStore store,
  String deviceId,
  int count, {
  int startSeq = 1,
}) {
  for (var index = 0; index < count; index++) {
    final seq = startSeq + index;
    store.appendNew(
      storeId: 'store-1',
      deviceId: deviceId,
      type: 'stock.moved',
      payload: <String, Object?>{
        'movement_id': '$deviceId-$seq',
        'stock_unit_id': 'p1',
        'direction': 'in',
        'qty': 1,
        'delta': 1,
        'reason': 'test',
        'reference': '',
      },
      now: DateTime.utc(2026, 1, 1).add(Duration(seconds: seq)),
    );
  }
}
