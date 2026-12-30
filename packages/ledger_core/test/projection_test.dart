import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

final DateTime _base = DateTime.utc(2026, 3, 1, 8);

var _eventCounter = 0;

String _nextEventId() {
  _eventCounter++;
  final hex = _eventCounter.toRadixString(16).padLeft(12, '0');
  return '01930000-0000-7000-8000-$hex';
}

LedgerEvent _event({
  required String type,
  required Map<String, Object?> payload,
  required int seq,
  String deviceId = 'device-a',
  DateTime? at,
}) {
  final occurredAt = at ?? _base.add(Duration(seconds: seq));
  return LedgerEvent.create(
    eventId: _nextEventId(),
    storeId: 'store-1',
    deviceId: deviceId,
    seq: seq,
    type: type,
    payload: payload,
    hlc: Hlc(
      physical: occurredAt.millisecondsSinceEpoch,
      logical: 0,
      deviceId: deviceId,
    ),
    occurredAt: occurredAt,
    receivedAt: occurredAt,
  );
}

Map<String, Object?> _productPayload(
  String stockUnitId, {
  num initialPrice = 10,
  String name = '测试商品',
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'barcode': 'SKU-$stockUnitId',
  'name': name,
  'category': '食品',
  'unit': '个',
  'price_cents': (initialPrice * 100).round(),
  'operator_id': 'op-1',
};

Map<String, Object?> _stockUnitCreated(
  String stockUnitId, {
  num initialPrice = 10,
  String barcode = 'SKU-1',
  String name = '测试商品',
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'barcode': barcode,
  'name': name,
  'category': '食品',
  'unit': '个',
  'price_cents': (initialPrice * 100).round(),
  'operator_id': 'op-1',
};

Map<String, Object?> _stockUnitPriceUpdated(
  String stockUnitId, {
  required num oldPrice,
  required num newPrice,
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'changed_fields': <Object?>[
    <String, Object?>{'price_cents': (newPrice * 100).round()},
  ],
  'old_values': <String, Object?>{'price_cents': (oldPrice * 100).round()},
  'effective_at': '2026-03-01T08:00:00Z',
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

Map<String, Object?> _salePayload(
  String saleId, {
  required num total,
  String shiftId = 'shift-1',
  String method = 'cash',
  String stockUnitId = 'p1',
}) => <String, Object?>{
  'sale_id': saleId,
  'lines': <Object?>[
    <String, Object?>{
      'stock_unit_id': stockUnitId,
      'sku': 'SKU-$stockUnitId',
      'name': '商品',
      'qty': 1,
      'unit_price': total,
      'discount': 0,
    },
  ],
  'payments': <Object?>[
    <String, Object?>{'method': method, 'amount': total},
  ],
  'total': total,
  'operator_id': 'op-1',
  'shift_id': shiftId,
};

Map<String, Object?> _returnPayload(
  String returnId,
  String originalSaleId, {
  required num amount,
  String method = 'cash',
  String stockUnitId = 'p1',
}) => <String, Object?>{
  'return_id': returnId,
  'original_sale_id': originalSaleId,
  'lines': <Object?>[
    <String, Object?>{
      'stock_unit_id': stockUnitId,
      'sku': 'SKU-$stockUnitId',
      'name': '商品',
      'qty': 1,
      'unit_price': amount,
      'discount': 0,
    },
  ],
  'refund_method': method,
  'operator_id': 'op-1',
};

Map<String, Object?> _shiftOpenPayload(
  String shiftId, {
  num openingCash = 200,
}) => <String, Object?>{
  'shift_id': shiftId,
  'operator_id': 'op-1',
  'opening_cash': openingCash,
};

Map<String, Object?> _shiftClosePayload(
  String shiftId, {
  required num closingCash,
  required num expectedCash,
  required num variance,
}) => <String, Object?>{
  'shift_id': shiftId,
  'closing_cash': closingCash,
  'expected_cash': expectedCash,
  'variance': variance,
};

void main() {
  group('商品与价格历史投影', () {
    test('stock.unit.created 建立可售商品，stock.unit.updated 改价并保留历史', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event(
          type: 'stock.unit.created',
          payload: _stockUnitCreated('su-1', initialPrice: 10),
          seq: 1,
        ),
        _event(
          type: 'stock.unit.updated',
          payload: _stockUnitPriceUpdated('su-1', oldPrice: 10, newPrice: 12),
          seq: 2,
        ),
        _event(
          type: 'stock.unit.updated',
          payload: _stockUnitPriceUpdated('su-1', oldPrice: 12, newPrice: 11.5),
          seq: 3,
        ),
      ]);

      final unit = projection.stockUnits.stockUnit('su-1');
      expect(unit, isNotNull);
      expect(unit!.barcode, 'SKU-1');
      expect(unit.name, '测试商品');
      expect(unit.priceCents, 1150);

      final history = projection.stockUnits.priceHistory('su-1');
      expect(history, hasLength(2));
      expect(history[0].oldPrice, Money.fromYuan(10));
      expect(history[0].newPrice, Money.fromYuan(12));
      expect(history[1].newPrice, Money.fromYuan(11.5));
    });

    test('stock.unit.updated 按字段级 LWW 合并并联动商品视图', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event(
          type: 'stock.unit.created',
          payload: _productPayload('p1'),
          seq: 1,
        ),
        _event(
          type: 'stock.unit.updated',
          payload: <String, Object?>{
            'stock_unit_id': 'p1',
            'changed_fields': <Object?>[
              <String, Object?>{'name': '新名称'},
              <String, Object?>{'category': '饮料'},
            ],
            'old_values': <String, Object?>{'name': '测试商品'},
          },
          seq: 2,
        ),
        _event(
          type: 'stock.unit.deactivated',
          payload: <String, Object?>{'stock_unit_id': 'p1', 'reason': ''},
          seq: 3,
        ),
        _event(
          type: 'stock.unit.reactivated',
          payload: <String, Object?>{'stock_unit_id': 'p1'},
          seq: 4,
        ),
      ]);

      final unit = projection.stockUnits.stockUnit('p1')!;
      expect(unit.name, '新名称');
      expect(unit.category, '饮料');
      expect(unit.active, isTrue);
    });

    test('allPriceChanges 按全局 HLC 排序', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event(
          type: 'stock.unit.created',
          payload: _stockUnitCreated('pA', barcode: 'SKU-pA'),
          seq: 1,
          at: _base.add(const Duration(minutes: 1)),
        ),
        _event(
          type: 'stock.unit.created',
          payload: _stockUnitCreated('pB', barcode: 'SKU-pB'),
          seq: 2,
          at: _base.add(const Duration(minutes: 2)),
        ),
        _event(
          type: 'stock.unit.updated',
          payload: _stockUnitPriceUpdated('pA', oldPrice: 10, newPrice: 11),
          seq: 3,
          at: _base.add(const Duration(minutes: 3)),
        ),
        _event(
          type: 'stock.unit.updated',
          payload: _stockUnitPriceUpdated('pB', oldPrice: 10, newPrice: 12),
          seq: 4,
          at: _base.add(const Duration(minutes: 4)),
        ),
        _event(
          type: 'stock.unit.updated',
          payload: _stockUnitPriceUpdated('pA', oldPrice: 11, newPrice: 13),
          seq: 5,
          at: _base.add(const Duration(minutes: 5)),
        ),
      ]);

      expect(
        projection.stockUnits.allPriceChanges
            .map((record) => record.stockUnitId)
            .toList(),
        <String>['pA', 'pB', 'pA'],
      );
    });
  });

  group('库存投影', () {
    test('库存 = 初始 + Σ(入库 − 出库)，不存可变字段', () {
      final projection = LedgerProjection.rebuild(
        <LedgerEvent>[
          _event(
            type: 'stock.moved',
            payload: _stockPayload('m1', 'p1', 'in', 5),
            seq: 1,
          ),
          _event(
            type: 'stock.moved',
            payload: _stockPayload('m2', 'p1', 'out', 3),
            seq: 2,
          ),
          _event(
            type: 'stock.moved',
            payload: _stockPayload('m3', 'p1', 'in', 2),
            seq: 3,
          ),
        ],
        initialStock: <String, num>{'p1': 10},
      );

      expect(projection.inventory.stockFor('p1'), 14);
      expect(projection.inventory.stockLevels, <String, num>{'p1': 14});
      expect(projection.inventory.movementsFor('p1'), hasLength(3));
      expect(projection.inventory.initialStockFor('p1'), 10);
    });

    test('盘点事件把库存重置为盘点数，并保留流水', () {
      final projection = LedgerProjection.rebuild(
        <LedgerEvent>[
          _event(
            type: 'stock.moved',
            payload: _stockPayload('m1', 'p1', 'in', 5),
            seq: 1,
          ),
          _event(
            type: 'stock.moved',
            payload: _stockPayload('m2', 'p1', 'adjust', 8),
            seq: 2,
          ),
          _event(
            type: 'stock.moved',
            payload: _stockPayload('m3', 'p1', 'out', 2),
            seq: 3,
          ),
        ],
        initialStock: <String, num>{'p1': 10},
      );

      expect(projection.inventory.stockFor('p1'), 6);
      final movements = projection.inventory.movementsFor('p1');
      expect(movements.map((movement) => movement.delta), <num>[5, -7, -2]);
    });
  });

  group('销售汇总投影', () {
    test('收银/退货/冲正分别统计，净额 = 收银 − 退货 − 冲正', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-1', total: 100, method: 'cash'),
          seq: 1,
        ),
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-2', total: 50, method: 'card'),
          seq: 2,
        ),
        _event(
          type: 'return.committed',
          payload: _returnPayload('return-1', 'sale-1', amount: 30),
          seq: 3,
        ),
        _event(
          type: 'sale.voided',
          payload: <String, Object?>{
            'sale_id': 'sale-2',
            'reason': '误操作',
            'operator_id': 'op-1',
          },
          seq: 4,
        ),
      ]);

      final summary = projection.sales.summary;
      expect(summary.grossSales, Money.fromYuan(150));
      expect(summary.returnsTotal, Money.fromYuan(30));
      expect(summary.voidsTotal, Money.fromYuan(50));
      expect(summary.netSales, Money.fromYuan(70));
      expect(summary.saleCount, 2);
      expect(summary.returnCount, 1);
      expect(summary.voidCount, 1);
      expect(summary.paymentTotals['cash'], Money.fromYuan(70));
      expect(summary.paymentTotals['card'], Money.fromYuan(0));
    });

    test('退货与冲正归入原收银单所属班次', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-1', total: 100, shiftId: 'shift-1'),
          seq: 1,
        ),
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-2', total: 50, shiftId: 'shift-2'),
          seq: 2,
        ),
        _event(
          type: 'return.committed',
          payload: _returnPayload('return-1', 'sale-1', amount: 30),
          seq: 3,
        ),
        _event(
          type: 'sale.voided',
          payload: <String, Object?>{
            'sale_id': 'sale-2',
            'reason': '误操作',
            'operator_id': 'op-1',
          },
          seq: 4,
        ),
      ]);

      final first = projection.sales.summaryForShift('shift-1');
      expect(first.grossSales, Money.fromYuan(100));
      expect(first.returnsTotal, Money.fromYuan(30));
      expect(first.voidsTotal, Money.fromYuan(0));
      expect(first.netSales, Money.fromYuan(70));

      final second = projection.sales.summaryForShift('shift-2');
      expect(second.grossSales, Money.fromYuan(50));
      expect(second.voidsTotal, Money.fromYuan(50));
      expect(second.netSales, Money.fromYuan(0));
    });

    test('按日汇总以事件 occurredAt 归日', () {
      final dayOne = DateTime.utc(2026, 3, 1, 10);
      final dayTwo = DateTime.utc(2026, 3, 2, 10);
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-1', total: 100),
          seq: 1,
          at: dayOne,
        ),
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-2', total: 50),
          seq: 2,
          at: dayTwo,
        ),
        _event(
          type: 'return.committed',
          payload: _returnPayload('return-1', 'sale-2', amount: 20),
          seq: 3,
          at: dayTwo.add(const Duration(hours: 1)),
        ),
      ]);

      final summaries = projection.dailySummaries();
      expect(summaries['2026-03-01']!.netSales, Money.fromYuan(100));
      expect(summaries['2026-03-02']!.grossSales, Money.fromYuan(50));
      expect(summaries['2026-03-02']!.returnsTotal, Money.fromYuan(20));
      expect(summaries['2026-03-02']!.netSales, Money.fromYuan(30));
      expect(
        projection.sales.summaryForDate(dayOne).netSales,
        Money.fromYuan(100),
      );
    });
  });

  group('班次投影', () {
    test('班次开关班与班结视图计算应有现金', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event(
          type: 'shift.opened',
          payload: _shiftOpenPayload('shift-1', openingCash: 200),
          seq: 1,
        ),
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-1', total: 80, method: 'cash'),
          seq: 2,
        ),
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-2', total: 40, method: 'card'),
          seq: 3,
        ),
        _event(
          type: 'shift.closed',
          payload: _shiftClosePayload(
            'shift-1',
            closingCash: 280,
            expectedCash: 280,
            variance: 0,
          ),
          seq: 4,
        ),
      ]);

      final shift = projection.shifts.shift('shift-1')!;
      expect(shift.openedEventId, isNotEmpty);
      expect(shift.closed, isTrue);
      expect(shift.closingCash, Money.fromYuan(280));

      final report = projection.shiftReport('shift-1')!;
      expect(report.expectedCash, Money.fromYuan(280));
      expect(report.sales.grossSales, Money.fromYuan(120));
      expect(report.sales.paymentTotals['cash'], Money.fromYuan(80));
    });
  });

  group('确定性重建与快照', () {
    test('相同事件集合无论输入顺序如何，重建结果一致', () {
      final events = <LedgerEvent>[
        _event(
          type: 'stock.unit.created',
          payload: _stockUnitCreated('p1', initialPrice: 10),
          seq: 1,
        ),
        _event(
          type: 'stock.moved',
          payload: _stockPayload('m1', 'p1', 'in', 5),
          seq: 2,
        ),
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-1', total: 30),
          seq: 3,
        ),
        _event(
          type: 'stock.unit.updated',
          payload: _stockUnitPriceUpdated('p1', oldPrice: 10, newPrice: 12),
          seq: 4,
        ),
      ];

      final forward = LedgerProjection.rebuild(events);
      final reversed = LedgerProjection.rebuild(events.reversed);
      final shuffled = LedgerProjection.rebuild(<LedgerEvent>[
        events[2],
        events[0],
        events[3],
        events[1],
      ]);

      expect(forward.snapshot().contentHash, reversed.snapshot().contentHash);
      expect(forward.snapshot().contentHash, shuffled.snapshot().contentHash);
      expect(forward.inventory.stockFor('p1'), 5);
      expect(forward.stockUnits.stockUnit('p1')!.priceCents, 1200);
      expect(forward.sales.grossSales, Money.fromYuan(30));
    });

    test('跨设备事件按 HLC 全序合并且结果确定', () {
      final events = <LedgerEvent>[
        _event(
          type: 'stock.unit.created',
          payload: _stockUnitCreated('p1', initialPrice: 10),
          seq: 1,
          deviceId: 'device-a',
          at: DateTime.utc(2026, 3, 1, 8),
        ),
        _event(
          type: 'stock.unit.updated',
          payload: _stockUnitPriceUpdated('p1', oldPrice: 10, newPrice: 13),
          seq: 1,
          deviceId: 'device-b',
          at: DateTime.utc(2026, 3, 1, 8, 0, 1),
        ),
        _event(
          type: 'stock.moved',
          payload: _stockPayload('m1', 'p1', 'in', 2),
          seq: 2,
          deviceId: 'device-a',
          at: DateTime.utc(2026, 3, 1, 8, 0, 2),
        ),
      ];

      final forward = LedgerProjection.rebuild(events);
      final reversed = LedgerProjection.rebuild(events.reversed);

      expect(forward.snapshot().contentHash, reversed.snapshot().contentHash);
      expect(forward.stockUnits.stockUnit('p1')!.priceCents, 1300);
      expect(forward.inventory.stockFor('p1'), 2);
      expect(forward.versionVector, <String, int>{
        'device-a': 2,
        'device-b': 1,
      });
    });

    test('重复 event_id 幂等，不会重复计账', () {
      final event = _event(
        type: 'sale.committed',
        payload: _salePayload('sale-1', total: 100),
        seq: 1,
      );
      final projection = LedgerProjection();
      projection.applyAll(<LedgerEvent>[event, event]);

      expect(projection.appliedEventCount, 1);
      expect(projection.sales.grossSales, Money.fromYuan(100));
    });

    test('快照恢复后回放尾部事件与全量重建一致', () {
      final events = <LedgerEvent>[
        _event(
          type: 'stock.unit.created',
          payload: _stockUnitCreated('p1', initialPrice: 10),
          seq: 1,
        ),
        _event(
          type: 'stock.unit.updated',
          payload: _stockUnitPriceUpdated('p1', oldPrice: 10, newPrice: 12),
          seq: 2,
        ),
        _event(
          type: 'stock.moved',
          payload: _stockPayload('m1', 'p1', 'in', 5),
          seq: 3,
        ),
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-1', total: 30),
          seq: 4,
        ),
        _event(
          type: 'return.committed',
          payload: _returnPayload('return-1', 'sale-1', amount: 10),
          seq: 5,
        ),
      ];

      final full = LedgerProjection.rebuild(events);
      final partial = LedgerProjection();
      partial.applyAll(events.take(2));
      final restored = LedgerProjection.fromSnapshot(partial.snapshot());
      restored.catchUp(events.skip(2));

      expect(restored.snapshot().contentHash, full.snapshot().contentHash);
      expect(restored.appliedEventCount, 5);
      expect(restored.inventory.stockFor('p1'), 5);
      expect(restored.stockUnits.stockUnit('p1')!.priceCents, 1200);
      expect(restored.sales.summary.netSales, Money.fromYuan(20));
    });

    test('投影快照 JSON 往返保持内容哈希一致', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event(
          type: 'stock.unit.created',
          payload: _productPayload('p1'),
          seq: 1,
        ),
        _event(
          type: 'stock.moved',
          payload: _stockPayload('m1', 'p1', 'in', 3),
          seq: 2,
        ),
      ]);
      final snapshot = projection.snapshot();
      final roundTripped = LedgerProjectionSnapshot.fromJson(snapshot.toJson());

      expect(roundTripped.contentHash, snapshot.contentHash);
      expect(roundTripped.appliedEventCount, 2);
      expect(roundTripped.watermark, snapshot.watermark);
    });

    test('1 万条事件投影重建 ≤ 2 秒', () {
      final events = <LedgerEvent>[
        _event(
          type: 'stock.unit.created',
          payload: _productPayload('p1'),
          seq: 1,
          at: DateTime.utc(2026, 1, 1),
        ),
      ];
      final start = DateTime.utc(2026, 1, 1);
      for (var index = 1; index < 10000; index++) {
        events.add(
          _event(
            type: 'stock.moved',
            payload: _stockPayload('m-$index', 'p1', 'in', 1),
            seq: index + 1,
            at: start.add(Duration(milliseconds: index)),
          ),
        );
      }

      final stopwatch = Stopwatch()..start();
      final projection = LedgerProjection.rebuild(events);
      stopwatch.stop();

      expect(projection.appliedEventCount, 10000);
      expect(projection.inventory.stockFor('p1'), 9999);
      expect(stopwatch.elapsedMilliseconds, lessThan(2000));
    });
  });

  group('stock.unit.deleted 跨子投影 HLC 全序一致', () {
    Map<String, Object?> deletedPayload(String stockUnitId) =>
        <String, Object?>{
          'stock_unit_id': stockUnitId,
          'reason': '误建/录入错误',
          'operator_id': 'op-1',
        };

    Map<String, Object?> unpackedPayload(
      String unpackId,
      String source,
      String target,
    ) => <String, Object?>{
      'unpack_id': unpackId,
      'source_stock_unit_id': source,
      'target_stock_unit_id': target,
      'actual_qty': 3,
      'operator_id': 'op-1',
      'authorized_by': 'mgr-1',
      'note': '',
    };

    Map<String, Object?> groupJoinedPayload(
      String stockUnitId,
      String groupId,
    ) => <String, Object?>{
      'stock_unit_id': stockUnitId,
      'group_id': groupId,
      'operator_id': 'op-1',
    };

    List<LedgerEvent> lateUnpackEvents({required bool deleteSource}) =>
        <LedgerEvent>[
          _event(
            type: 'stock.unit.created',
            payload: _stockUnitCreated('A', barcode: 'SKU-A'),
            seq: 1,
            at: _base,
          ),
          _event(
            type: 'stock.unit.created',
            payload: _stockUnitCreated('B', barcode: 'SKU-B'),
            seq: 2,
            at: _base.add(const Duration(seconds: 1)),
          ),
          _event(
            type: 'stock.unit.group.joined',
            payload: groupJoinedPayload('A', 'g-1'),
            seq: 3,
            at: _base.add(const Duration(seconds: 2)),
          ),
          _event(
            type: 'stock.unit.group.joined',
            payload: groupJoinedPayload('B', 'g-1'),
            seq: 4,
            at: _base.add(const Duration(seconds: 3)),
          ),
          _event(
            type: 'stock.unit.pair.created',
            payload: <String, Object?>{
              'pair_id': 'pair-1',
              'source_stock_unit_id': 'A',
              'target_stock_unit_id': 'B',
              'operator_id': 'op-1',
            },
            seq: 5,
            at: _base.add(const Duration(seconds: 4)),
          ),
          _event(
            type: 'stock.moved',
            payload: _stockPayload('m1', 'A', 'in', 10),
            seq: 6,
            at: _base.add(const Duration(seconds: 5)),
          ),
          _event(
            type: 'stock.unit.deleted',
            payload: deletedPayload(deleteSource ? 'A' : 'B'),
            seq: 7,
            at: _base.add(const Duration(seconds: 100)),
          ),
          _event(
            type: 'stock.unpacked',
            payload: unpackedPayload('unpack-late', 'A', 'B'),
            seq: 8,
            at: _base.add(const Duration(seconds: 200)),
          ),
        ];

    test('晚于墓碑的 stock.unpacked 跨两投影一致忽略（源/目标变体）', () {
      for (final deleteSource in <bool>[true, false]) {
        final events = lateUnpackEvents(deleteSource: deleteSource);
        for (final order in <List<LedgerEvent>>[
          events,
          events.reversed.toList(),
        ]) {
          final projection = LedgerProjection.rebuild(order);
          expect(projection.stockUnits.unpack('unpack-late'), isNull);
          expect(projection.stockUnits.allUnpacks, isEmpty);
          expect(projection.inventory.stockFor('A'), 10);
          expect(projection.inventory.stockFor('B'), 0);
          expect(projection.inventory.toJson()['stock_unpacks'], isEmpty);
          expect(projection.inventory.conflictCount, 0);

          final applied = LedgerProjection()..applyAll(order);
          expect(applied.stockUnits.unpack('unpack-late'), isNull);
          expect(applied.stockUnits.allUnpacks, isEmpty);
          expect(applied.inventory.stockFor('A'), 10);
          expect(applied.inventory.stockFor('B'), 0);
        }
      }
    });

    test('早于删除的正常拆箱生效且墓碑只移除库存单位并保留历史拆箱记录', () {
      final events = <LedgerEvent>[
        _event(
          type: 'stock.unit.created',
          payload: _stockUnitCreated('A', barcode: 'SKU-A'),
          seq: 1,
          at: _base,
        ),
        _event(
          type: 'stock.unit.created',
          payload: _stockUnitCreated('B', barcode: 'SKU-B'),
          seq: 2,
          at: _base.add(const Duration(seconds: 1)),
        ),
        _event(
          type: 'stock.unit.group.joined',
          payload: groupJoinedPayload('A', 'g-1'),
          seq: 3,
          at: _base.add(const Duration(seconds: 2)),
        ),
        _event(
          type: 'stock.unit.group.joined',
          payload: groupJoinedPayload('B', 'g-1'),
          seq: 4,
          at: _base.add(const Duration(seconds: 3)),
        ),
        _event(
          type: 'stock.unit.pair.created',
          payload: <String, Object?>{
            'pair_id': 'pair-1',
            'source_stock_unit_id': 'A',
            'target_stock_unit_id': 'B',
            'operator_id': 'op-1',
          },
          seq: 5,
          at: _base.add(const Duration(seconds: 4)),
        ),
        _event(
          type: 'stock.moved',
          payload: _stockPayload('m1', 'A', 'in', 10),
          seq: 6,
          at: _base.add(const Duration(seconds: 5)),
        ),
        _event(
          type: 'stock.unpacked',
          payload: unpackedPayload('unpack-early', 'A', 'B'),
          seq: 7,
          at: _base.add(const Duration(seconds: 6)),
        ),
        _event(
          type: 'stock.unit.deleted',
          payload: deletedPayload('A'),
          seq: 8,
          at: _base.add(const Duration(seconds: 100)),
        ),
      ];

      final projection = LedgerProjection.rebuild(events);
      expect(projection.stockUnits.unpack('unpack-early'), isNotNull);
      expect(projection.stockUnits.allUnpacks, hasLength(1));
      expect(projection.inventory.stockFor('A'), 9);
      expect(projection.inventory.stockFor('B'), 3);
      expect(projection.inventory.conflictCount, 0);
      expect(projection.stockUnits.isDeleted('A'), isTrue);
      expect(projection.stockUnits.stockUnit('A'), isNull);

      final applied = LedgerProjection()..applyAll(events);
      expect(applied.stockUnits.unpack('unpack-early'), isNotNull);
      expect(applied.inventory.stockFor('A'), 9);
      expect(applied.inventory.stockFor('B'), 3);
    });
  });
}
