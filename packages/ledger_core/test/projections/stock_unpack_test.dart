import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

var _seq = 0;

LedgerEvent _event(String type, Map<String, Object?> payload) {
  _seq++;
  return LedgerEvent.create(
    storeId: 'store-1',
    deviceId: 'device-a',
    seq: _seq,
    type: type,
    payload: payload,
    hlc: Hlc(physical: _seq, logical: 0, deviceId: 'device-a'),
    occurredAt: DateTime.utc(2026, 3, 1).add(Duration(seconds: _seq)),
  );
}

Map<String, Object?> _created({
  String stockUnitId = 'su-1',
  String productId = 'p-1',
  String name = '测试商品',
  String category = '测试分类',
  String barcode = '6901234567890',
  String unit = '瓶',
  int priceCents = 350,
  String operatorId = 'op-1',
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'product_id': productId,
  'name': name,
  'category': category,
  'barcode': barcode,
  'unit': unit,
  'price_cents': priceCents,
  'operator_id': operatorId,
};

Map<String, Object?> _moved(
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

Map<String, Object?> _unpacked({
  String unpackId = 'unpack-1',
  String sourceStockUnitId = 'su-2',
  String targetStockUnitId = 'su-1',
  int actualQty = 3,
  String operatorId = 'op-1',
  String authorizedBy = 'mgr-1',
  String note = '',
}) => <String, Object?>{
  'unpack_id': unpackId,
  'source_stock_unit_id': sourceStockUnitId,
  'target_stock_unit_id': targetStockUnitId,
  'actual_qty': actualQty,
  'operator_id': operatorId,
  'authorized_by': authorizedBy,
  'note': note,
};

List<LedgerEvent> _unpackEvents() => <LedgerEvent>[
  _event('stock.unit.created', _created(stockUnitId: 'su-1')),
  _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
  _event('stock.unit.pair.created', <String, Object?>{
    'pair_id': 'pair-1',
    'source_stock_unit_id': 'su-2',
    'target_stock_unit_id': 'su-1',
    'operator_id': 'op-1',
  }),
  _event('stock.moved', _moved('m1', 'su-2', 'in', 2)),
];

void main() {
  group('stock.unpacked 事件 payload schema', () {
    test(
      'LedgerEventType.stockUnpacked wireName 为 stock.unpacked 且 schema 版本 1',
      () {
        expect(LedgerEventType.stockUnpacked.wireName, 'stock.unpacked');
        expect(LedgerEventType.stockUnpacked.schemaVersion, 1);
      },
    );

    test(
      '必填字段齐全：unpack_id/source_stock_unit_id/target_stock_unit_id/actual_qty/operator_id，authorized_by 与 note 可选',
      () {
        final LedgerEvent event = _event('stock.unpacked', _unpacked());
        expect(event.type, 'stock.unpacked');
        expect(event.payload['unpack_id'], 'unpack-1');
        expect(event.payload['source_stock_unit_id'], 'su-2');
        expect(event.payload['target_stock_unit_id'], 'su-1');
        expect(event.payload['actual_qty'], 3);
        expect(event.payload['operator_id'], 'op-1');
        expect(event.payload['authorized_by'], 'mgr-1');
        expect(event.payload['note'], '');
      },
    );

    test('缺必填字段被 schema 拒绝', () {
      final Map<String, Object?> missingActualQty = _unpacked()
        ..remove('actual_qty');
      expect(
        () => _event('stock.unpacked', missingActualQty),
        throwsFormatException,
      );
    });
import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

var _seq = 0;

LedgerEvent _event(String type, Map<String, Object?> payload) {
  _seq++;
  return LedgerEvent.create(
    storeId: 'store-1',
    deviceId: 'device-a',
    seq: _seq,
    type: type,
    payload: payload,
    hlc: Hlc(physical: _seq, logical: 0, deviceId: 'device-a'),
    occurredAt: DateTime.utc(2026, 3, 1).add(Duration(seconds: _seq)),
  );
}

Map<String, Object?> _created({
  String stockUnitId = 'su-1',
  String productId = 'p-1',
  String barcode = '6901234567890',
  String unit = '瓶',
  int priceCents = 350,
  String operatorId = 'op-1',
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'product_id': productId,
  'barcode': barcode,
  'unit': unit,
  'price_cents': priceCents,
  'operator_id': operatorId,
};

Map<String, Object?> _moved(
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

Map<String, Object?> _unpacked({
  String unpackId = 'unpack-1',
  String sourceStockUnitId = 'su-2',
  String targetStockUnitId = 'su-1',
  int actualQty = 3,
  String operatorId = 'op-1',
  String authorizedBy = 'mgr-1',
  String note = '',
}) => <String, Object?>{
  'unpack_id': unpackId,
  'source_stock_unit_id': sourceStockUnitId,
  'target_stock_unit_id': targetStockUnitId,
  'actual_qty': actualQty,
  'operator_id': operatorId,
  'authorized_by': authorizedBy,
  'note': note,
};

List<LedgerEvent> _unpackEvents() => <LedgerEvent>[
  _event('stock.unit.created', _created(stockUnitId: 'su-1')),
  _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
  _event('stock.unit.pair.created', <String, Object?>{
    'pair_id': 'pair-1',
    'source_stock_unit_id': 'su-2',
    'target_stock_unit_id': 'su-1',
    'operator_id': 'op-1',
  }),
  _event('stock.moved', _moved('m1', 'su-2', 'in', 2)),
];

void main() {
  group('stock.unpacked 事件 payload schema', () {
    test(
      'LedgerEventType.stockUnpacked wireName 为 stock.unpacked 且 schema 版本 1',
      () {
        expect(LedgerEventType.stockUnpacked.wireName, 'stock.unpacked');
        expect(LedgerEventType.stockUnpacked.schemaVersion, 1);
      },
    );

    test(
      '必填字段齐全：unpack_id/source_stock_unit_id/target_stock_unit_id/actual_qty/operator_id，authorized_by 与 note 可选',
      () {
        final LedgerEvent event = _event('stock.unpacked', _unpacked());
        expect(event.type, 'stock.unpacked');
        expect(event.payload['unpack_id'], 'unpack-1');
        expect(event.payload['source_stock_unit_id'], 'su-2');
        expect(event.payload['target_stock_unit_id'], 'su-1');
        expect(event.payload['actual_qty'], 3);
        expect(event.payload['operator_id'], 'op-1');
        expect(event.payload['authorized_by'], 'mgr-1');
        expect(event.payload['note'], '');
      },
    );

    test('缺必填字段被 schema 拒绝', () {
      final Map<String, Object?> missingActualQty = _unpacked()
        ..remove('actual_qty');
      expect(
        () => _event('stock.unpacked', missingActualQty),
        throwsFormatException,
      );
    });

    test('authorized_by 可选：日常拆箱只留操作人', () {
      final Map<String, Object?> payload = _unpacked()..remove('authorized_by');
      final List<LedgerEvent> baseEvents = _unpackEvents();
      final LedgerEvent event = _event('stock.unpacked', payload);
      expect(event.type, 'stock.unpacked');
      expect(event.payload['operator_id'], 'op-1');
      final LedgerProjection projection = LedgerProjection.rebuild(
        <LedgerEvent>[...baseEvents, event],
      );
      expect(projection.stockUnits.unpack('unpack-1')!.authorizedBy, '');
    });
  });

  group('stock.unpacked 原子事件语义', () {
    test('同一事件原子生效：源库存单位 −1、目标库存单位 +actual_qty，不另写 stock.moved', () {
      final LedgerProjection projection =
          LedgerProjection.rebuild(<LedgerEvent>[
            ..._unpackEvents(),
            _event('stock.unpacked', _unpacked(actualQty: 6, note: '实点 6')),
          ]);

      expect(projection.inventory.stockFor('su-2'), 1);
      expect(projection.inventory.stockFor('su-1'), 6);
      expect(projection.inventory.allMovements, hasLength(1));
      expect(projection.inventory.movementsFor('su-1'), isEmpty);
      expect(projection.inventory.movementsFor('su-2'), hasLength(1));
    });

    test(
      'StockUnpackRecord 字段齐全：unpack_id/source/target/actual_qty/operator_id/authorized_by/note/occurred_at/event_id/hlc',
      () {
        final List<LedgerEvent> events = <LedgerEvent>[
          ..._unpackEvents(),
          _event('stock.unpacked', _unpacked(actualQty: 7, note: '实点 7 瓶')),
        ];
        final LedgerProjection projection = LedgerProjection.rebuild(events);
        final StockUnpackRecord? record = projection.stockUnits.unpack(
          'unpack-1',
        );

        expect(record, isNotNull);
        expect(record!.unpackId, 'unpack-1');
        expect(record.sourceStockUnitId, 'su-2');
        expect(record.targetStockUnitId, 'su-1');
        expect(record.actualQty, 7);
        expect(record.operatorId, 'op-1');
        expect(record.authorizedBy, 'mgr-1');
        expect(record.note, '实点 7 瓶');
        expect(record.eventId, isNotEmpty);
        expect(record.hlc, isNotNull);
        expect(record.occurredAt, isNotNull);
        expect(projection.stockUnits.unpacksFor('su-2'), hasLength(1));
        expect(projection.stockUnits.unpacksFor('su-1'), hasLength(1));
        expect(projection.stockUnits.allUnpacks, hasLength(1));
      },
    );

    test('实点 N = 0（空箱 / 全损）必须带 note 才生效', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          ..._unpackEvents(),
          _event('stock.unpacked', _unpacked(actualQty: 0)),
        ]),
        throwsFormatException,
      );
      final LedgerProjection projection =
          LedgerProjection.rebuild(<LedgerEvent>[
            ..._unpackEvents(),
            _event('stock.unpacked', _unpacked(actualQty: 0, note: '空箱')),
          ]);
      expect(projection.stockUnits.unpack('unpack-1')!.actualQty, 0);
      expect(projection.inventory.stockFor('su-2'), 1);
      expect(projection.inventory.stockFor('su-1'), 0);
    });

    test('负数 actual_qty 被拒绝', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          ..._unpackEvents(),
          _event('stock.unpacked', _unpacked(actualQty: -1)),
        ]),
        throwsFormatException,
      );
    });

    test('source 与 target 相同被拒绝', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          ..._unpackEvents(),
          _event(
            'stock.unpacked',
            _unpacked(sourceStockUnitId: 'su-1', targetStockUnitId: 'su-1'),
          ),
        ]),
        throwsFormatException,
      );
    });

    test('必须存在 active 的可拆配对才允许 stock.unpacked', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created(stockUnitId: 'su-1')),
          _event(
            'stock.unit.created',
            _created(stockUnitId: 'su-2', unit: '箱'),
          ),
          _event('stock.moved', _moved('m1', 'su-2', 'in', 2)),
          _event('stock.unpacked', _unpacked()),
        ]),
        throwsA(isA<StockUnitPairException>()),
      );
    });

    test('回放按 HLC 全序：使源库存不足的后到 stock.unpacked 记 conflict 不生效', () {
      final LedgerProjection
      projection = LedgerProjection.rebuild(<LedgerEvent>[
        ..._unpackEvents(),
        _event('stock.moved', _moved('m0', 'su-2', 'out', 1)),
        _event('stock.unpacked', _unpacked(unpackId: 'unpack-1', actualQty: 3)),
        _event('stock.unpacked', _unpacked(unpackId: 'unpack-2', actualQty: 3)),
      ]);

      expect(projection.inventory.stockFor('su-2'), 0);
      expect(projection.inventory.stockFor('su-1'), 3);
      expect(projection.inventory.conflictCount, 1);
      final InventoryConflictRecord conflict =
          projection.inventory.conflicts.single;
      expect(conflict.type, 'stock.unpacked');
      expect(conflict.stockUnitId, 'su-2');
      expect(conflict.available, 0);
      expect(conflict.requiredQty, 1);
      expect(conflict.reason, '库存不足');
    });
  });
}
  });

  group('stock.unpacked 原子事件语义', () {
    test('同一事件原子生效：源库存单位 −1、目标库存单位 +actual_qty，不另写 stock.moved', () {
      final LedgerProjection projection =
          LedgerProjection.rebuild(<LedgerEvent>[
            ..._unpackEvents(),
            _event('stock.unpacked', _unpacked(actualQty: 6, note: '实点 6')),
          ]);

      expect(projection.inventory.stockFor('su-2'), 1);
      expect(projection.inventory.stockFor('su-1'), 6);
      expect(projection.inventory.allMovements, hasLength(1));
      expect(projection.inventory.movementsFor('su-1'), isEmpty);
      expect(projection.inventory.movementsFor('su-2'), hasLength(1));
    });

    test(
      'StockUnpackRecord 字段齐全：unpack_id/source/target/actual_qty/operator_id/authorized_by/note/occurred_at/event_id/hlc',
      () {
        final List<LedgerEvent> events = <LedgerEvent>[
          ..._unpackEvents(),
          _event('stock.unpacked', _unpacked(actualQty: 7, note: '实点 7 瓶')),
        ];
        final LedgerProjection projection = LedgerProjection.rebuild(events);
        final StockUnpackRecord? record = projection.stockUnits.unpack(
          'unpack-1',
        );

        expect(record, isNotNull);
        expect(record!.unpackId, 'unpack-1');
        expect(record.sourceStockUnitId, 'su-2');
        expect(record.targetStockUnitId, 'su-1');
        expect(record.actualQty, 7);
        expect(record.operatorId, 'op-1');
        expect(record.authorizedBy, 'mgr-1');
        expect(record.note, '实点 7 瓶');
        expect(record.eventId, isNotEmpty);
        expect(record.hlc, isNotNull);
        expect(record.occurredAt, isNotNull);
        expect(projection.stockUnits.unpacksFor('su-2'), hasLength(1));
        expect(projection.stockUnits.unpacksFor('su-1'), hasLength(1));
        expect(projection.stockUnits.allUnpacks, hasLength(1));
      },
    );

    test('实点 N = 0（空箱 / 全损）必须带 note 才生效', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          ..._unpackEvents(),
          _event('stock.unpacked', _unpacked(actualQty: 0)),
        ]),
        throwsFormatException,
      );
      final LedgerProjection projection =
          LedgerProjection.rebuild(<LedgerEvent>[
            ..._unpackEvents(),
            _event('stock.unpacked', _unpacked(actualQty: 0, note: '空箱')),
          ]);
      expect(projection.stockUnits.unpack('unpack-1')!.actualQty, 0);
      expect(projection.inventory.stockFor('su-2'), 1);
      expect(projection.inventory.stockFor('su-1'), 0);
    });

    test('负数 actual_qty 被拒绝', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          ..._unpackEvents(),
          _event('stock.unpacked', _unpacked(actualQty: -1)),
        ]),
        throwsFormatException,
      );
    });

    test('source 与 target 相同被拒绝', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          ..._unpackEvents(),
          _event(
            'stock.unpacked',
            _unpacked(sourceStockUnitId: 'su-1', targetStockUnitId: 'su-1'),
          ),
        ]),
        throwsFormatException,
      );
    });

    test('必须存在 active 的可拆配对才允许 stock.unpacked', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created(stockUnitId: 'su-1')),
          _event(
            'stock.unit.created',
            _created(stockUnitId: 'su-2', unit: '箱'),
          ),
          _event('stock.moved', _moved('m1', 'su-2', 'in', 2)),
          _event('stock.unpacked', _unpacked()),
        ]),
        throwsA(isA<StockUnitPairException>()),
      );
    });

    test('回放按 HLC 全序：使源库存不足的后到 stock.unpacked 记 conflict 不生效', () {
      final LedgerProjection
      projection = LedgerProjection.rebuild(<LedgerEvent>[
        ..._unpackEvents(),
        _event('stock.moved', _moved('m0', 'su-2', 'out', 1)),
        _event('stock.unpacked', _unpacked(unpackId: 'unpack-1', actualQty: 3)),
        _event('stock.unpacked', _unpacked(unpackId: 'unpack-2', actualQty: 3)),
      ]);

      expect(projection.inventory.stockFor('su-2'), 0);
      expect(projection.inventory.stockFor('su-1'), 3);
      expect(projection.inventory.conflictCount, 1);
      final InventoryConflictRecord conflict =
          projection.inventory.conflicts.single;
      expect(conflict.type, 'stock.unpacked');
      expect(conflict.stockUnitId, 'su-2');
      expect(conflict.available, 0);
      expect(conflict.requiredQty, 1);
      expect(conflict.reason, '库存不足');
    });
  });
}
