import 'dart:math';

import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import 'wpt2_projection_test_support.dart';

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
  String name = '测试商品',
  String category = '测试分类',
  String barcode = '6901234567890',
  String unit = '瓶',
  int priceCents = 350,
  String operatorId = 'op-1',
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'name': name,
  'category': category,
  'barcode': barcode,
  'unit': unit,
  'price_cents': priceCents,
  'operator_id': operatorId,
};

Map<String, Object?> _joined(
  String stockUnitId, {
  String groupId = 'group-1',
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'group_id': groupId,
  'operator_id': 'op-1',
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
  _event('stock.unit.group.joined', _joined('su-1')),
  _event('stock.unit.group.joined', _joined('su-2')),
  _event('stock.unit.pair.created', <String, Object?>{
    'pair_id': 'pair-1',
    'source_stock_unit_id': 'su-2',
    'target_stock_unit_id': 'su-1',
    'operator_id': 'op-1',
  }),
  _event('stock.moved', _moved('m1', 'su-2', 'in', 2)),
];

String _tombstoneEventId(int suffix) =>
    '01930000-0000-7000-8000-${suffix.toString().padLeft(12, '0')}';

LedgerEvent _tombstoneEvent(
  String type,
  Map<String, Object?> payload, {
  required int physical,
  int logical = 0,
  String deviceId = 'device-a',
  String? eventId,
  int? seq,
}) {
  _seq++;
  return LedgerEvent.create(
    eventId: eventId ?? _tombstoneEventId(900000 + _seq),
    storeId: 'store-1',
    deviceId: deviceId,
    seq: seq ?? _seq,
    type: type,
    payload: payload,
    hlc: Hlc(physical: physical, logical: logical, deviceId: deviceId),
    occurredAt: DateTime.utc(2026, 3, 1).add(Duration(milliseconds: physical)),
  );
}

Map<String, Object?> _deleted({
  String stockUnitId = 'su-1',
  String reason = '误建/录入错误',
  String operatorId = 'op-1',
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'reason': reason,
  'operator_id': operatorId,
};

void main() {
  group('StockUnitProjection 库存单位核心模型', () {
    test('stock.unit.created 建立 StockUnitRecord（条码 + 单位 + 独立售价）', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created()),
      ]);

      final unit = projection.stockUnits.stockUnit('su-1');
      expect(unit, isNotNull);
      expect(unit!.stockUnitId, 'su-1');
      expect(unit.groupId, isNull);
      expect(unit.name, '测试商品');
      expect(unit.category, '测试分类');
      expect(unit.barcode, '6901234567890');
      expect(unit.unit, '瓶');
      expect(unit.priceCents, 350);
      expect(unit.active, isTrue);
      expect(unit.createdEventId, isNotEmpty);
      expect(projection.stockUnits.stockUnits, hasLength(1));
      expect(
        projection.stockUnits.unitsForBarcode('6901234567890'),
        hasLength(1),
      );
    });

    test('stock.unit.created 的 name/category 必填并可更新', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created()),
        _event('stock.unit.updated', <String, Object?>{
          'stock_unit_id': 'su-1',
          'changed_fields': <Object?>[
            <String, Object?>{'name': '新商品名'},
            <String, Object?>{'category': '新分类'},
          ],
          'old_values': <String, Object?>{'name': '测试商品', 'category': '测试分类'},
        }),
      ]);
      final unit = projection.stockUnits.stockUnit('su-1')!;
      expect(unit.name, '新商品名');
      expect(unit.category, '新分类');
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', <String, Object?>{
            'stock_unit_id': 'su-1',
            'barcode': '6901234567890',
            'unit': '瓶',
            'price_cents': 350,
            'operator_id': 'op-1',
          }),
        ]),
        throwsA(isA<FormatException>()),
      );
    });

    test(
      'stock.unit.updated 改价记 StockUnitPriceChangeRecord（按 stock_unit_id）',
      () {
        final projection = LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created()),
          _event('stock.unit.updated', <String, Object?>{
            'stock_unit_id': 'su-1',
            'changed_fields': <Object?>[
              <String, Object?>{'price_cents': 400},
            ],
            'old_values': <String, Object?>{'price_cents': 350},
            'effective_at': '2026-12-24T00:00:00.000Z',
            'operator_id': 'op-2',
          }),
        ]);
        final history = projection.stockUnits.priceHistory('su-1');
        expect(history, hasLength(1));
        expect(history.single.stockUnitId, 'su-1');
        expect(history.single.oldPrice.cents, 350);
        expect(history.single.newPrice.cents, 400);
        expect(history.single.operatorId, 'op-2');
        expect(projection.stockUnits.allPriceChanges, hasLength(1));
      },
    );

    test('同一 (barcode, unit) 全店唯一：重复创建显式报错', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created(stockUnitId: 'su-1')),
          _event('stock.unit.created', _created(stockUnitId: 'su-2')),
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
        _event('stock.unit.group.joined', _joined('su-1')),
        _event('stock.unit.group.joined', _joined('su-2')),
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
        _event('stock.unit.group.joined', _joined('su-1')),
        _event('stock.unit.group.joined', _joined('su-2')),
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

    test('一货多码：同款组多条 StockUnitRecord 各自 barcode + unit + price_cents', () {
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
      expect(projection.stockUnits.stockUnits, hasLength(2));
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
    });

    test('可拆配对仅限同一同款组：同组可配、跨组/未入组/同 stockUnitId 拒绝', () {
      Map<String, Object?> pairCreated({
        String pairId = 'pair-1',
        String source = 'su-1',
        String target = 'su-2',
      }) => <String, Object?>{
        'pair_id': pairId,
        'source_stock_unit_id': source,
        'target_stock_unit_id': target,
        'operator_id': 'op-1',
      };

      final sameGroup = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event(
          'stock.unit.created',
          _created(stockUnitId: 'su-2', barcode: '690999'),
        ),
        _event('stock.unit.group.joined', _joined('su-1', groupId: 'g-1')),
        _event('stock.unit.group.joined', _joined('su-2', groupId: 'g-1')),
        _event('stock.unit.pair.created', pairCreated()),
      ]);
      expect(sameGroup.stockUnits.hasActivePair('su-1', 'su-2'), isTrue);
      expect(sameGroup.stockUnits.activePairsForGroup('g-1'), hasLength(1));

      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created(stockUnitId: 'su-1')),
          _event(
            'stock.unit.created',
            _created(stockUnitId: 'su-2', barcode: '690999'),
          ),
          _event('stock.unit.pair.created', pairCreated()),
        ]),
        throwsA(isA<StockUnitPairException>()),
      );

      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created(stockUnitId: 'su-1')),
          _event(
            'stock.unit.created',
            _created(stockUnitId: 'su-2', barcode: '690999'),
          ),
          _event('stock.unit.group.joined', _joined('su-1', groupId: 'g-1')),
          _event('stock.unit.group.joined', _joined('su-2', groupId: 'g-2')),
          _event('stock.unit.pair.created', pairCreated()),
        ]),
        throwsA(isA<StockUnitPairException>()),
      );

      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created(stockUnitId: 'su-1')),
          _event('stock.unit.group.joined', _joined('su-1', groupId: 'g-1')),
          _event(
            'stock.unit.pair.created',
            pairCreated(source: 'su-1', target: 'su-1'),
          ),
        ]),
        throwsA(isA<StockUnitPairException>()),
      );
    });

    test('只有 active 的可拆配对存在才允许 stock.unpacked', () {
      List<LedgerEvent> events({required bool removed}) => <LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
        _event('stock.unit.group.joined', _joined('su-1')),
        _event('stock.unit.group.joined', _joined('su-2')),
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
      expect(active.stockUnits.activePairsForGroup('group-1'), hasLength(1));

      final removed = LedgerProjection.rebuild(events(removed: true));
      expect(removed.stockUnits.hasActivePair('su-2', 'su-1'), isFalse);
      expect(removed.stockUnits.activePairsForSource('su-2'), isEmpty);
      expect(removed.stockUnits.activePairsForGroup('group-1'), isEmpty);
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
      expect(projection.stockUnits.unpack('unpack-2'), isNull);
      expect(projection.stockUnits.allUnpacks, hasLength(1));
      expect(projection.stockUnits.allUnpacks.single.unpackId, 'unpack-1');
      expect(
        projection.stockUnits.allUnpacks.map((record) => record.eventId),
        isNot(contains(conflict.eventId)),
      );
      expect(projection.stockUnits.isConflictEvent(conflict.eventId), isTrue);
    });

    test('stock.unit.group.joined/left 组内平级互见、唯一归属与关系对称', () {
      final events = <LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event(
          'stock.unit.created',
          _created(stockUnitId: 'su-2', barcode: '690999', unit: '箱'),
        ),
        _event('stock.unit.group.joined', <String, Object?>{
          'stock_unit_id': 'su-1',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        }),
        _event('stock.unit.group.joined', <String, Object?>{
          'stock_unit_id': 'su-2',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        }),
      ];
      final projection = LedgerProjection.rebuild(events);
      expect(projection.stockUnits.stockUnit('su-1')!.groupId, 'group-1');
      expect(projection.stockUnits.stockUnit('su-2')!.groupId, 'group-1');
      expect(
        projection.stockUnits.stockUnit('su-1')!.fieldVersions,
        contains('group_id'),
      );
      expect(projection.stockUnits.stockUnitsForGroup('group-1'), hasLength(2));
      expect(
        projection.stockUnits.groupMembersFor('su-1').single.stockUnitId,
        'su-2',
      );
      expect(
        projection.stockUnits.groupMembersFor('su-2').single.stockUnitId,
        'su-1',
      );

      final left = LedgerProjection.rebuild(<LedgerEvent>[
        ...events,
        _event('stock.unit.group.left', <String, Object?>{
          'stock_unit_id': 'su-2',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        }),
      ]);
      expect(left.stockUnits.stockUnit('su-2')!.groupId, isNull);
      expect(left.stockUnits.stockUnit('su-1')!.groupId, 'group-1');
      expect(left.stockUnits.groupMembersFor('su-1'), isEmpty);
    });

    test('同款组唯一归属：已入组商品再加入另一组显式报错', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created(stockUnitId: 'su-1')),
          _event(
            'stock.unit.created',
            _created(stockUnitId: 'su-2', barcode: '690999'),
          ),
          _event('stock.unit.group.joined', <String, Object?>{
            'stock_unit_id': 'su-1',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          }),
          _event('stock.unit.group.joined', <String, Object?>{
            'stock_unit_id': 'su-1',
            'group_id': 'group-2',
            'operator_id': 'op-1',
          }),
        ]),
        throwsA(isA<StockUnitGroupException>()),
      );
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created(stockUnitId: 'su-1')),
          _event('stock.unit.group.joined', <String, Object?>{
            'stock_unit_id': 'su-1',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          }),
          _event('stock.unit.group.left', <String, Object?>{
            'stock_unit_id': 'su-1',
            'group_id': 'group-2',
            'operator_id': 'op-1',
          }),
        ]),
        throwsA(isA<StockUnitGroupException>()),
      );
    });

    test('同组不等于拆箱方向：group 不派生 pair 或授权 stock.unpacked', () {
      final grouped = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
        _event('stock.unit.group.joined', <String, Object?>{
          'stock_unit_id': 'su-1',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        }),
        _event('stock.unit.group.joined', <String, Object?>{
          'stock_unit_id': 'su-2',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        }),
        _event('stock.moved', _moved('m1', 'su-2', 'in', 2)),
      ]);
      expect(grouped.stockUnits.pairs, isEmpty);
      expect(grouped.stockUnits.hasActivePair('su-2', 'su-1'), isFalse);
      final events = <LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
        _event('stock.unit.group.joined', <String, Object?>{
          'stock_unit_id': 'su-1',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        }),
        _event('stock.unit.group.joined', <String, Object?>{
          'stock_unit_id': 'su-2',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        }),
        _event('stock.moved', _moved('m1', 'su-2', 'in', 2)),
        _event('stock.unpacked', _unpacked()),
      ];
      final groupedUnpacked = LedgerProjection.rebuild(events);
      expect(groupedUnpacked.hasApplied(events.last.eventId), isTrue);
      expect(groupedUnpacked.stockUnits.allUnpacks, isEmpty);
      expect(groupedUnpacked.inventory.stockFor('su-2'), 2);
      expect(groupedUnpacked.inventory.stockFor('su-1'), 0);
      expect(groupedUnpacked.inventory.conflictCount, 0);
    });

    test('stock.unit.group.joined 序列化往返保留 groupId', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event('stock.unit.group.joined', <String, Object?>{
          'stock_unit_id': 'su-1',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        }),
      ]);
      final restored = StockUnitProjection.fromJson(
        projection.stockUnits.toJson(),
      );
      expect(restored.stockUnit('su-1')!.groupId, 'group-1');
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

    test('stock.unpacked 前置：无配对静默忽略且源≠目标仍抛 FormatException', () {
      final withoutPair = <LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
        _event('stock.moved', _moved('m1', 'su-2', 'in', 2)),
        _event('stock.unpacked', _unpacked()),
      ];
      final noPair = LedgerProjection.rebuild(withoutPair);
      expect(noPair.hasApplied(withoutPair.last.eventId), isTrue);
      expect(noPair.stockUnits.allUnpacks, isEmpty);
      expect(
        noPair.stockUnits.isConflictEvent(withoutPair.last.eventId),
        isFalse,
      );
      expect(noPair.inventory.stockFor('su-2'), 2);
      expect(noPair.inventory.stockFor('su-1'), 0);
      expect(noPair.inventory.conflictCount, 0);

      final removedPair = <LedgerEvent>[
        ..._unpackEvents(),
        _event('stock.unit.pair.removed', <String, Object?>{
          'pair_id': 'pair-1',
          'reason': '取消配对',
        }),
        _event('stock.unpacked', _unpacked()),
      ];
      final removed = LedgerProjection.rebuild(removedPair);
      expect(removed.hasApplied(removedPair.last.eventId), isTrue);
      expect(removed.stockUnits.allUnpacks, isEmpty);
      expect(
        removed.stockUnits.isConflictEvent(removedPair.last.eventId),
        isFalse,
      );
      expect(removed.inventory.stockFor('su-2'), 2);
      expect(removed.inventory.stockFor('su-1'), 0);
      expect(removed.inventory.conflictCount, 0);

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

  group('StockUnitProjection stock.unit.deleted 墓碑', () {
    test('墓碑写入、访问器与 toJson/fromJson 往返', () {
      final created = _event('stock.unit.created', _created());
      final deleted = _event('stock.unit.deleted', _deleted());
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        created,
        deleted,
      ]);

      expect(projection.stockUnits.isDeleted('su-1'), isTrue);
      final tombstone = projection.stockUnits.deletedTombstone('su-1');
      expect(tombstone, isNotNull);
      expect(tombstone!.stockUnitId, 'su-1');
      expect(tombstone.deletedEventId, deleted.eventId);
      expect(tombstone.hlc, deleted.hlc);
      expect(tombstone.deletedAt, deleted.occurredAt);
      expect(tombstone.reason, '误建/录入错误');
      expect(tombstone.barcode, '6901234567890');
      expect(tombstone.unit, '瓶');
      expect(projection.stockUnits.deletedStockUnits.keys, contains('su-1'));

      final json = projection.stockUnits.toJson();
      expect(json['stock_unit_deleted'], isA<List<Object?>>());
      final restored = StockUnitProjection.fromJson(json);
      expect(restored.isDeleted('su-1'), isTrue);
      expect(restored.deletedTombstone('su-1')!.toJson(), tombstone.toJson());
      expect(restored.stockUnit('su-1'), isNull);
    });

    test('删除后 stockUnit 为 null 且 isDeleted 为 true', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created()),
        _event('stock.unit.deleted', _deleted()),
      ]);
      expect(projection.stockUnits.stockUnit('su-1'), isNull);
      expect(projection.stockUnits.isDeleted('su-1'), isTrue);
      expect(projection.stockUnits.stockUnits.containsKey('su-1'), isFalse);
      expect(projection.stockUnits.stockUnits, isEmpty);
    });

    test('created/deleted 正反序 applyAll 与 rebuild 收敛到已删除', () {
      final created = _tombstoneEvent(
        'stock.unit.created',
        _created(),
        physical: 100,
      );
      final deleted = _tombstoneEvent(
        'stock.unit.deleted',
        _deleted(),
        physical: 200,
      );
      for (final order in <List<LedgerEvent>>[
        <LedgerEvent>[created, deleted],
        <LedgerEvent>[deleted, created],
      ]) {
        final rebuilt = LedgerProjection.rebuild(order);
        expect(rebuilt.stockUnits.isDeleted('su-1'), isTrue);
        expect(rebuilt.stockUnits.stockUnit('su-1'), isNull);

        final applied = LedgerProjection()..applyAll(order);
        expect(applied.stockUnits.isDeleted('su-1'), isTrue);
        expect(applied.stockUnits.stockUnit('su-1'), isNull);
      }

      final unsorted = LedgerProjection()
        ..applyAll(<LedgerEvent>[deleted, created], sortByHlc: false);
      expect(unsorted.stockUnits.isDeleted('su-1'), isTrue);
    });

    test('同 ID 重复 deleted 最早墓碑胜出（含同 HLC eventId 字典序）', () {
      final created = _tombstoneEvent(
        'stock.unit.created',
        _created(),
        physical: 10,
      );
      final d1 = _tombstoneEvent(
        'stock.unit.deleted',
        _deleted(reason: '先删'),
        physical: 100,
        eventId: _tombstoneEventId(1),
      );
      final d2 = _tombstoneEvent(
        'stock.unit.deleted',
        _deleted(reason: '后删'),
        physical: 200,
        eventId: _tombstoneEventId(2),
      );
      for (final order in <List<LedgerEvent>>[
        <LedgerEvent>[d1, d2],
        <LedgerEvent>[d2, d1],
      ]) {
        final rebuilt = LedgerProjection.rebuild(<LedgerEvent>[
          created,
          ...order,
        ]);
        final tombstone = rebuilt.stockUnits.deletedTombstone('su-1')!;
        expect(tombstone.deletedEventId, d1.eventId);
        expect(tombstone.reason, '先删');
        final applied = LedgerProjection()
          ..applyAll(<LedgerEvent>[created, ...order]);
        expect(
          applied.stockUnits.deletedTombstone('su-1')!.deletedEventId,
          d1.eventId,
        );
      }

      final e1 = _tombstoneEvent(
        'stock.unit.deleted',
        _deleted(reason: '小'),
        physical: 300,
        eventId: _tombstoneEventId(11),
      );
      final e2 = _tombstoneEvent(
        'stock.unit.deleted',
        _deleted(reason: '大'),
        physical: 300,
        eventId: _tombstoneEventId(12),
      );
      for (final order in <List<LedgerEvent>>[
        <LedgerEvent>[e1, e2],
        <LedgerEvent>[e2, e1],
      ]) {
        final rebuilt = LedgerProjection.rebuild(<LedgerEvent>[
          created,
          ...order,
        ]);
        expect(
          rebuilt.stockUnits.deletedTombstone('su-1')!.deletedEventId,
          e1.eventId,
        );
      }
    });

    test(
      'deleted 早于 pair.created / group.joined / stock.unpacked 不抛异常且无残留',
      () {
        final createdA = _tombstoneEvent(
          'stock.unit.created',
          _created(stockUnitId: 'su-1'),
          physical: 10,
        );
        final createdB = _tombstoneEvent(
          'stock.unit.created',
          _created(stockUnitId: 'su-2', barcode: '6901234567891', unit: '箱'),
          physical: 11,
        );
        final deletedA = _tombstoneEvent(
          'stock.unit.deleted',
          _deleted(stockUnitId: 'su-1'),
          physical: 20,
        );
        final pairCreated =
            _tombstoneEvent('stock.unit.pair.created', <String, Object?>{
              'pair_id': 'pair-1',
              'source_stock_unit_id': 'su-1',
              'target_stock_unit_id': 'su-2',
              'operator_id': 'op-1',
            }, physical: 30);
        final groupJoined = _tombstoneEvent(
          'stock.unit.group.joined',
          <String, Object?>{
            'stock_unit_id': 'su-1',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          },
          physical: 31,
        );
        final moved = _tombstoneEvent(
          'stock.moved',
          _moved('m1', 'su-2', 'in', 5),
          physical: 12,
        );
        final unpacked = _tombstoneEvent(
          'stock.unpacked',
          _unpacked(
            unpackId: 'unpack-1',
            sourceStockUnitId: 'su-1',
            targetStockUnitId: 'su-2',
          ),
          physical: 40,
        );

        for (final order in <List<LedgerEvent>>[
          <LedgerEvent>[
            createdA,
            createdB,
            moved,
            deletedA,
            pairCreated,
            groupJoined,
            unpacked,
          ],
          <LedgerEvent>[
            unpacked,
            groupJoined,
            pairCreated,
            deletedA,
            moved,
            createdB,
            createdA,
          ],
        ]) {
          final projection = LedgerProjection.rebuild(order);
          expect(projection.stockUnits.isDeleted('su-1'), isTrue);
          expect(projection.stockUnits.pairs, isEmpty);
          expect(projection.stockUnits.groupMembersFor('su-1'), isEmpty);
          expect(projection.stockUnits.stockUnitsForGroup('group-1'), isEmpty);
          expect(projection.stockUnits.allUnpacks, isEmpty);
          expect(projection.inventory.conflictCount, 0);
        }
      },
    );

    test('条码复用与迟到同 ID created 不复活', () {
      final createdA = _tombstoneEvent(
        'stock.unit.created',
        _created(stockUnitId: 'su-1'),
        physical: 10,
      );
      final deletedA = _tombstoneEvent(
        'stock.unit.deleted',
        _deleted(stockUnitId: 'su-1'),
        physical: 20,
      );
      final createdB = _tombstoneEvent(
        'stock.unit.created',
        _created(stockUnitId: 'su-2'),
        physical: 30,
      );

      for (final order in <List<LedgerEvent>>[
        <LedgerEvent>[createdA, deletedA, createdB],
        <LedgerEvent>[createdA, createdB, deletedA],
        <LedgerEvent>[deletedA, createdA, createdB],
        <LedgerEvent>[deletedA, createdB, createdA],
        <LedgerEvent>[createdB, createdA, deletedA],
        <LedgerEvent>[createdB, deletedA, createdA],
      ]) {
        final projection = LedgerProjection.rebuild(order);
        expect(projection.stockUnits.isDeleted('su-1'), isTrue);
        expect(projection.stockUnits.stockUnit('su-1'), isNull);
        expect(projection.stockUnits.stockUnit('su-2'), isNotNull);
        expect(
          projection.stockUnits
              .unitsForBarcode('6901234567890')
              .single
              .stockUnitId,
          'su-2',
        );

        final applied = LedgerProjection()..applyAll(order);
        expect(applied.stockUnits.stockUnit('su-2'), isNotNull);
        expect(applied.stockUnits.isDeleted('su-1'), isTrue);
      }
    });

    test('删除后 _priceHistory 历史改价记录保留', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created()),
        _event('stock.unit.updated', <String, Object?>{
          'stock_unit_id': 'su-1',
          'changed_fields': <Object?>[
            <String, Object?>{'price_cents': 400},
          ],
          'old_values': <String, Object?>{'price_cents': 350},
          'effective_at': '2026-03-01T00:00:00.000Z',
          'operator_id': 'op-2',
        }),
        _event('stock.unit.deleted', _deleted()),
      ]);
      expect(projection.stockUnits.isDeleted('su-1'), isTrue);
      expect(projection.stockUnits.priceHistory('su-1'), hasLength(1));
      expect(projection.stockUnits.allPriceChanges, hasLength(1));
      expect(projection.stockUnits.allPriceChanges.single.newPrice.cents, 400);
    });

    test('删除最后一条存活规格后无空壳残留', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created()),
        _event('stock.unit.deleted', _deleted()),
      ]);
      expect(projection.stockUnits.stockUnits, isEmpty);
      expect(projection.stockUnits.stockUnit('su-1'), isNull);

      final partially = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event(
          'stock.unit.created',
          _created(stockUnitId: 'su-2', barcode: '690999', unit: '箱'),
        ),
        _event('stock.unit.deleted', _deleted(stockUnitId: 'su-1')),
      ]);
      expect(partially.stockUnits.stockUnit('su-1'), isNull);
      expect(partially.stockUnits.stockUnit('su-2'), isNotNull);
    });
  });

  group('WP-2 乱序/并发收敛与非法 payload 原子性', () {
    List<LedgerEvent> concurrencyEvents() {
      final base = wpt2BasePhysical;
      return <LedgerEvent>[
        wpt2Event(
          'stock.unit.created',
          wpt2Created(stockUnitId: 'su-1', barcode: '6900000000001'),
          physical: base + 10,
          seq: 1,
        ),
        wpt2Event(
          'stock.unit.created',
          wpt2Created(stockUnitId: 'su-2', barcode: '6900000000002', unit: '箱'),
          physical: base + 11,
          seq: 2,
        ),
        wpt2Event(
          'stock.unit.group.joined',
          <String, Object?>{
            'stock_unit_id': 'su-1',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          },
          physical: base + 12,
          seq: 3,
        ),
        wpt2Event(
          'stock.unit.group.joined',
          <String, Object?>{
            'stock_unit_id': 'su-2',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          },
          physical: base + 13,
          seq: 4,
        ),
        wpt2Event(
          'stock.unit.pair.created',
          wpt2PairCreated(
            pairId: 'pair-1',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
          ),
          physical: base + 14,
          seq: 5,
        ),
        wpt2Event(
          'stock.moved',
          wpt2Moved(
            movementId: 'm-1',
            stockUnitId: 'su-2',
            direction: 'in',
            qty: 1,
          ),
          physical: base + 20,
          seq: 6,
        ),
        wpt2Event(
          'stock.unpacked',
          wpt2Unpacked(
            unpackId: 'unpack-a',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
            actualQty: 3,
          ),
          physical: base + 30,
          seq: 7,
        ),
        wpt2Event(
          'stock.unpacked',
          wpt2Unpacked(
            unpackId: 'unpack-b',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
            actualQty: 3,
          ),
          physical: base + 31,
          seq: 1,
          deviceId: 'device-b',
        ),
      ];
    }

    List<LedgerEvent> interleavedEvents() {
      final base = wpt2BasePhysical;
      return <LedgerEvent>[
        wpt2Event(
          'stock.unit.created',
          wpt2Created(stockUnitId: 'su-1', barcode: '6900000000001'),
          physical: base + 10,
          seq: 1,
        ),
        wpt2Event(
          'stock.unit.created',
          wpt2Created(stockUnitId: 'su-2', barcode: '6900000000002', unit: '箱'),
          physical: base + 11,
          seq: 2,
        ),
        wpt2Event(
          'stock.unit.group.joined',
          <String, Object?>{
            'stock_unit_id': 'su-1',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          },
          physical: base + 12,
          seq: 3,
        ),
        wpt2Event(
          'stock.unit.group.joined',
          <String, Object?>{
            'stock_unit_id': 'su-2',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          },
          physical: base + 13,
          seq: 4,
        ),
        wpt2Event(
          'stock.unit.pair.created',
          wpt2PairCreated(
            pairId: 'pair-1',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
          ),
          physical: base + 14,
          seq: 5,
        ),
        wpt2Event(
          'stock.unpacked',
          wpt2Unpacked(
            unpackId: 'unpack-early',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
            actualQty: 2,
          ),
          physical: base + 30,
          seq: 1,
          deviceId: 'device-b',
        ),
        wpt2Event(
          'stock.moved',
          wpt2Moved(
            movementId: 'm-backfill',
            stockUnitId: 'su-2',
            direction: 'in',
            qty: 5,
          ),
          physical: base + 40,
          seq: 6,
        ),
        wpt2Event(
          'stock.unpacked',
          wpt2Unpacked(
            unpackId: 'unpack-late',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
            actualQty: 4,
          ),
          physical: base + 50,
          seq: 7,
        ),
      ];
    }

    List<LedgerEvent> mixedLifecycleEvents() {
      final base = wpt2BasePhysical;
      return <LedgerEvent>[
        wpt2Event(
          'stock.unit.created',
          wpt2Created(stockUnitId: 'su-1', barcode: '6900000000001'),
          physical: base + 10,
          seq: 1,
        ),
        wpt2Event(
          'stock.unit.created',
          wpt2Created(stockUnitId: 'su-2', barcode: '6900000000002', unit: '箱'),
          physical: base + 11,
          seq: 2,
        ),
        wpt2Event(
          'stock.unit.created',
          wpt2Created(stockUnitId: 'su-3', barcode: '6900000000003', unit: '盒'),
          physical: base + 12,
          seq: 3,
        ),
        wpt2Event(
          'stock.unit.group.joined',
          <String, Object?>{
            'stock_unit_id': 'su-1',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          },
          physical: base + 13,
          seq: 4,
        ),
        wpt2Event(
          'stock.unit.group.joined',
          <String, Object?>{
            'stock_unit_id': 'su-2',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          },
          physical: base + 14,
          seq: 5,
        ),
        wpt2Event(
          'stock.unit.group.joined',
          <String, Object?>{
            'stock_unit_id': 'su-3',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          },
          physical: base + 15,
          seq: 6,
        ),
        wpt2Event(
          'stock.unit.pair.created',
          wpt2PairCreated(
            pairId: 'pair-1',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
          ),
          physical: base + 16,
          seq: 7,
        ),
        wpt2Event(
          'stock.unit.pair.created',
          wpt2PairCreated(
            pairId: 'pair-2',
            sourceStockUnitId: 'su-3',
            targetStockUnitId: 'su-1',
          ),
          physical: base + 17,
          seq: 8,
        ),
        wpt2Event(
          'stock.moved',
          wpt2Moved(
            movementId: 'm-1',
            stockUnitId: 'su-2',
            direction: 'in',
            qty: 3,
          ),
          physical: base + 20,
          seq: 9,
        ),
        wpt2Event(
          'stock.moved',
          wpt2Moved(
            movementId: 'm-2',
            stockUnitId: 'su-3',
            direction: 'in',
            qty: 3,
          ),
          physical: base + 21,
          seq: 10,
        ),
        wpt2Event(
          'stock.unit.deactivated',
          <String, Object?>{'stock_unit_id': 'su-3', 'reason': '停用'},
          physical: base + 30,
          seq: 1,
          deviceId: 'device-b',
        ),
        wpt2Event(
          'stock.unit.deleted',
          <String, Object?>{
            'stock_unit_id': 'su-3',
            'reason': '误建/录入错误',
            'operator_id': 'op-1',
          },
          physical: base + 31,
          seq: 2,
          deviceId: 'device-b',
        ),
        wpt2Event(
          'stock.unpacked',
          wpt2Unpacked(
            unpackId: 'unpack-deactivated',
            sourceStockUnitId: 'su-3',
            targetStockUnitId: 'su-1',
            actualQty: 1,
          ),
          physical: base + 32,
          seq: 3,
          deviceId: 'device-b',
        ),
        wpt2Event(
          'stock.unpacked',
          wpt2Unpacked(
            unpackId: 'unpack-deleted',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-3',
            actualQty: 1,
          ),
          physical: base + 33,
          seq: 4,
          deviceId: 'device-b',
        ),
        wpt2Event(
          'stock.unpacked',
          wpt2Unpacked(
            unpackId: 'unpack-active',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
            actualQty: 2,
          ),
          physical: base + 40,
          seq: 11,
        ),
      ];
    }

    test('三场景 × 原序/反序/Random(1,7,42) shuffle × 四入口收敛一致', () {
      wpt2ExpectConverged(concurrencyEvents());
      wpt2ExpectConverged(interleavedEvents());
      wpt2ExpectConverged(mixedLifecycleEvents());
    });

    test('非法 payload 抛 FormatException 且零半笔账、_appliedEventIds 回滚可同 ID 重试', () {
      final base = wpt2BasePhysical;
      final createUnitA = wpt2Event(
        'stock.unit.created',
        wpt2Created(stockUnitId: 'su-1', barcode: '6900000000001'),
        physical: base + 10,
        seq: 1,
      );
      final createUnitB = wpt2Event(
        'stock.unit.created',
        wpt2Created(stockUnitId: 'su-2', barcode: '6900000000002', unit: '箱'),
        physical: base + 11,
        seq: 2,
      );
      final joinUnitA = wpt2Event(
        'stock.unit.group.joined',
        <String, Object?>{
          'stock_unit_id': 'su-1',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        },
        physical: base + 12,
        seq: 3,
      );
      final joinUnitB = wpt2Event(
        'stock.unit.group.joined',
        <String, Object?>{
          'stock_unit_id': 'su-2',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        },
        physical: base + 13,
        seq: 4,
      );
      final createPair = wpt2Event(
        'stock.unit.pair.created',
        wpt2PairCreated(
          pairId: 'pair-1',
          sourceStockUnitId: 'su-2',
          targetStockUnitId: 'su-1',
        ),
        physical: base + 14,
        seq: 5,
      );
      final inEvent = wpt2Event(
        'stock.moved',
        wpt2Moved(
          movementId: 'm-1',
          stockUnitId: 'su-2',
          direction: 'in',
          qty: 2,
        ),
        physical: base + 20,
        seq: 6,
      );

      void checkBranch({required num initialSourceStock}) {
        final initial =
            LedgerProjection(
              initialStock: <String, num>{'su-2': initialSourceStock},
            )..applyAll(<LedgerEvent>[
              createUnitA,
              createUnitB,
              joinUnitA,
              joinUnitB,
              createPair,
              inEvent,
            ]);
        final beforeStock = initial.inventory.stockLevels;
        final beforeMovements = initial.inventory.allMovements.length;
        final beforeUnpackEffects =
            initial.inventory.toJson()['stock_unpacks'] as List<Object?>;
        final beforeUnpacks = initial.stockUnits.allUnpacks.toList();
        final beforeConflicts = initial.inventory.conflicts.toList();

        final badPayloads = <Map<String, Object?>>[
          wpt2Unpacked(
            unpackId: 'unpack-bad',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
            actualQty: -1,
          ),
          wpt2Unpacked(
            unpackId: 'unpack-bad',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
            actualQty: 0,
          ),
          wpt2Unpacked(
            unpackId: 'unpack-bad',
            sourceStockUnitId: 'su-1',
            targetStockUnitId: 'su-1',
            actualQty: 1,
          ),
        ];
        for (final badPayload in badPayloads) {
          final badEvent = wpt2Event(
            'stock.unpacked',
            badPayload,
            physical: base + 30,
            seq: 5,
          );
          expect(() => initial.apply(badEvent), throwsFormatException);
          expect(initial.inventory.stockLevels, beforeStock);
          expect(initial.inventory.allMovements, hasLength(beforeMovements));
          expect(
            initial.inventory.toJson()['stock_unpacks'],
            beforeUnpackEffects,
          );
          expect(initial.stockUnits.allUnpacks, beforeUnpacks);
          expect(initial.inventory.conflicts, beforeConflicts);
          expect(initial.hasApplied(badEvent.eventId), isFalse);
        }

        final fixedPayload = wpt2Unpacked(
          unpackId: 'unpack-bad',
          sourceStockUnitId: 'su-2',
          targetStockUnitId: 'su-1',
          actualQty: 3,
          note: '修正后重试',
        );
        final retry = wpt2Event(
          'stock.unpacked',
          fixedPayload,
          physical: base + 30,
          seq: 5,
        );
        initial.apply(retry);
        expect(initial.hasApplied(retry.eventId), isTrue);
        if (initialSourceStock >= 1) {
          expect(
            initial.stockUnits.allUnpacks,
            hasLength(beforeUnpacks.length + 1),
          );
          expect(initial.stockUnits.unpack('unpack-bad'), isNotNull);
          expect(initial.inventory.stockFor('su-2'), beforeStock['su-2']! - 1);
          expect(
            initial.inventory.stockFor('su-1'),
            (beforeStock['su-1'] ?? 0) + 3,
          );
          expect(initial.inventory.conflicts, beforeConflicts);
        } else {
          expect(initial.stockUnits.isConflictEvent(retry.eventId), isTrue);
          expect(
            initial.inventory.conflicts,
            hasLength(beforeConflicts.length + 1),
          );
          expect(initial.inventory.conflicts.last.eventId, retry.eventId);
          expect(initial.stockUnits.allUnpacks, beforeUnpacks);
          expect(initial.inventory.stockFor('su-2'), beforeStock['su-2']);
          expect(initial.inventory.stockFor('su-1'), beforeStock['su-1']);
        }
      }

      checkBranch(initialSourceStock: 1);
      checkBranch(initialSourceStock: 2);
    });

    test('配对异常优先与库存冲突分支：跨组 pair.created 原子性、同向重复不抛、停用 ignores', () {
      final base = wpt2BasePhysical;
      final createdA = wpt2Event(
        'stock.unit.created',
        wpt2Created(stockUnitId: 'su-1', barcode: '6900000000001'),
        physical: base + 10,
        seq: 1,
      );
      final createdB = wpt2Event(
        'stock.unit.created',
        wpt2Created(stockUnitId: 'su-2', barcode: '6900000000002', unit: '箱'),
        physical: base + 11,
        seq: 2,
      );
      final createdC = wpt2Event(
        'stock.unit.created',
        wpt2Created(stockUnitId: 'su-3', barcode: '6900000000003', unit: '盒'),
        physical: base + 12,
        seq: 3,
      );
      final joinA = wpt2Event(
        'stock.unit.group.joined',
        <String, Object?>{
          'stock_unit_id': 'su-1',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        },
        physical: base + 13,
        seq: 4,
      );
      final joinB = wpt2Event(
        'stock.unit.group.joined',
        <String, Object?>{
          'stock_unit_id': 'su-2',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        },
        physical: base + 14,
        seq: 5,
      );
      final joinC = wpt2Event(
        'stock.unit.group.joined',
        <String, Object?>{
          'stock_unit_id': 'su-3',
          'group_id': 'group-2',
          'operator_id': 'op-1',
        },
        physical: base + 15,
        seq: 6,
      );

      final crossGroup = wpt2Event(
        'stock.unit.pair.created',
        wpt2PairCreated(
          pairId: 'pair-cross',
          sourceStockUnitId: 'su-1',
          targetStockUnitId: 'su-3',
        ),
        physical: base + 20,
        seq: 7,
      );
      final crossProjection = LedgerProjection()
        ..applyAll(<LedgerEvent>[
          createdA,
          createdB,
          createdC,
          joinA,
          joinB,
          joinC,
        ]);
      expect(
        () => crossProjection.apply(crossGroup),
        throwsA(isA<StockUnitPairException>()),
      );
      expect(crossProjection.stockUnits.pair('pair-cross'), isNull);
      expect(crossProjection.hasApplied(crossGroup.eventId), isFalse);

      final pairOld = wpt2Event(
        'stock.unit.pair.created',
        wpt2PairCreated(
          pairId: 'pair-old',
          sourceStockUnitId: 'su-2',
          targetStockUnitId: 'su-1',
        ),
        physical: base + 21,
        seq: 8,
      );
      final pairRemoved = wpt2Event(
        'stock.unit.pair.removed',
        wpt2PairRemoved('pair-old'),
        physical: base + 22,
        seq: 9,
      );
      final duplicateDirection = wpt2Event(
        'stock.unit.pair.created',
        wpt2PairCreated(
          pairId: 'pair-old',
          sourceStockUnitId: 'su-2',
          targetStockUnitId: 'su-1',
        ),
        physical: base + 23,
        seq: 10,
      );
      final duplicateProjection = LedgerProjection()
        ..applyAll(<LedgerEvent>[
          createdA,
          createdB,
          joinA,
          joinB,
          pairOld,
          pairRemoved,
          duplicateDirection,
        ]);
      expect(duplicateProjection.stockUnits.pair('pair-old')!.active, isTrue);
      expect(
        duplicateProjection.stockUnits.pair('pair-old')!.createdEventId,
        pairOld.eventId,
      );
      expect(
        duplicateProjection.stockUnits.activePairsForSource('su-2'),
        hasLength(1),
      );
      expect(
        duplicateProjection.hasApplied(duplicateDirection.eventId),
        isTrue,
      );

      final activated = LedgerProjection()
        ..applyAll(<LedgerEvent>[
          createdA,
          createdB,
          joinA,
          joinB,
          pairOld,
          wpt2Event(
            'stock.unit.deactivated',
            <String, Object?>{'stock_unit_id': 'su-1', 'reason': '停用'},
            physical: base + 24,
            seq: 11,
          ),
          wpt2Event(
            'stock.unpacked',
            wpt2Unpacked(
              unpackId: 'unpack-deactivated',
              sourceStockUnitId: 'su-2',
              targetStockUnitId: 'su-1',
              actualQty: 1,
            ),
            physical: base + 25,
            seq: 12,
          ),
        ]);
      expect(activated.stockUnits.hasActivePair('su-2', 'su-1'), isFalse);
      expect(activated.stockUnits.allUnpacks, isEmpty);
      expect(activated.inventory.conflictCount, 0);

      final conflictBranch = LedgerProjection()
        ..applyAll(<LedgerEvent>[
          createdA,
          createdB,
          joinA,
          joinB,
          pairOld,
          wpt2Event(
            'stock.unpacked',
            wpt2Unpacked(
              unpackId: 'unpack-empty',
              sourceStockUnitId: 'su-2',
              targetStockUnitId: 'su-1',
              actualQty: 2,
            ),
            physical: base + 26,
            seq: 12,
          ),
        ]);
      final conflictEvent = conflictBranch.inventory.conflicts.single;
      expect(
        conflictBranch.stockUnits.isConflictEvent(conflictEvent.eventId),
        isTrue,
      );
      expect(conflictBranch.stockUnits.allUnpacks, isEmpty);
      expect(conflictBranch.inventory.stockFor('su-2'), 0);
    });
  });

  group('WP-2 快照往返、对账清理与活体抑制', () {
    List<LedgerEvent> conflictEvents() {
      final base = wpt2BasePhysical;
      return <LedgerEvent>[
        wpt2Event(
          'stock.unit.created',
          wpt2Created(stockUnitId: 'su-1', barcode: '6900000000001'),
          physical: base + 10,
          seq: 1,
        ),
        wpt2Event(
          'stock.unit.created',
          wpt2Created(stockUnitId: 'su-2', barcode: '6900000000002', unit: '箱'),
          physical: base + 11,
          seq: 2,
        ),
        wpt2Event(
          'stock.unit.group.joined',
          <String, Object?>{
            'stock_unit_id': 'su-1',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          },
          physical: base + 12,
          seq: 3,
        ),
        wpt2Event(
          'stock.unit.group.joined',
          <String, Object?>{
            'stock_unit_id': 'su-2',
            'group_id': 'group-1',
            'operator_id': 'op-1',
          },
          physical: base + 13,
          seq: 4,
        ),
        wpt2Event(
          'stock.unit.pair.created',
          wpt2PairCreated(
            pairId: 'pair-1',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
          ),
          physical: base + 14,
          seq: 5,
        ),
        wpt2Event(
          'stock.unpacked',
          wpt2Unpacked(
            unpackId: 'unpack-conflict',
            sourceStockUnitId: 'su-2',
            targetStockUnitId: 'su-1',
            actualQty: 3,
          ),
          physical: base + 20,
          seq: 6,
        ),
      ];
    }

    test('快照 toJson/fromJson 往返保留冲突抑制集合，catchUp 不重放冲突拆箱单', () {
      final events = conflictEvents();
      final projection = LedgerProjection.rebuild(events);
      final conflictEventId = projection.inventory.conflicts.single.eventId;
      expect(projection.stockUnits.isConflictEvent(conflictEventId), isTrue);
      expect(projection.stockUnits.allUnpacks, isEmpty);

      final snapshot = projection.snapshot();
      expect(
        snapshot.schemaVersion,
        LedgerProjectionSnapshot.currentSchemaVersion,
      );
      final parsed = LedgerProjectionSnapshot.fromJson(snapshot.toJson());
      final restored = LedgerProjection.fromSnapshot(parsed);
      expect(restored.stockUnits.isConflictEvent(conflictEventId), isTrue);
      expect(restored.stockUnits.unpack('unpack-conflict'), isNull);
      expect(restored.inventory.conflicts.single.eventId, conflictEventId);

      restored.catchUp(events);
      expect(restored.stockUnits.allUnpacks, isEmpty);
      expect(restored.inventory.conflictCount, 1);

      final tail = wpt2Event(
        'stock.moved',
        wpt2Moved(
          movementId: 'm-tail',
          stockUnitId: 'su-2',
          direction: 'in',
          qty: 4,
        ),
        physical: wpt2BasePhysical + 50,
        seq: 7,
      );
      restored.catchUp(<LedgerEvent>[tail]);
      expect(restored.inventory.stockFor('su-2'), 4);
    });

    test('对端快照同时携带 conflicts 与冲突拆箱单时 fromSnapshot 双向对账清理', () {
      final projection = LedgerProjection.rebuild(conflictEvents());
      final conflict = projection.inventory.conflicts.single;
      final snapshot = projection.snapshot();
      final state = <String, Object?>{
        for (final entry in snapshot.state.entries) entry.key: entry.value,
      };
      final stockUnits = Map<String, Object?>.from(
        state['stock_units']! as Map,
      );
      stockUnits.remove('conflict_unpack_event_ids');
      final unpacks = <Object?>[
        for (final raw in stockUnits['stock_unpacks']! as List<Object?>)
          Map<String, Object?>.from(raw as Map),
        StockUnpackRecord(
          unpackId: 'unpack-conflict',
          sourceStockUnitId: 'su-2',
          targetStockUnitId: 'su-1',
          actualQty: 3,
          operatorId: 'op-1',
          authorizedBy: '',
          note: '',
          occurredAt: DateTime.fromMillisecondsSinceEpoch(
            wpt2BasePhysical + 20,
            isUtc: true,
          ),
          eventId: conflict.eventId,
          hlc: Hlc(
            physical: wpt2BasePhysical + 20,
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
      final restored = LedgerProjection.fromSnapshot(peerSnapshot);
      expect(restored.stockUnits.unpack('unpack-conflict'), isNull);
      expect(restored.stockUnits.allUnpacks, isEmpty);
      expect(restored.stockUnits.isConflictEvent(conflict.eventId), isTrue);
      expect(restored.inventory.conflicts.single.eventId, conflict.eventId);

      restored.catchUp(conflictEvents());
      expect(restored.stockUnits.allUnpacks, isEmpty);
      expect(restored.inventory.conflictCount, 1);
    });

    test('isStockUnitUnpackSuppressed 活体：快照恢复后入库再重放冲突事件仍不扣库存', () {
      final base = wpt2BasePhysical;
      final events = conflictEvents();
      final projection = LedgerProjection.rebuild(events);
      final conflictEvent = events.last;
      expect(
        projection.stockUnits.isConflictEvent(conflictEvent.eventId),
        isTrue,
      );

      final restored = LedgerProjection.fromSnapshot(
        LedgerProjectionSnapshot.fromJson(projection.snapshot().toJson()),
      );
      restored.apply(
        wpt2Event(
          'stock.moved',
          wpt2Moved(
            movementId: 'm-backfill',
            stockUnitId: 'su-2',
            direction: 'in',
            qty: 5,
          ),
          physical: base + 40,
          seq: 7,
        ),
      );
      expect(restored.inventory.stockFor('su-2'), 5);
      final effectsBefore =
          restored.inventory.toJson()['stock_unpacks'] as List<Object?>;
      final unpacksBefore = restored.stockUnits.allUnpacks.length;

      restored.inventory.apply(conflictEvent);
      expect(restored.inventory.stockFor('su-2'), 5);
      expect(restored.inventory.toJson()['stock_unpacks'], effectsBefore);
      expect(restored.stockUnits.allUnpacks, hasLength(unpacksBefore));
    });

    test('同 pairId 生命周期 HLC 收敛与 last_hlc 快照往返', () {
      final base = wpt2BasePhysical;
      final hlc1 = Hlc(physical: base + 10, logical: 0, deviceId: 'device-a');
      final hlc2 = Hlc(physical: base + 20, logical: 0, deviceId: 'device-a');
      final hlc3 = Hlc(physical: base + 30, logical: 0, deviceId: 'device-a');
      final createdA = wpt2Event(
        'stock.unit.created',
        wpt2Created(stockUnitId: 'su-1', barcode: '6900000000001'),
        physical: base + 1,
        seq: 1,
      );
      final createdB = wpt2Event(
        'stock.unit.created',
        wpt2Created(stockUnitId: 'su-2', barcode: '6900000000002', unit: '箱'),
        physical: base + 2,
        seq: 2,
      );
      final joinedA = wpt2Event(
        'stock.unit.group.joined',
        <String, Object?>{
          'stock_unit_id': 'su-1',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        },
        physical: base + 3,
        seq: 3,
      );
      final joinedB = wpt2Event(
        'stock.unit.group.joined',
        <String, Object?>{
          'stock_unit_id': 'su-2',
          'group_id': 'group-1',
          'operator_id': 'op-1',
        },
        physical: base + 4,
        seq: 4,
      );
      final pairCreated = wpt2Event(
        'stock.unit.pair.created',
        wpt2PairCreated(
          pairId: 'pair-1',
          sourceStockUnitId: 'su-2',
          targetStockUnitId: 'su-1',
        ),
        physical: hlc1.physical,
        seq: 5,
      );
      final pairRemoved = wpt2Event(
        'stock.unit.pair.removed',
        wpt2PairRemoved('pair-1'),
        physical: hlc2.physical,
        seq: 6,
      );
      final pairRevived = wpt2Event(
        'stock.unit.pair.created',
        wpt2PairCreated(
          pairId: 'pair-1',
          sourceStockUnitId: 'su-2',
          targetStockUnitId: 'su-1',
        ),
        physical: hlc3.physical,
        seq: 7,
      );
      final lateRemoved = wpt2Event(
        'stock.unit.pair.removed',
        wpt2PairRemoved('pair-1'),
        physical: hlc2.physical,
        seq: 8,
      );
      final events = <LedgerEvent>[
        createdA,
        createdB,
        joinedA,
        joinedB,
        pairCreated,
        pairRemoved,
        pairRevived,
        lateRemoved,
      ];

      final baseline = LedgerProjection.rebuild(events);
      final pair = baseline.stockUnits.pair('pair-1')!;
      expect(pair.active, isTrue);
      expect(pair.lastHlc, hlc3);
      expect(pair.createdEventId, pairCreated.eventId);
      expect(baseline.stockUnits.hasActivePair('su-2', 'su-1'), isTrue);

      for (final order in <List<LedgerEvent>>[
        events,
        events.reversed.toList(),
        for (final seed in <int>[1, 7, 42])
          List<LedgerEvent>.of(events)..shuffle(Random(seed)),
      ]) {
        for (final projection in <LedgerProjection>[
          LedgerProjection.rebuild(order),
          LedgerProjection()..applyAll(order),
          LedgerProjection()..catchUp(order),
        ]) {
          final restoredPair = projection.stockUnits.pair('pair-1')!;
          expect(restoredPair.active, isTrue);
          expect(restoredPair.lastHlc, hlc3);
          expect(restoredPair.createdEventId, pairCreated.eventId);
        }
      }

      final snapshot = baseline.snapshot();
      final fromSnapshot = LedgerProjection.fromSnapshot(
        LedgerProjectionSnapshot.fromJson(snapshot.toJson()),
      );
      expect(fromSnapshot.stockUnits.pair('pair-1')!.lastHlc, hlc3);
      expect(fromSnapshot.stockUnits.pair('pair-1')!.active, isTrue);
    });
  });
}
