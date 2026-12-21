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
  group('StockUnitProjection 库存单位核心模型', () {
    test('stock.unit.created 建立 StockUnitRecord（条码 + 单位 + 独立售价）', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created()),
      ]);

      final unit = projection.stockUnits.stockUnit('su-1');
      expect(unit, isNotNull);
      expect(unit!.productId, 'p-1');
      expect(unit.barcode, '6901234567890');
      expect(unit.unit, '瓶');
      expect(unit.priceCents, 350);
      expect(unit.active, isTrue);
      expect(unit.createdEventId, isNotEmpty);
      expect(projection.stockUnits.unitsForProduct('p-1'), hasLength(1));
      expect(
        projection.stockUnits.unitsForBarcode('6901234567890'),
        hasLength(1),
      );
    });

    test('同一 (barcode, unit) 全店唯一：重复创建显式报错', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created(stockUnitId: 'su-1')),
          _event(
            'stock.unit.created',
            _created(stockUnitId: 'su-2', productId: 'p-2'),
          ),
        ]),
        throwsA(isA<StockUnitConflictException>()),
      );
    });

    test('同条码不同单位、同单位不同条码都允许', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
        _event(
          'stock.unit.created',
          _created(stockUnitId: 'su-3', barcode: '690999'),
        ),
      ]);
      expect(projection.stockUnits.stockUnits, hasLength(3));
    });

    test('stock.unit.updated 按字段级 LWW 更新价格', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created()),
        _event('stock.unit.updated', <String, Object?>{
          'stock_unit_id': 'su-1',
          'changed_fields': <Object?>[
            <String, Object?>{'price_cents': 500},
          ],
          'old_values': <String, Object?>{'price_cents': 350},
        }),
      ]);
      expect(projection.stockUnits.stockUnit('su-1')!.priceCents, 500);
    });

    test('stock.unit.deactivated 停用库存单位', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created()),
        _event('stock.unit.deactivated', <String, Object?>{
          'stock_unit_id': 'su-1',
          'reason': '不再销售',
        }),
      ]);
      expect(projection.stockUnits.stockUnit('su-1')!.active, isFalse);
    });

    test('库存按 stock_unit_id 计数：同商品两个库存单位互不合计', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
        _event('stock.moved', _moved('m1', 'su-1', 'in', 5)),
        _event('stock.moved', _moved('m2', 'su-2', 'in', 3)),
      ]);

      expect(projection.inventory.stockFor('su-1'), 5);
      expect(projection.inventory.stockFor('su-2'), 3);
      expect(projection.inventory.stockLevels, <String, num>{
        'su-1': 5,
        'su-2': 3,
      });
      expect(projection.inventory.movementsFor('su-1'), hasLength(1));
      expect(
        projection.inventory.movementsFor('su-1').single.stockUnitId,
        'su-1',
      );
    });

    test('stock.moved 的 stock_unit_id 必填（缺省被 schema 拒绝）', () {
      expect(
        () => LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: 1,
          type: 'stock.moved',
          payload: <String, Object?>{
            'movement_id': 'm1',
            'direction': 'in',
            'qty': 1,
            'reason': 'test',
            'reference': '',
          },
        ),
        throwsFormatException,
      );
    });

    test('stock.unit.pair.created / removed 管理可拆配对', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
        _event('stock.unit.pair.created', <String, Object?>{
          'pair_id': 'pair-1',
          'source_stock_unit_id': 'su-2',
          'target_stock_unit_id': 'su-1',
          'operator_id': 'op-1',
        }),
      ]);
      expect(projection.stockUnits.pair('pair-1')!.active, isTrue);

      final afterRemove = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
        _event('stock.unit.pair.created', <String, Object?>{
          'pair_id': 'pair-1',
          'source_stock_unit_id': 'su-2',
          'target_stock_unit_id': 'su-1',
          'operator_id': 'op-1',
        }),
        _event('stock.unit.pair.removed', <String, Object?>{
          'pair_id': 'pair-1',
          'reason': '取消配对',
        }),
      ]);
      expect(afterRemove.stockUnits.pair('pair-1')!.active, isFalse);
    });

    test(
      '一货多码：同 product 多条 StockUnitRecord 各自 barcode + unit + price_cents',
      () {
        final projection = LedgerProjection.rebuild(<LedgerEvent>[
          _event(
            'stock.unit.created',
            _created(stockUnitId: 'su-1', barcode: '111'),
          ),
          _event(
            'stock.unit.created',
            _created(
              stockUnitId: 'su-2',
              barcode: '222',
              unit: '箱',
              priceCents: 3500,
            ),
          ),
        ]);
        expect(projection.stockUnits.unitsForProduct('p-1'), hasLength(2));
        expect(
          projection.stockUnits.unitsForBarcode('111').single.stockUnitId,
          'su-1',
        );
        expect(
          projection.stockUnits.unitsForBarcode('222').single.stockUnitId,
          'su-2',
        );
        expect(projection.stockUnits.stockUnit('su-2')!.unit, '箱');
        expect(projection.stockUnits.stockUnit('su-2')!.priceCents, 3500);
      },
    );

    test('可拆配对只能同 product：跨商品配对显式报错', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created(stockUnitId: 'su-1')),
          _event(
            'stock.unit.created',
            _created(stockUnitId: 'su-2', productId: 'p-2', barcode: '690999'),
          ),
          _event('stock.unit.pair.created', <String, Object?>{
            'pair_id': 'pair-1',
            'source_stock_unit_id': 'su-1',
            'target_stock_unit_id': 'su-2',
            'operator_id': 'op-1',
          }),
        ]),
        throwsA(isA<StockUnitPairException>()),
      );
    });

    test('只有 active 的可拆配对存在才允许 stock.unpacked', () {
      List<LedgerEvent> events({required bool removed}) => <LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
        _event('stock.unit.pair.created', <String, Object?>{
          'pair_id': 'pair-1',
          'source_stock_unit_id': 'su-2',
          'target_stock_unit_id': 'su-1',
          'operator_id': 'op-1',
        }),
        if (removed)
          _event('stock.unit.pair.removed', <String, Object?>{
            'pair_id': 'pair-1',
            'reason': '取消配对',
          }),
      ];

      final active = LedgerProjection.rebuild(events(removed: false));
      expect(active.stockUnits.hasActivePair('su-2', 'su-1'), isTrue);
      expect(active.stockUnits.activePairFor('su-2', 'su-1'), isNotNull);
      expect(active.stockUnits.activePairsForSource('su-2'), hasLength(1));
      expect(active.stockUnits.pairsForProduct('p-1'), hasLength(1));

      final removed = LedgerProjection.rebuild(events(removed: true));
      expect(removed.stockUnits.hasActivePair('su-2', 'su-1'), isFalse);
      expect(removed.stockUnits.activePairsForSource('su-2'), isEmpty);
    });

    test('stock.unpacked 原子生效：源库存单位 −1、目标库存单位 +actual_qty', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        ..._unpackEvents(),
        _event('stock.unpacked', _unpacked(actualQty: 6, note: '实点 6')),
      ]);

      expect(projection.inventory.stockFor('su-2'), 1);
      expect(projection.inventory.stockFor('su-1'), 6);
      expect(projection.inventory.allMovements, hasLength(1));
      final record = projection.stockUnits.unpack('unpack-1');
      expect(record, isNotNull);
      expect(record!.sourceStockUnitId, 'su-2');
      expect(record.targetStockUnitId, 'su-1');
      expect(record.actualQty, 6);
      expect(record.operatorId, 'op-1');
      expect(record.authorizedBy, 'mgr-1');
      expect(record.note, '实点 6');
      expect(record.eventId, isNotEmpty);
      expect(projection.stockUnits.unpacksFor('su-1'), hasLength(1));
      expect(projection.stockUnits.allUnpacks, hasLength(1));
    });

    test('stock.unpacked 回放按 HLC 全序：源库存不足的后到事件记 conflict 不生效', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        ..._unpackEvents(),
        _event('stock.moved', _moved('m0', 'su-2', 'out', 1)),
        _event('stock.unpacked', _unpacked(unpackId: 'unpack-1', actualQty: 3)),
        _event('stock.unpacked', _unpacked(unpackId: 'unpack-2', actualQty: 3)),
      ]);

      expect(projection.inventory.stockFor('su-2'), 0);
      expect(projection.inventory.stockFor('su-1'), 3);
      expect(projection.inventory.conflictCount, 1);
      final conflict = projection.inventory.conflicts.single;
      expect(conflict.type, 'stock.unpacked');
      expect(conflict.stockUnitId, 'su-2');
      expect(conflict.available, 0);
      expect(conflict.requiredQty, 1);
      expect(conflict.reason, '库存不足');
      expect(conflict.eventId, isNotEmpty);
    });

    test('stock.unpacked 拒绝负数 actual_qty，实点 0 必须带 note', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          ..._unpackEvents(),
          _event('stock.unpacked', _unpacked(actualQty: -1)),
        ]),
        throwsFormatException,
      );
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          ..._unpackEvents(),
          _event('stock.unpacked', _unpacked(actualQty: 0)),
        ]),
        throwsFormatException,
      );
      final empty = LedgerProjection.rebuild(<LedgerEvent>[
        ..._unpackEvents(),
        _event('stock.unpacked', _unpacked(actualQty: 0, note: '空箱')),
      ]);
      expect(empty.stockUnits.unpack('unpack-1')!.actualQty, 0);
      expect(empty.inventory.stockFor('su-2'), 1);
      expect(empty.inventory.stockFor('su-1'), 0);
    });

    test('stock.unpacked 前置：必须有 active 的可拆配对且源≠目标', () {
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
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          ..._unpackEvents(),
          _event('stock.unit.pair.removed', <String, Object?>{
            'pair_id': 'pair-1',
            'reason': '取消配对',
          }),
          _event('stock.unpacked', _unpacked()),
        ]),
        throwsA(isA<StockUnitPairException>()),
      );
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
  });
}
