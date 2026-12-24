import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/services/hub/hub_sync_client.dart';
import 'package:pos_app/services/hub/store_host_sync_server.dart';
import 'package:pos_app/services/sync/sqlite_sync_ledger.dart';

import 'hub_sync_test_support.dart';

void main() {
  test('店主机断网时本地账本保留，恢复后补齐同步', () async {
    final hubLedger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    final terminalLedger = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'terminal-1',
    );
    final int port = await reserveFreePort();
    final endpoint = StoreHubEndpoint(
      addresses: <String>['127.0.0.1:$port'],
      deviceId: 'hub-1',
      displayName: '店主机',
    );
    final client = HubSyncClient(ledger: terminalLedger);

    appendTestEvents(terminalLedger, count: 2);
    await expectLater(client.syncHub(endpoint), throwsA(isA<SyncException>()));

    expect(terminalLedger.eventCount, 2);
    expect(client.statusFor(endpoint).consecutiveFailures, 1);
    expect(client.statusFor(endpoint).lastError, isNotNull);

    final server = StoreHostSyncServer(
      ledger: hubLedger,
      sessionTimeout: const Duration(seconds: 5),
      snapshotPolicy: SyncSnapshotPolicy.disabled,
    );
    addTearDown(server.stop);
    await server.start(port: port);

    final result = await client.syncHub(endpoint);

    expect(result.sent, 2);
    expect(hubLedger.eventCount, 2);
    expect(client.statusFor(endpoint).consecutiveFailures, 0);
    expect(client.statusFor(endpoint).lastError, isNull);
  });

  test('新终端从店主机获得全量历史，不依赖其他终端', () async {
    final hubLedger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    appendTestEvents(hubLedger, count: 4);
    final server = StoreHostSyncServer(
      ledger: hubLedger,
      sessionTimeout: const Duration(seconds: 5),
      snapshotPolicy: SyncSnapshotPolicy.disabled,
    );
    addTearDown(server.stop);
    final int port = await server.start(port: 0);

    final replacement = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'replacement-1',
    );
    final client = HubSyncClient(ledger: replacement);
    final endpoint = StoreHubEndpoint(
      addresses: <String>['127.0.0.1:$port'],
      deviceId: 'hub-1',
    );

    final result = await client.syncHub(endpoint);

    expect(result.received, 4);
    expect(replacement.eventCount, 4);
    expect(result.complete, isTrue);
  });

  test('按保存的地址顺序回退连接店主机', () async {
    final hubLedger = MemorySyncLedger(storeId: 'store-1', deviceId: 'hub-1');
    appendTestEvents(hubLedger, count: 1);
    final server = StoreHostSyncServer(
      ledger: hubLedger,
      sessionTimeout: const Duration(seconds: 5),
      snapshotPolicy: SyncSnapshotPolicy.disabled,
    );
    addTearDown(server.stop);
    final int port = await server.start(port: 0);
    final int closedPort = await reserveFreePort();

    final terminal = MemorySyncLedger(
      storeId: 'store-1',
      deviceId: 'terminal-1',
    );
    final client = HubSyncClient(ledger: terminal);
    final endpoint = StoreHubEndpoint(
      addresses: <String>['127.0.0.1:$closedPort', '127.0.0.1:$port'],
      deviceId: 'hub-1',
    );

    final result = await client.syncHub(endpoint);

    expect(result.received, 1);
    expect(terminal.eventCount, 1);
  });

  test('默认快照策略 + SQLite：快照后盘点不破坏库存（B=17）', () async {
    final hubStore = SqliteEventStore(openInMemoryLedgerDatabase());
    hubStore.setMeta('store_id', 'store-1');
    hubStore.setMeta('device_id', 'hub-1');
    final terminalStore = SqliteEventStore(openInMemoryLedgerDatabase());
    terminalStore.setMeta('store_id', 'store-1');
    terminalStore.setMeta('device_id', 'terminal-1');
    addTearDown(hubStore.database.dispose);
    addTearDown(terminalStore.database.dispose);

    hubStore.appendNew(
      storeId: 'store-1',
      deviceId: 'hub-1',
      type: 'stock.unit.created',
      payload: <String, Object?>{
        'stock_unit_id': 'su-p1',
        'product_id': 'p1',
        'barcode': 'SKU-p1',
        'name': '商品一',
        'category': '食品',
        'unit': '个',
        'price_cents': 1000,
        'operator_id': 'op-1',
      },
      now: DateTime.utc(2026, 1, 1),
    );
    final hubProjection = SqliteProjectionStore(hubStore);
    hubProjection.rebuild(initialStock: <String, num>{'p1': 10, 'p2': 20});
    final hubLedger = SqliteSyncLedger(
      eventStore: hubStore,
      projectionStore: hubProjection,
    );
    final terminalLedger = SqliteSyncLedger.fromEventStore(terminalStore);

    final server = StoreHostSyncServer(
      ledger: hubLedger,
      sessionTimeout: const Duration(seconds: 5),
      snapshotPolicy: const SyncSnapshotPolicy(snapshotMaxAge: Duration.zero),
    );
    addTearDown(server.stop);
    final int port = await server.start(port: 0);
    final endpoint = StoreHubEndpoint(
      addresses: <String>['127.0.0.1:$port'],
      deviceId: 'hub-1',
    );
    final client = HubSyncClient(ledger: terminalLedger);

    final first = await client.syncHub(endpoint);
    expect(first.snapshotApplied, isTrue);
    expect(terminalStore.count(), 0);
    expect(
      terminalLedger.projectionStore.projection.inventory.stockFor('p1'),
      10,
    );
    expect(
      terminalLedger.projectionStore.projection.inventory.stockFor('p2'),
      20,
    );

    _appendStockWithDelta(hubStore, 'm-in', 'p1', 'in', 5, 5, seq: 2);
    _appendStockWithDelta(hubStore, 'm-adjust', 'p1', 'adjust', 7, -8, seq: 3);
    _appendStockWithDelta(hubStore, 'm-out', 'p2', 'out', 3, -3, seq: 4);
    hubProjection.refresh();

    final second = await client.syncHub(endpoint);
    expect(second.received, 3);
    expect(
      terminalLedger.projectionStore.projection.inventory.stockFor('p1'),
      7,
    );
    expect(
      terminalLedger.projectionStore.projection.inventory.stockFor('p2'),
      17,
    );
  });
}

void _appendStockWithDelta(
  SqliteEventStore store,
  String movementId,
  String productId,
  String direction,
  num qty,
  num delta, {
  required int seq,
}) {
  store.appendNew(
    storeId: 'store-1',
    deviceId: 'hub-1',
    type: 'stock.moved',
    payload: <String, Object?>{
      'movement_id': movementId,
      'stock_unit_id': productId,
      'direction': direction,
      'qty': qty,
      'delta': delta,
      'reason': 'test',
      'reference': '',
    },
    now: DateTime.utc(2026, 1, 1).add(Duration(seconds: seq)),
  );
}
