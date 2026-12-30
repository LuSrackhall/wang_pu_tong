import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import '../property/property_support.dart';

/// 黄金账目手工计算（2026-03-01 一天）：
///
/// 商品：p1 可乐单价 3.00（17:00 改价 3.50）、p2 薯片 6.00、p3 牛奶 8.00。
/// 初始库存：p1=100、p2=50、p3=30。
/// 库存流水：p1 入库 20、出库 2；p2 入库 10、出库 1；p3 盘点 24（初始 30，
/// 差额 −6）。期末库存：p1=118、p2=59、p3=24。
/// 收银：sale-1 现金 11.00、sale-2 微信 16.00、sale-3 银行卡 3.00（后被冲正）、
/// sale-4 现金 15.00、sale-5 支付宝 8.00，收银合计 53.00。
/// 退货：return-1 现金 3.00（原 sale-1）、return-2 现金 6.00（原 sale-4），合计 9.00。
/// 冲正：sale-3 合计 3.00。净销售 = 53.00 − 9.00 − 3.00 = 41.00。
/// 班次：shift-1 开班 500.00，现金净额 = 11.00 − 3.00 = 8.00，应有现金 508.00；
/// shift-2 开班 300.00，现金净额 = 15.00 − 6.00 = 9.00，应有现金 309.00。
const Map<String, num> _initialStock = <String, num>{
  'p1': 100,
  'p2': 50,
  'p3': 30,
};

final DateTime _day = DateTime.utc(2026, 3, 1);
DateTime _at(int hour, [int minute = 0]) =>
    _day.add(Duration(hours: hour, minutes: minute));

String _eventId(int ordinal) {
  final hex = ordinal.toRadixString(16).padLeft(12, '0');
  return '01930000-0000-7000-8000-$hex';
}

Map<String, Object?> _productCreated({
  required String stockUnitId,
  required String sku,
  required String name,
  required String category,
  required num initialPrice,
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'barcode': sku,
  'name': name,
  'category': category,
  'unit': '件',
  'price_cents': (initialPrice * 100).round(),
  'operator_id': 'op-1',
};

Map<String, Object?> _stockMoved({
  required String movementId,
  required String stockUnitId,
  required String direction,
  required num qty,
  required String reason,
}) => <String, Object?>{
  'movement_id': movementId,
  'stock_unit_id': stockUnitId,
  'direction': direction,
  'qty': qty,
  'reason': reason,
  'reference': 'golden-$movementId',
};

Map<String, Object?> _line({
  required String stockUnitId,
  required String sku,
  required String name,
  required num qty,
  required num unitPrice,
  required num discount,
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'sku': sku,
  'name': name,
  'qty': qty,
  'unit_price': unitPrice,
  'discount': discount,
};

Map<String, Object?> _sale({
  required String saleId,
  required List<Map<String, Object?>> lines,
  required num total,
  required String method,
  required String shiftId,
  String operatorId = 'op-1',
}) => <String, Object?>{
  'sale_id': saleId,
  'lines': lines,
  'payments': <Map<String, Object?>>[
    <String, Object?>{'method': method, 'amount': total},
  ],
  'total': total,
  'operator_id': operatorId,
  'shift_id': shiftId,
};

Map<String, Object?> _return({
  required String returnId,
  required String originalSaleId,
  required List<Map<String, Object?>> lines,
  required String method,
}) => <String, Object?>{
  'return_id': returnId,
  'original_sale_id': originalSaleId,
  'lines': lines,
  'refund_method': method,
  'operator_id': 'op-1',
};

final class _GoldenDayBuilder {
  final Map<String, int> _seqByDevice = <String, int>{};
  final List<LedgerEvent> events = <LedgerEvent>[];

  LedgerEvent add({
    required String deviceId,
    required String type,
    required Map<String, Object?> payload,
    required DateTime at,
  }) {
    final seq = (_seqByDevice[deviceId] ?? 0) + 1;
    _seqByDevice[deviceId] = seq;
    final event = LedgerEvent.create(
      eventId: _eventId(events.length + 1),
      storeId: 'store-golden',
      deviceId: deviceId,
      seq: seq,
      type: type,
      payload: payload,
      hlc: Hlc(
        physical: at.millisecondsSinceEpoch,
        logical: 0,
        deviceId: deviceId,
      ),
      occurredAt: at,
      receivedAt: at,
    );
    events.add(event);
    return event;
  }
}

List<LedgerEvent> _buildGoldenDay() {
  final builder = _GoldenDayBuilder();
  const cashier1 = 'cashier-1';
  const cashier2 = 'cashier-2';

  builder.add(
    deviceId: cashier1,
    type: 'stock.unit.created',
    payload: _productCreated(
      stockUnitId: 'p1',
      sku: 'SKU-COLA',
      name: '可口可乐 330ml',
      category: '饮料',
      initialPrice: 3,
    ),
    at: _at(7),
  );
  builder.add(
    deviceId: cashier1,
    type: 'stock.unit.created',
    payload: _productCreated(
      stockUnitId: 'p2',
      sku: 'SKU-CHIPS',
      name: '薯片 原味',
      category: '零食',
      initialPrice: 6,
    ),
    at: _at(7, 1),
  );
  builder.add(
    deviceId: cashier1,
    type: 'stock.unit.created',
    payload: _productCreated(
      stockUnitId: 'p3',
      sku: 'SKU-MILK',
      name: '纯牛奶 1L',
      category: '乳品',
      initialPrice: 8,
    ),
    at: _at(7, 2),
  );
  builder.add(
    deviceId: cashier1,
    type: 'shift.opened',
    payload: <String, Object?>{
      'shift_id': 'shift-1',
      'operator_id': 'op-1',
      'opening_cash': 500,
    },
    at: _at(7, 30),
  );
  builder.add(
    deviceId: cashier1,
    type: 'stock.moved',
    payload: _stockMoved(
      movementId: 'm1',
      stockUnitId: 'p1',
      direction: 'in',
      qty: 20,
      reason: 'purchase',
    ),
    at: _at(8),
  );
  builder.add(
    deviceId: cashier1,
    type: 'stock.moved',
    payload: _stockMoved(
      movementId: 'm2',
      stockUnitId: 'p1',
      direction: 'out',
      qty: 2,
      reason: 'damage',
    ),
    at: _at(9),
  );
  builder.add(
    deviceId: cashier1,
    type: 'sale.committed',
    payload: _sale(
      saleId: 'sale-1',
      lines: <Map<String, Object?>>[
        _line(
          stockUnitId: 'p1',
          sku: 'SKU-COLA',
          name: '可口可乐 330ml',
          qty: 2,
          unitPrice: 3,
          discount: 0,
        ),
        _line(
          stockUnitId: 'p2',
          sku: 'SKU-CHIPS',
          name: '薯片 原味',
          qty: 1,
          unitPrice: 6,
          discount: 1,
        ),
      ],
      total: 11,
      method: 'cash',
      shiftId: 'shift-1',
    ),
    at: _at(9, 15),
  );
  builder.add(
    deviceId: cashier1,
    type: 'return.committed',
    payload: _return(
      returnId: 'return-1',
      originalSaleId: 'sale-1',
      lines: <Map<String, Object?>>[
        _line(
          stockUnitId: 'p1',
          sku: 'SKU-COLA',
          name: '可口可乐 330ml',
          qty: 1,
          unitPrice: 3,
          discount: 0,
        ),
      ],
      method: 'cash',
    ),
    at: _at(9, 40),
  );
  builder.add(
    deviceId: cashier1,
    type: 'sale.committed',
    payload: _sale(
      saleId: 'sale-2',
      lines: <Map<String, Object?>>[
        _line(
          stockUnitId: 'p3',
          sku: 'SKU-MILK',
          name: '纯牛奶 1L',
          qty: 2,
          unitPrice: 8,
          discount: 0,
        ),
      ],
      total: 16,
      method: 'wechat',
      shiftId: 'shift-1',
    ),
    at: _at(10, 30),
  );
  builder.add(
    deviceId: cashier1,
    type: 'sale.committed',
    payload: _sale(
      saleId: 'sale-5',
      lines: <Map<String, Object?>>[
        _line(
          stockUnitId: 'p3',
          sku: 'SKU-MILK',
          name: '纯牛奶 1L',
          qty: 1,
          unitPrice: 8,
          discount: 0,
        ),
      ],
      total: 8,
      method: 'alipay',
      shiftId: 'shift-1',
    ),
    at: _at(15),
  );
  builder.add(
    deviceId: cashier1,
    type: 'stock.unit.updated',
    payload: <String, Object?>{
      'stock_unit_id': 'p1',
      'changed_fields': <Object?>[
        <String, Object?>{'price_cents': 350},
      ],
      'old_values': <String, Object?>{'price_cents': 300},
      'effective_at': _at(17).toIso8601String(),
      'operator_id': 'op-1',
    },
    at: _at(17),
  );
  builder.add(
    deviceId: cashier1,
    type: 'shift.closed',
    payload: <String, Object?>{
      'shift_id': 'shift-1',
      'closing_cash': 508,
      'expected_cash': 508,
      'variance': 0,
    },
    at: _at(18),
  );

  builder.add(
    deviceId: cashier2,
    type: 'stock.moved',
    payload: _stockMoved(
      movementId: 'm3',
      stockUnitId: 'p2',
      direction: 'in',
      qty: 10,
      reason: 'purchase',
    ),
    at: _at(7, 10),
  );
  builder.add(
    deviceId: cashier2,
    type: 'shift.opened',
    payload: <String, Object?>{
      'shift_id': 'shift-2',
      'operator_id': 'op-2',
      'opening_cash': 300,
    },
    at: _at(7, 40),
  );
  builder.add(
    deviceId: cashier2,
    type: 'sale.committed',
    payload: _sale(
      saleId: 'sale-3',
      lines: <Map<String, Object?>>[
        _line(
          stockUnitId: 'p1',
          sku: 'SKU-COLA',
          name: '可口可乐 330ml',
          qty: 1,
          unitPrice: 3,
          discount: 0,
        ),
      ],
      total: 3,
      method: 'card',
      shiftId: 'shift-2',
      operatorId: 'op-2',
    ),
    at: _at(11),
  );
  builder.add(
    deviceId: cashier2,
    type: 'sale.voided',
    payload: <String, Object?>{
      'sale_id': 'sale-3',
      'reason': '误操作',
      'operator_id': 'op-2',
    },
    at: _at(12),
  );
  builder.add(
    deviceId: cashier2,
    type: 'sale.committed',
    payload: _sale(
      saleId: 'sale-4',
      lines: <Map<String, Object?>>[
        _line(
          stockUnitId: 'p2',
          sku: 'SKU-CHIPS',
          name: '薯片 原味',
          qty: 3,
          unitPrice: 6,
          discount: 3,
        ),
      ],
      total: 15,
      method: 'cash',
      shiftId: 'shift-2',
      operatorId: 'op-2',
    ),
    at: _at(13, 20),
  );
  builder.add(
    deviceId: cashier2,
    type: 'stock.moved',
    payload: _stockMoved(
      movementId: 'm4',
      stockUnitId: 'p3',
      direction: 'adjust',
      qty: 24,
      reason: 'stocktake',
    ),
    at: _at(14),
  );
  builder.add(
    deviceId: cashier2,
    type: 'return.committed',
    payload: _return(
      returnId: 'return-2',
      originalSaleId: 'sale-4',
      lines: <Map<String, Object?>>[
        _line(
          stockUnitId: 'p2',
          sku: 'SKU-CHIPS',
          name: '薯片 原味',
          qty: 1,
          unitPrice: 6,
          discount: 0,
        ),
      ],
      method: 'cash',
    ),
    at: _at(14, 10),
  );
  builder.add(
    deviceId: cashier2,
    type: 'stock.moved',
    payload: _stockMoved(
      movementId: 'm5',
      stockUnitId: 'p2',
      direction: 'out',
      qty: 1,
      reason: 'damage',
    ),
    at: _at(16),
  );
  builder.add(
    deviceId: cashier2,
    type: 'shift.closed',
    payload: <String, Object?>{
      'shift_id': 'shift-2',
      'closing_cash': 309,
      'expected_cash': 309,
      'variance': 0,
    },
    at: _at(18, 10),
  );

  return builder.events;
}

void main() {
  late List<LedgerEvent> events;
  late LedgerProjection projection;

  setUp(() {
    events = _buildGoldenDay();
    projection = LedgerProjection.rebuild(events, initialStock: _initialStock);
  });

  group('黄金账目：一天营业数据', () {
    test('商品与价格历史符合手工账', () {
      final cola = projection.stockUnits.stockUnit('p1')!;
      expect(cola.priceCents, 350);
      expect(cola.name, '可口可乐 330ml');

      final history = projection.stockUnits.priceHistory('p1');
      expect(history, hasLength(1));
      expect(history.single.oldPrice, Money.fromYuan(3));
      expect(history.single.newPrice, Money.fromYuan(3.5));

      expect(projection.stockUnits.stockUnit('p2')!.priceCents, 600);
      expect(projection.stockUnits.stockUnit('p3')!.priceCents, 800);
    });

    test('库存 = 初始 + Σ(入库 − 出库 + 盘点差额)', () {
      expect(projection.inventory.stockFor('p1'), 118);
      expect(projection.inventory.stockFor('p2'), 59);
      expect(projection.inventory.stockFor('p3'), 24);

      expect(
        projection.inventory.movementsFor('p1').map((item) => item.delta),
        <num>[20, -2],
      );
      expect(
        projection.inventory.movementsFor('p2').map((item) => item.delta),
        <num>[10, -1],
      );
      expect(
        projection.inventory.movementsFor('p3').map((item) => item.delta),
        <num>[-6],
      );
    });

    test('销售汇总：收银、退货、冲正与支付方式', () {
      final summary = projection.sales.summary;
      expect(summary.grossSales, Money.fromYuan(53));
      expect(summary.returnsTotal, Money.fromYuan(9));
      expect(summary.voidsTotal, Money.fromYuan(3));
      expect(summary.netSales, Money.fromYuan(41));
      expect(summary.saleCount, 5);
      expect(summary.returnCount, 2);
      expect(summary.voidCount, 1);
      expect(summary.paymentTotals['cash'], Money.fromYuan(17));
      expect(summary.paymentTotals['wechat'], Money.fromYuan(16));
      expect(summary.paymentTotals['card'], Money.fromYuan(0));
      expect(summary.paymentTotals['alipay'], Money.fromYuan(8));
    });

    test('班次报表：应有现金与差异', () {
      final first = projection.shiftReport('shift-1')!;
      expect(first.shift.openedEventId, isNotEmpty);
      expect(first.shift.closed, isTrue);
      expect(first.sales.grossSales, Money.fromYuan(35));
      expect(first.sales.returnsTotal, Money.fromYuan(3));
      expect(first.sales.voidsTotal, Money.fromYuan(0));
      expect(first.sales.netSales, Money.fromYuan(32));
      expect(first.sales.paymentTotals['cash'], Money.fromYuan(8));
      expect(first.expectedCash, Money.fromYuan(508));
      expect(first.shift.closingCash, Money.fromYuan(508));
      expect(first.shift.reportedVariance, Money.fromYuan(0));

      final second = projection.shiftReport('shift-2')!;
      expect(second.sales.grossSales, Money.fromYuan(18));
      expect(second.sales.returnsTotal, Money.fromYuan(6));
      expect(second.sales.voidsTotal, Money.fromYuan(3));
      expect(second.sales.netSales, Money.fromYuan(9));
      expect(second.sales.paymentTotals['cash'], Money.fromYuan(9));
      expect(second.expectedCash, Money.fromYuan(309));
      expect(second.shift.closingCash, Money.fromYuan(309));
      expect(second.shift.reportedVariance, Money.fromYuan(0));
    });

    test('日结：按自然日汇总与净销售', () {
      final summaries = projection.dailySummaries();
      final day = summaries['2026-03-01']!;
      expect(day.grossSales, Money.fromYuan(53));
      expect(day.returnsTotal, Money.fromYuan(9));
      expect(day.voidsTotal, Money.fromYuan(3));
      expect(day.netSales, Money.fromYuan(41));
      expect(day.saleCount, 5);
      expect(day.returnCount, 2);
      expect(day.voidCount, 1);
      expect(day.paymentTotals, <String, Money>{
        'cash': Money.fromYuan(17),
        'wechat': Money.fromYuan(16),
        'card': Money.fromYuan(0),
        'alipay': Money.fromYuan(8),
      });
    });

    test('黄金账目在任意事件顺序下重放一致', () {
      final baselineHash = projection.snapshot().contentHash;
      final baselineSummary = projection.sales.summary;

      for (var variant = 0; variant < 6; variant++) {
        final replayed = LedgerProjection.rebuild(
          shuffledEvents(events, mixSeed(20260301, variant)),
          initialStock: _initialStock,
        );
        expect(replayed.snapshot().contentHash, baselineHash);
        expect(replayed.sales.summary.grossSales, baselineSummary.grossSales);
        expect(
          replayed.sales.summary.returnsTotal,
          baselineSummary.returnsTotal,
        );
        expect(replayed.sales.summary.voidsTotal, baselineSummary.voidsTotal);
        expect(
          replayed.inventory.stockLevels,
          projection.inventory.stockLevels,
        );
      }
    });
  });
}
