import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

final DateTime _base = DateTime.utc(2026, 4, 1, 9);

Map<String, Object?> _stockUnitPayload(
  String stockUnitId, {
  String name = '测试商品',
  String category = '食品',
  String barcode = 'SKU-p1',
  String unit = '个',
  int priceCents = 1000,
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'name': name,
  'category': category,
  'barcode': barcode,
  'unit': unit,
  'price_cents': priceCents,
  'operator_id': 'op-1',
};

Map<String, Object?> _priceUpdatePayload(
  String stockUnitId, {
  required int oldPriceCents,
  required int newPriceCents,
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'changed_fields': <Object?>[
    <String, Object?>{'price_cents': newPriceCents},
  ],
  'old_values': <String, Object?>{'price_cents': oldPriceCents},
  'effective_at': '2026-04-01T09:00:00Z',
  'operator_id': 'op-1',
};

Map<String, Object?> _stockPayload(
  String movementId,
  String stockUnitId,
  String direction,
  num qty,
) => <String, Object?>{
  'movement_id': movementId,
  'stock_unit_id': stockUnitId,
  'direction': direction,
  'qty': qty,
  'reason': 'test',
  'reference': 'ref-$movementId',
};

Map<String, Object?> _stockWithDelta(
  String movementId,
  String stockUnitId,
  String direction,
  num qty,
  num delta,
) => <String, Object?>{
  ..._stockPayload(movementId, stockUnitId, direction, qty),
  'delta': delta,
};

LedgerEvent _stockEvent(
  int seq,
  String movementId,
  String stockUnitId,
  String direction,
  num qty,
  num delta,
) => LedgerEvent.create(
  storeId: 'store-1',
  deviceId: 'device-a',
  seq: seq,
  type: 'stock.moved',
  payload: _stockWithDelta(movementId, stockUnitId, direction, qty, delta),
  hlc: Hlc(
    physical: _base.add(Duration(seconds: seq)).millisecondsSinceEpoch,
    logical: 0,
    deviceId: 'device-a',
  ),
  occurredAt: _base.add(Duration(seconds: seq)),
);

Map<String, Object?> _salePayload(String saleId, {required num total}) =>
    <String, Object?>{
      'sale_id': saleId,
      'lines': <Object?>[
        <String, Object?>{
          'stock_unit_id': 'p1',
          'sku': 'SKU-p1',
          'name': '商品',
          'qty': 1,
          'unit_price': total,
          'discount': 0,
        },
      ],
      'payments': <Object?>[
        <String, Object?>{'method': 'cash', 'amount': total},
      ],
      'total': total,
      'operator_id': 'op-1',
      'shift_id': 'shift-1',
    };

LedgerEvent _append(
  SqliteEventStore store,
  String type,
  Map<String, Object?> payload,
  int index,
) {
  return store.appendNew(
    storeId: 'store-1',
    deviceId: 'device-a',
    type: type,
    payload: payload,
    now: _base.add(Duration(seconds: index)),
  );
}

void main() {
  late SqliteEventStore eventStore;

  setUp(() {
    eventStore = SqliteEventStore(sqlite3.openInMemory());
  });

  tearDown(() {
    eventStore.close();
  });

  test('rebuild 物化商品、价格历史、库存流水与当前库存', () {
    _append(eventStore, 'stock.unit.created', _stockUnitPayload('p1'), 1);
    _append(
      eventStore,
      'stock.unit.updated',
      _priceUpdatePayload('p1', oldPriceCents: 1000, newPriceCents: 1200),
      2,
    );
    _append(eventStore, 'stock.moved', _stockPayload('m1', 'p1', 'in', 5), 3);
    _append(eventStore, 'stock.moved', _stockPayload('m2', 'p1', 'out', 3), 4);
    _append(eventStore, 'sale.committed', _salePayload('sale-1', total: 24), 5);

    final projectionStore = SqliteProjectionStore(eventStore);
    final projection = projectionStore.rebuild(
      initialStock: <String, num>{'p1': 10},
    );

    expect(projection.stockUnits.stockUnit('p1')!.priceCents, 1200);
    expect(projectionStore.stockFor('p1'), 12);
    expect(projectionStore.stockLevels(), <String, num>{'p1': 12});
    expect(projectionStore.stockUnitPriceHistory('p1'), hasLength(1));
    expect(projectionStore.stockMovements('p1'), hasLength(2));
    expect(projectionStore.stockUnitRow('p1')!['barcode'], 'SKU-p1');
    expect(projectionStore.salesRows(), hasLength(1));
    expect(projection.sales.grossSales, Money.fromYuan(24));
  });

  test('restore 从最新快照恢复并回放快照之后的事件', () {
    _append(eventStore, 'stock.unit.created', _stockUnitPayload('p1'), 1);
    _append(eventStore, 'stock.moved', _stockPayload('m1', 'p1', 'in', 5), 2);

    final firstStore = SqliteProjectionStore(eventStore);
    firstStore.rebuild(initialStock: <String, num>{'p1': 10});
    expect(firstStore.stockFor('p1'), 15);

    _append(eventStore, 'stock.moved', _stockPayload('m2', 'p1', 'out', 4), 3);
    _append(eventStore, 'sale.committed', _salePayload('sale-1', total: 20), 4);

    final restoredStore = SqliteProjectionStore(eventStore);
    final restored = restoredStore.restore();

    expect(restoredStore.stockFor('p1'), 11);
    expect(restoredStore.stockLevels(), <String, num>{'p1': 11});
    expect(restored.sales.grossSales, Money.fromYuan(20));
    expect(restored.appliedEventCount, 4);
    expect(
      eventStore.latestSnapshot(SqliteProjectionStore.projectionName),
      isNotNull,
    );
  });

  test('refresh 增量回放新事件并保持投影表同步', () {
    _append(eventStore, 'stock.unit.created', _stockUnitPayload('p1'), 1);
    _append(eventStore, 'stock.moved', _stockPayload('m1', 'p1', 'in', 5), 2);

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild(initialStock: <String, num>{'p1': 10});

    _append(eventStore, 'stock.moved', _stockPayload('m2', 'p1', 'in', 7), 3);
    final refreshed = projectionStore.refresh();

    expect(refreshed.appliedEventCount, 3);
    expect(projectionStore.stockFor('p1'), 22);
    expect(projectionStore.stockMovements('p1'), hasLength(2));
  });

  test('restore 与 refresh 按版本向量补齐晚到的低 HLC 跨设备事件', () {
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitPayload('p1'),
      now: DateTime.utc(2026, 4, 1, 10),
    );

    final projectionStore = SqliteProjectionStore(eventStore);
    final initial = projectionStore.rebuild(
      initialStock: <String, num>{'p1': 10},
    );
    expect(initial.appliedEventCount, 1);
    final oldHash = eventStore
        .latestSnapshot(SqliteProjectionStore.projectionName)!
        .contentHash;

    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-b',
      type: 'stock.moved',
      payload: _stockPayload('m-late', 'p1', 'in', 5),
      now: DateTime.utc(2026, 4, 1, 9),
    );

    final refreshed = projectionStore.refresh();
    expect(refreshed.appliedEventCount, 2);
    expect(projectionStore.stockFor('p1'), 15);
    final refreshedHash = eventStore
        .latestSnapshot(SqliteProjectionStore.projectionName)!
        .contentHash;
    expect(refreshedHash, refreshed.snapshot().contentHash);
    expect(refreshedHash, isNot(oldHash));

    final restoredStore = SqliteProjectionStore(eventStore);
    final restored = restoredStore.restore();
    expect(restored.appliedEventCount, 2);
    expect(restoredStore.stockFor('p1'), 15);

    final rebuilt = SqliteProjectionStore(eventStore).rebuild();
    expect(rebuilt.appliedEventCount, 2);
    expect(rebuilt.inventory.stockFor('p1'), 15);
  });

  test('rebuild 可重复执行且结果确定', () {
    _append(eventStore, 'stock.unit.created', _stockUnitPayload('p1'), 1);
    _append(eventStore, 'stock.moved', _stockPayload('m1', 'p1', 'in', 5), 2);

    final projectionStore = SqliteProjectionStore(eventStore);
    final first = projectionStore.rebuild(
      initialStock: <String, num>{'p1': 10},
    );
    final firstHash = first.snapshot().contentHash;
    final second = projectionStore.rebuild();
    final secondHash = second.snapshot().contentHash;

    expect(secondHash, firstHash);
    expect(projectionStore.stockFor('p1'), 15);
  });

  test('盘点后追加晚到低 HLC 盘点：refresh/restore/rebuild 一致', () {
    final base = DateTime.utc(2026, 4, 1, 9);
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitPayload('p1'),
      now: base,
    );
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _stockPayload('m-in', 'p1', 'in', 10),
      now: base.add(const Duration(milliseconds: 100)),
    );
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _stockPayload('m-adjust-a', 'p1', 'adjust', 5),
      now: base.add(const Duration(seconds: 1)),
    );

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild(initialStock: <String, num>{'p1': 0});
    expect(projectionStore.stockFor('p1'), 5);

    eventStore.appendBatch(<LedgerEvent>[
      LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'device-b',
        seq: 1,
        type: 'stock.moved',
        payload: _stockPayload('m-adjust-b', 'p1', 'adjust', 3),
        hlc: Hlc(
          physical: base
              .add(const Duration(milliseconds: 500))
              .millisecondsSinceEpoch,
          logical: 0,
          deviceId: 'device-b',
        ),
        occurredAt: base.add(const Duration(milliseconds: 500)),
      ),
    ]);

    final refreshed = projectionStore.refresh();
    expect(projectionStore.stockFor('p1'), 5);
    expect(refreshed.appliedEventCount, 4);

    final restoredStore = SqliteProjectionStore(eventStore);
    final restored = restoredStore.restore();
    expect(restoredStore.stockFor('p1'), 5);
    expect(restored.appliedEventCount, 4);

    final rebuilt = LedgerProjection(initialStock: <String, num>{'p1': 0})
      ..applyAll(eventStore.eventsByHlc());
    expect(rebuilt.inventory.stockFor('p1'), 5);
  });

  test('旧快照未 refresh 直接 restore 也会因盘点增量重建', () {
    final base = DateTime.utc(2026, 4, 1, 9);
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitPayload('p1'),
      now: base,
    );
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _stockPayload('m-in', 'p1', 'in', 10),
      now: base.add(const Duration(milliseconds: 100)),
    );
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _stockPayload('m-adjust-a', 'p1', 'adjust', 5),
      now: base.add(const Duration(seconds: 1)),
    );

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild(initialStock: <String, num>{'p1': 0});
    expect(projectionStore.stockFor('p1'), 5);

    // 晚到低 HLC 盘点事件（模拟同步补拉），不先 refresh()，旧快照仍然只有修复后状态。
    eventStore.appendBatch(<LedgerEvent>[
      LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'device-b',
        seq: 1,
        type: 'stock.moved',
        payload: _stockPayload('m-adjust-b', 'p1', 'adjust', 3),
        hlc: Hlc(
          physical: base
              .add(const Duration(milliseconds: 500))
              .millisecondsSinceEpoch,
          logical: 0,
          deviceId: 'device-b',
        ),
        occurredAt: base.add(const Duration(milliseconds: 500)),
      ),
    ]);

    final restoredStore = SqliteProjectionStore(eventStore);
    final restored = restoredStore.restore();
    expect(restoredStore.stockFor('p1'), 5);
    expect(restored.appliedEventCount, 4);
  });

  test('旧 schema 快照视为缓存未命中并全量重建', () {
    _append(eventStore, 'stock.unit.created', _stockUnitPayload('p1'), 1);
    _append(eventStore, 'stock.moved', _stockPayload('m1', 'p1', 'in', 5), 2);

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild(initialStock: <String, num>{'p1': 10});

    eventStore.saveSnapshot(
      snapshotId: 'legacy-v1',
      projection: SqliteProjectionStore.projectionName,
      watermark: Hlc(
        physical: DateTime.utc(2030).millisecondsSinceEpoch,
        logical: 0,
        deviceId: 'device-a',
      ),
      vector: <String, int>{'device-a': 2},
      schemaVersion: 1,
      contentHash: 'legacy',
      state: <String, Object?>{'bogus': true},
    );

    final restoredStore = SqliteProjectionStore(eventStore);
    final restored = restoredStore.restore();
    expect(restored.appliedEventCount, 2);
    expect(restoredStore.stockFor('p1'), 15);
  });

  test('快照恢复后盘点不按不完整事件账本重建（评审示例 B=17）', () {
    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.database.dispose);
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitPayload('p1'),
      now: _base,
    );
    final sourceProjection = SqliteProjectionStore(sourceStore);
    sourceProjection.rebuild(initialStock: <String, num>{'p1': 10, 'p2': 20});
    final snapshot = sourceProjection.projection.snapshot();
    expect(snapshot.watermark, isNotNull);

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    final store = SqliteProjectionStore(targetStore);
    store.restoreFromSnapshot(snapshot);
    expect(store.isSnapshotBacked, isTrue);
    expect(store.projection.inventory.stockFor('p1'), 10);
    expect(store.projection.inventory.stockFor('p2'), 20);

    targetStore.appendBatch(<LedgerEvent>[
      _stockEvent(2, 'm-in', 'p1', 'in', 5, 5),
      _stockEvent(3, 'm-adjust', 'p1', 'adjust', 7, -8),
      _stockEvent(4, 'm-out', 'p2', 'out', 3, -3),
    ]);
    store.refresh();

    expect(store.projection.inventory.stockFor('p1'), 7);
    expect(store.projection.inventory.stockFor('p2'), 17);
    expect(store.stockFor('p1'), 7);
    expect(store.stockFor('p2'), 17);
    expect(store.projection.appliedEventCount, snapshot.appliedEventCount + 3);

    final restoredStore = SqliteProjectionStore(targetStore);
    final restored = restoredStore.restore();
    expect(restored.inventory.stockFor('p1'), 7);
    expect(restored.inventory.stockFor('p2'), 17);
  });

  test('事件账本完整覆盖快照基线时仍允许全量重建', () {
    final eventStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(eventStore.database.dispose);
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitPayload('p1'),
      now: _base,
    );
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _stockWithDelta('m-in', 'p1', 'in', 10, 10),
      now: _base.add(const Duration(milliseconds: 100)),
    );
    final store = SqliteProjectionStore(eventStore);
    store.rebuild(initialStock: <String, num>{'p1': 0});
    final snapshot = store.projection.snapshot();

    final restoredStore = SqliteProjectionStore(eventStore);
    restoredStore.restoreFromSnapshot(snapshot);
    eventStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _stockWithDelta('m-adjust', 'p1', 'adjust', 5, -5),
      now: _base.add(const Duration(seconds: 1)),
    );
    final refreshed = restoredStore.refresh();
    expect(refreshed.inventory.stockFor('p1'), 5);
  });

  test('补拉低 seq 事件进入已构建投影（refresh/restore）', () {
    final high = <LedgerEvent>[
      for (var seq = 100; seq <= 200; seq++)
        _stockEvent(seq, 'm-seq-$seq', 'p1', 'in', 1, 1),
    ];
    expect(eventStore.appendBatch(high), 101);

    final projectionStore = SqliteProjectionStore(eventStore);
    final built = projectionStore.rebuild(initialStock: <String, num>{'p1': 0});
    expect(built.appliedEventCount, 101);
    expect(projectionStore.stockFor('p1'), 101);

    final low = <LedgerEvent>[
      for (var seq = 1; seq <= 99; seq++)
        _stockEvent(seq, 'm-seq-$seq', 'p1', 'in', 1, 1),
    ];
    expect(eventStore.appendBatch(low), 99);
    expect(eventStore.contiguousVector()['device-a'], 200);
    expect(eventStore.gapRanges(), isEmpty);

    // 未 refresh 的旧快照也必须在 restore() 时感知事件账本已补齐。
    final staleRestoredStore = SqliteProjectionStore(eventStore);
    final staleRestored = staleRestoredStore.restore();
    expect(staleRestored.appliedEventCount, 200);
    expect(staleRestoredStore.stockFor('p1'), 200);

    final refreshed = projectionStore.refresh();
    expect(refreshed.appliedEventCount, 200);
    expect(projectionStore.stockFor('p1'), 200);
    expect(projectionStore.stockMovements('p1'), hasLength(200));

    final restoredStore = SqliteProjectionStore(eventStore);
    final restored = restoredStore.restore();
    expect(restored.appliedEventCount, 200);
    expect(restoredStore.stockFor('p1'), 200);
    expect(restoredStore.stockMovements('p1'), hasLength(200));
  });

  test('补拉低 seq 事件分多批 refresh 不重复计账', () {
    final high = <LedgerEvent>[
      for (var seq = 100; seq <= 200; seq++)
        _stockEvent(seq, 'm-seq-$seq', 'p1', 'in', 1, 1),
    ];
    expect(eventStore.appendBatch(high), 101);

    final projectionStore = SqliteProjectionStore(eventStore);
    projectionStore.rebuild(initialStock: <String, num>{'p1': 0});

    eventStore.appendBatch(<LedgerEvent>[
      for (var seq = 1; seq <= 50; seq++)
        _stockEvent(seq, 'm-seq-$seq', 'p1', 'in', 1, 1),
    ]);
    final first = projectionStore.refresh();
    expect(first.appliedEventCount, 151);
    expect(projectionStore.stockFor('p1'), 151);

    eventStore.appendBatch(<LedgerEvent>[
      for (var seq = 51; seq <= 99; seq++)
        _stockEvent(seq, 'm-seq-$seq', 'p1', 'in', 1, 1),
    ]);
    final second = projectionStore.refresh();
    expect(second.appliedEventCount, 200);
    expect(projectionStore.stockFor('p1'), 200);
    expect(projectionStore.stockMovements('p1'), hasLength(200));
  });

  test(
    '当前基线：user_version == ledgerSchemaVersion(8)、可售商品列齐备且无旧 product 列/表',
    () {
      final db = eventStore.database;
      expect(db.userVersion, ledgerSchemaVersion);
      expect(ledgerSchemaVersion, 8);

      final unitColumns = db
          .select('PRAGMA table_info(projection_stock_units)')
          .map((row) => row['name'] as String)
          .toSet();
      expect(
        unitColumns,
        containsAll(<String>[
          'name',
          'category',
          'group_id',
          'barcode',
          'unit',
          'price_cents',
        ]),
      );

      final tables = db
          .select("SELECT name FROM sqlite_master WHERE type = 'table'")
          .map((row) => row['name'] as String)
          .toSet();
      expect(tables, isNot(contains('projection_price_history')));
      expect(tables, isNot(contains('projection_products')));
      expect(tables, isNot(contains('projection_product_updates')));
      expect(tables, contains('projection_stock_unit_price_history'));
      expect(tables, contains('projection_stock_unit_deleted'));
    },
  );

  test('schema_version 9 的旧快照触发 restore 回退 rebuild 并恢复墓碑投影', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.close);
    _append(store, 'stock.unit.created', _stockUnitPayload('p1'), 1);
    _append(store, 'stock.unit.deleted', <String, Object?>{
      'stock_unit_id': 'p1',
      'reason': '误建/录入错误',
      'operator_id': 'op-1',
    }, 2);

    final projectionStore = SqliteProjectionStore(store);
    projectionStore.rebuild();
    expect(
      store.latestSnapshot(SqliteProjectionStore.projectionName)!.schemaVersion,
      LedgerProjectionSnapshot.currentSchemaVersion,
    );

    store.database.execute(
      "UPDATE snapshots SET schema_version = 9 WHERE projection = 'ledger'",
    );
    expect(
      store.latestSnapshot(SqliteProjectionStore.projectionName)!.schemaVersion,
      9,
    );

    final restoredStore = SqliteProjectionStore(store);
    final restored = restoredStore.restore();
    expect(restored.stockUnits.isDeleted('p1'), isTrue);
    expect(restored.stockUnits.stockUnit('p1'), isNull);
    final rebuilt = LedgerProjection.rebuild(store.eventsByHlc());
    expect(
      restored.stockUnits.deletedStockUnits.keys,
      rebuilt.stockUnits.deletedStockUnits.keys,
    );
    expect(
      restored.stockUnits.stockUnits.keys,
      rebuilt.stockUnits.stockUnits.keys,
    );
    expect(restored.stockUnits.toJson(), rebuilt.stockUnits.toJson());
    expect(store.database.userVersion, 8);
  });

  Map<String, Object?> unpackPayload(
    String unpackId, {
    required String source,
    required String target,
    required int actualQty,
  }) => <String, Object?>{
    'unpack_id': unpackId,
    'source_stock_unit_id': source,
    'target_stock_unit_id': target,
    'actual_qty': actualQty,
    'operator_id': 'op-1',
    'note': '',
  };

  List<LedgerEvent> conflictUnpackEvents() {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.close);
    _append(store, 'stock.unit.created', _stockUnitPayload('su-1'), 1);
    _append(
      store,
      'stock.unit.created',
      _stockUnitPayload('su-2', barcode: 'SKU-su-2', unit: '箱'),
      2,
    );
    _append(store, 'stock.unit.group.joined', <String, Object?>{
      'stock_unit_id': 'su-1',
      'group_id': 'g-1',
      'operator_id': 'op-1',
    }, 3);
    _append(store, 'stock.unit.group.joined', <String, Object?>{
      'stock_unit_id': 'su-2',
      'group_id': 'g-1',
      'operator_id': 'op-1',
    }, 4);
    _append(store, 'stock.unit.pair.created', <String, Object?>{
      'pair_id': 'pair-1',
      'source_stock_unit_id': 'su-2',
      'target_stock_unit_id': 'su-1',
      'operator_id': 'op-1',
    }, 5);
    _append(store, 'stock.moved', _stockPayload('m1', 'su-2', 'in', 1), 6);
    _append(
      store,
      'stock.unpacked',
      unpackPayload('unpack-ok', source: 'su-2', target: 'su-1', actualQty: 2),
      7,
    );
    _append(
      store,
      'stock.unpacked',
      unpackPayload(
        'unpack-conflict',
        source: 'su-2',
        target: 'su-1',
        actualQty: 2,
      ),
      8,
    );
    return store.eventsByHlc();
  }

  test('schema 10 快照 + 事件账本触发 restore 回退 rebuild，冲突拆箱单不出现在投影与物化表', () {
    final events = conflictUnpackEvents();
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.close);
    store.appendBatch(events);

    final built = SqliteProjectionStore(store).rebuild();
    final snapshot = built.snapshot();
    expect(
      store.latestSnapshot(SqliteProjectionStore.projectionName)!.schemaVersion,
      12,
    );
    expect(built.inventory.conflictCount, 1);
    expect(built.stockUnits.unpack('unpack-conflict'), isNull);

    store.database.execute(
      "UPDATE snapshots SET schema_version = 10 WHERE projection = 'ledger'",
    );
    expect(
      store.latestSnapshot(SqliteProjectionStore.projectionName)!.schemaVersion,
      10,
    );

    final restoredStore = SqliteProjectionStore(store);
    final restored = restoredStore.restore();
    expect(restored.inventory.conflictCount, 1);
    expect(restored.stockUnits.unpack('unpack-ok'), isNotNull);
    expect(restored.stockUnits.unpack('unpack-conflict'), isNull);
    expect(
      restoredStore.stockUnpackRows().map((row) => row['unpack_id']).toList(),
      contains('unpack-ok'),
    );
    expect(
      restoredStore.stockUnpackRows().map((row) => row['unpack_id']).toList(),
      isNot(contains('unpack-conflict')),
    );
    expect(
      store.latestSnapshot(SqliteProjectionStore.projectionName)!.schemaVersion,
      LedgerProjectionSnapshot.currentSchemaVersion,
    );
    expect(
      snapshot.schemaVersion,
      LedgerProjectionSnapshot.currentSchemaVersion,
    );
  });

  test('schema 12 对端快照 restoreFromSnapshot 清理冲突拆箱单与物化表', () {
    final events = conflictUnpackEvents();
    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.close);
    sourceStore.appendBatch(events);
    final clean = LedgerProjection.rebuild(events);
    final snapshot = clean.snapshot();
    expect(snapshot.schemaVersion, 12);

    final conflict = clean.inventory.conflicts.single;
    final state = <String, Object?>{
      for (final entry in snapshot.state.entries) entry.key: entry.value,
    };
    final stockUnits = Map<String, Object?>.from(state['stock_units']! as Map);
    stockUnits.remove('conflict_unpack_event_ids');
    final unpacks = <Object?>[
      for (final raw in stockUnits['stock_unpacks']! as List<Object?>) raw,
      StockUnpackRecord(
        unpackId: 'unpack-conflict',
        sourceStockUnitId: 'su-2',
        targetStockUnitId: 'su-1',
        actualQty: 2,
        operatorId: 'op-1',
        authorizedBy: '',
        note: '',
        occurredAt: DateTime.fromMillisecondsSinceEpoch(
          _base.add(const Duration(seconds: 8)).millisecondsSinceEpoch,
          isUtc: true,
        ),
        eventId: conflict.eventId,
        hlc: Hlc(
          physical: _base.millisecondsSinceEpoch,
          logical: 0,
          deviceId: 'device-a',
        ),
      ).toJson(),
    ];
    stockUnits['stock_unpacks'] = unpacks;
    state['stock_units'] = stockUnits;
    final peerSnapshot = LedgerProjectionSnapshot(
      schemaVersion: snapshot.schemaVersion,
      watermark: snapshot.watermark,
      vector: snapshot.vector,
      baseVector: snapshot.baseVector,
      appliedEventCount: snapshot.appliedEventCount,
      state: state,
    );

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.close);
    final target = SqliteProjectionStore(targetStore);
    target.restoreFromSnapshot(peerSnapshot);
    expect(target.projection.stockUnits.unpack('unpack-conflict'), isNull);
    expect(
      target.projection.stockUnits.isConflictEvent(conflict.eventId),
      isTrue,
    );
    expect(
      target.projection.inventory.conflicts.single.eventId,
      conflict.eventId,
    );
    expect(
      target.stockUnpackRows().map((row) => row['unpack_id']).toList(),
      isNot(contains('unpack-conflict')),
    );
    target.refresh();
    expect(target.projection.stockUnits.unpack('unpack-conflict'), isNull);
  });
}
