import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/pairing/application/pairing_controller.dart';
import 'package:pos_app/features/pairing/data/pairing_local_store.dart';
import 'package:pos_app/features/pairing/data/pairing_repository.dart';
import 'package:pos_app/features/stock/application/stock_controller.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/sync/application/sync_status_controller.dart';
import 'package:pos_app/services/hub/hub_sync_providers.dart';
import 'package:pos_app/services/sync/sqlite_sync_ledger.dart';
import 'package:pos_app/services/sync/sync_status_store.dart';

void main() {
  test('生产 wiring：同步客户端与业务仓储共享投影，appendBatch 无手动 invalidate 即刷新业务读取', () async {
    final eventStore = SqliteEventStore(openInMemoryLedgerDatabase())
      ..setMeta('store_id', 'store-wiring')
      ..setMeta('device_id', 'client-device');
    addTearDown(eventStore.close);
    final container = _wiringContainer(eventStore);
    addTearDown(container.dispose);

    final projectionStore = await container.read(
      projectionStoreProvider.future,
    );
    final repository = await container.read(stockRepositoryProvider.future);
    final clientLedger = await container.read(
      hubSyncClientLedgerProvider.future,
    );
    final engine = await container.read(syncEngineProvider.future);
    expect(clientLedger, isA<SqliteSyncLedger>());
    expect(
      (clientLedger as SqliteSyncLedger).projectionStore,
      same(projectionStore),
    );
    expect(engine.ledger, same(clientLedger));
    expect(repository.listStockUnitPairs(), isEmpty);

    final wiring = _WiringFixture(eventStore);
    wiring.seedLocalLedger();
    await container.read(stockProvider.future);
    clientLedger.appendBatch(wiring.remoteEvents());

    final items = await container.read(stockProvider.future);
    expect(
      items.map((item) => item.stockUnit.stockUnitId),
      contains(wiring.bottleId),
    );
    expect(
      items
          .firstWhere((item) => item.stockUnit.stockUnitId == wiring.bottleId)
          .quantity,
      6,
    );
    expect(
      (await container.read(
        allStockUnitPairsProvider.future,
      )).map((pair) => pair.pairId),
      contains(wiring.pairId),
    );
    expect(
      (await container.read(
        inventoryConflictsProvider(wiring.sourceId).future,
      )).map((conflict) => conflict.eventId),
      contains(wiring.conflictEventId),
    );
    expect(
      await container.read(allStockUnitsProvider.future),
      hasLength(greaterThanOrEqualTo(2)),
    );
    expect(
      items
          .firstWhere((item) => item.stockUnit.stockUnitId == wiring.sourceId)
          .quantity,
      5,
    );
  });

  test('生产 wiring：restoreSnapshot 快照基线可见且服务端权威账本隔离', () async {
    final eventStore = SqliteEventStore(openInMemoryLedgerDatabase())
      ..setMeta('store_id', 'store-wiring')
      ..setMeta('device_id', 'client-device');
    addTearDown(eventStore.close);
    final container = _wiringContainer(eventStore);
    addTearDown(container.dispose);

    final clientLedger = await container.read(
      hubSyncClientLedgerProvider.future,
    );
    final serverLedger = await container.read(hubSyncLedgerProvider.future);
    final wiring = _WiringFixture(eventStore);
    wiring.seedLocalLedger();
    await container.read(stockProvider.future);

    final snapshot = wiring.snapshot();
    clientLedger.restoreSnapshot(snapshot);

    final items = await container.read(stockProvider.future);
    expect(
      items.map((item) => item.stockUnit.stockUnitId),
      contains(wiring.bottleId),
    );
    expect(
      (await container.read(
        allStockUnitsProvider.future,
      )).map((unit) => unit.stockUnitId),
      contains(wiring.bottleId),
    );
    expect(
      (await container.read(
        allStockUnitPairsProvider.future,
      )).map((pair) => pair.pairId),
      contains(wiring.pairId),
    );
    final conflicts = await container.read(
      inventoryConflictsProvider(wiring.sourceId).future,
    );
    expect(
      conflicts.map((conflict) => conflict.eventId),
      contains(wiring.conflictEventId),
    );

    expect(serverLedger.contiguousVector()[wiring.remoteDeviceId], isNull);
    expect(serverLedger.currentVector()[wiring.remoteDeviceId], isNull);
    expect(
      serverLedger
          .eventsAfter(const <String, int>{})
          .where((event) => event.deviceId == wiring.remoteDeviceId),
      isEmpty,
    );
    final serverSnapshot = serverLedger.latestSnapshot();
    expect(
      serverSnapshot?.vector.containsKey(wiring.remoteDeviceId),
      isNot(true),
    );
    expect(serverSnapshot?.state, isNot(contains(wiring.bottleId)));
  });

  test('生产 wiring：restoreSnapshot 后 tail 事件按版本向量补齐库存', () async {
    final eventStore = SqliteEventStore(openInMemoryLedgerDatabase())
      ..setMeta('store_id', 'store-wiring')
      ..setMeta('device_id', 'client-device');
    addTearDown(eventStore.close);
    final container = _wiringContainer(eventStore);
    addTearDown(container.dispose);

    final clientLedger = await container.read(
      hubSyncClientLedgerProvider.future,
    );
    final wiring = _WiringFixture(eventStore);
    wiring.seedLocalLedger();
    await container.read(stockProvider.future);

    clientLedger.restoreSnapshot(wiring.snapshot());
    clientLedger.appendBatch(wiring.tailEvents());

    expect(clientLedger.currentVector()[wiring.remoteDeviceId], 7);

    final items = await container.read(stockProvider.future);
    expect(
      items
          .firstWhere((item) => item.stockUnit.stockUnitId == wiring.sourceId)
          .quantity,
      5,
    );
    expect(
      items
          .firstWhere((item) => item.stockUnit.stockUnitId == wiring.bottleId)
          .quantity,
      6,
    );
    expect(
      (await container.read(
        inventoryConflictsProvider(wiring.sourceId).future,
      )).map((conflict) => conflict.eventId),
      contains(wiring.conflictEventId),
    );
  });
}

ProviderContainer _wiringContainer(SqliteEventStore eventStore) {
  return ProviderContainer(
    overrides: [
      eventStoreProvider.overrideWith((Ref ref) async => eventStore),
      pairingRepositoryProvider.overrideWith(
        (Ref ref) async => PairingRepository(
          localStore: _MemoryPairingLocalStore(),
          storeId: 'store-wiring',
          ledgerDeviceId: 'client-device',
          defaultDisplayName: 'client',
        ),
      ),
      syncStatusStoreProvider.overrideWithValue(_MemorySyncStatusStore()),
    ],
  );
}

class _WiringFixture {
  _WiringFixture(this.eventStore);

  final SqliteEventStore eventStore;
  final String remoteDeviceId = 'remote-device';
  final String groupId = 'group-water';
  final String sourceId = 'su-case';
  final String bottleId = 'su-bottle';
  final String pairId = 'pair-case-bottle';
  final String conflictEventId = '01940000-0000-7000-8000-000000000099';
  final String tailEventId = '01940000-0000-7000-8000-000000000106';

  DateTime get _origin => DateTime.utc(2026, 12, 28, 10);

  void seedLocalLedger() {
    eventStore.appendNew(
      storeId: 'store-wiring',
      deviceId: 'client-device',
      type: LedgerEventType.stockUnitCreated.wireName,
      payload: <String, Object?>{
        'stock_unit_id': sourceId,
        'name': '矿泉水',
        'category': '饮品',
        'barcode': 'barcode-case',
        'unit': '整箱',
        'price_cents': 1000,
        'operator_id': 'tester',
      },
      now: _origin,
    );
    eventStore.appendNew(
      storeId: 'store-wiring',
      deviceId: 'client-device',
      type: LedgerEventType.stockUnitGroupJoined.wireName,
      payload: <String, Object?>{
        'stock_unit_id': sourceId,
        'group_id': groupId,
        'operator_id': 'tester',
      },
      now: _origin.add(const Duration(milliseconds: 500)),
    );
  }

  List<LedgerEvent> remoteEvents() {
    return <LedgerEvent>[
      _unitEvent(
        seq: 1,
        eventId: '01940000-0000-7000-8000-000000000001',
        stockUnitId: bottleId,
        barcode: 'barcode-bottle',
        unit: '单瓶',
        now: _origin.add(const Duration(seconds: 1)),
      ),
      _groupEvent(
        seq: 2,
        eventId: '01940000-0000-7000-8000-000000000002',
        stockUnitId: bottleId,
        now: _origin.add(const Duration(seconds: 2)),
      ),
      _pairEvent(
        seq: 3,
        eventId: '01940000-0000-7000-8000-000000000003',
        now: _origin.add(const Duration(seconds: 3)),
      ),
      _moveEvent(
        seq: 4,
        eventId: '01940000-0000-7000-8000-000000000004',
        qty: 1,
        delta: 1,
        reason: '入库',
        now: _origin.add(const Duration(seconds: 4)),
      ),
      _unpackEvent(
        seq: 5,
        eventId: '01940000-0000-7000-8000-000000000005',
        now: _origin.add(const Duration(seconds: 5)),
      ),
      _unpackEvent(
        seq: 6,
        eventId: conflictEventId,
        unpackId: 'unpack-conflict',
        now: _origin.add(const Duration(seconds: 6)),
      ),
      _moveEvent(
        seq: 7,
        eventId: tailEventId,
        qty: 5,
        delta: 5,
        reason: '补拉入库',
        now: _origin.add(const Duration(seconds: 7)),
      ),
    ];
  }

  LedgerProjectionSnapshot snapshot() {
    final serverStore = SqliteEventStore(openInMemoryLedgerDatabase())
      ..setMeta('store_id', 'store-wiring')
      ..setMeta('device_id', remoteDeviceId);
    addTearDown(serverStore.close);
    serverStore.appendBatch(eventStore.eventsAfter(const <String, int>{}));
    serverStore.appendBatch(remoteEvents().take(6));
    return SqliteProjectionStore(serverStore).restore().snapshot();
  }

  List<LedgerEvent> tailEvents() => remoteEvents().skip(6).toList();

  LedgerEvent _unitEvent({
    required int seq,
    required String eventId,
    required String stockUnitId,
    required String barcode,
    required String unit,
    required DateTime now,
  }) {
    return LedgerEvent.create(
      storeId: 'store-wiring',
      deviceId: remoteDeviceId,
      seq: seq,
      eventId: eventId,
      type: LedgerEventType.stockUnitCreated.wireName,
      payload: <String, Object?>{
        'stock_unit_id': stockUnitId,
        'name': '矿泉水',
        'category': '饮品',
        'barcode': barcode,
        'unit': unit,
        'price_cents': 200,
        'operator_id': 'tester',
      },
      now: now,
    );
  }

  LedgerEvent _groupEvent({
    required int seq,
    required String eventId,
    required String stockUnitId,
    required DateTime now,
  }) {
    return LedgerEvent.create(
      storeId: 'store-wiring',
      deviceId: remoteDeviceId,
      seq: seq,
      eventId: eventId,
      type: LedgerEventType.stockUnitGroupJoined.wireName,
      payload: <String, Object?>{
        'stock_unit_id': stockUnitId,
        'group_id': groupId,
        'operator_id': 'tester',
      },
      now: now,
    );
  }

  LedgerEvent _pairEvent({
    required int seq,
    required String eventId,
    required DateTime now,
  }) {
    return LedgerEvent.create(
      storeId: 'store-wiring',
      deviceId: remoteDeviceId,
      seq: seq,
      eventId: eventId,
      type: LedgerEventType.stockUnitPairCreated.wireName,
      payload: <String, Object?>{
        'pair_id': pairId,
        'source_stock_unit_id': sourceId,
        'target_stock_unit_id': bottleId,
        'operator_id': 'tester',
      },
      now: now,
    );
  }

  LedgerEvent _moveEvent({
    required int seq,
    required String eventId,
    required num qty,
    required num delta,
    required String reason,
    required DateTime now,
  }) {
    return LedgerEvent.create(
      storeId: 'store-wiring',
      deviceId: remoteDeviceId,
      seq: seq,
      eventId: eventId,
      type: LedgerEventType.stockMoved.wireName,
      payload: <String, Object?>{
        'movement_id': 'movement-$seq',
        'stock_unit_id': sourceId,
        'direction': 'in',
        'qty': qty,
        'delta': delta,
        'reason': reason,
        'reference': '',
        'operator_id': 'tester',
        'authorized_by': '',
      },
      now: now,
    );
  }

  LedgerEvent _unpackEvent({
    required int seq,
    required String eventId,
    String unpackId = 'unpack-1',
    required DateTime now,
  }) {
    return LedgerEvent.create(
      storeId: 'store-wiring',
      deviceId: remoteDeviceId,
      seq: seq,
      eventId: eventId,
      type: LedgerEventType.stockUnpacked.wireName,
      payload: <String, Object?>{
        'unpack_id': unpackId,
        'source_stock_unit_id': sourceId,
        'target_stock_unit_id': bottleId,
        'actual_qty': 6,
        'operator_id': 'tester',
        'authorized_by': '',
        'note': '',
      },
      now: now,
    );
  }
}

class _MemoryPairingLocalStore implements PairingLocalStore {
  String? content;

  @override
  Future<String?> read() async => content;

  @override
  Future<void> write(String value) async {
    content = value;
  }
}

class _MemorySyncStatusStore implements SyncStatusStore {
  String? content;

  @override
  Future<String?> read() async => content;

  @override
  Future<void> write(String content) async {
    this.content = content;
  }
}
