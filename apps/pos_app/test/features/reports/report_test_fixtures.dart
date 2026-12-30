import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/reports/domain/report_builder.dart';
import 'package:pos_app/features/reports/domain/report_models.dart';

/// 构建确定性的测试账本事件：
/// - device-a：shift-1 开班、两笔收银（sale-2 被 device-b 冲正）、关班；
/// - device-b：退货 sale-1、冲正 sale-2、shift-2 开班与一笔跨日收银。
List<LedgerEvent> buildFixtureEvents() {
  final Map<String, int> sequences = <String, int>{};
  int nextSeq(String deviceId) {
    sequences[deviceId] = (sequences[deviceId] ?? 0) + 1;
    return sequences[deviceId]!;
  }

  LedgerEvent event({
    required String deviceId,
    required DateTime at,
    required String type,
    required Map<String, Object?> payload,
  }) {
    return LedgerEvent.create(
      storeId: 'store-1',
      deviceId: deviceId,
      seq: nextSeq(deviceId),
      type: type,
      payload: payload,
      now: at,
    );
  }

  Map<String, Object?> line(num unitPrice) => <String, Object?>{
    'stock_unit_id': 'stock-unit-1',
    'sku': 'SKU-1',
    'name': '测试商品',
    'qty': 1,
    'unit_price': unitPrice,
    'discount': 0,
  };

  Map<String, Object?> payment(String method, num amount) => <String, Object?>{
    'method': method,
    'amount': amount,
  };

  return <LedgerEvent>[
    event(
      deviceId: 'device-a',
      at: DateTime.utc(2026, 12, 12, 8),
      type: 'shift.opened',
      payload: <String, Object?>{
        'shift_id': 'shift-1',
        'operator_id': 'alice',
        'opening_cash': 100,
      },
    ),
    event(
      deviceId: 'device-a',
      at: DateTime.utc(2026, 12, 12, 9),
      type: 'sale.committed',
      payload: <String, Object?>{
        'sale_id': 'sale-1',
        'lines': <Object?>[line(50)],
        'payments': <Object?>[payment('cash', 30), payment('wechat', 20)],
        'total': 50,
        'operator_id': 'alice',
        'shift_id': 'shift-1',
      },
    ),
    event(
      deviceId: 'device-b',
      at: DateTime.utc(2026, 12, 12, 10),
      type: 'return.committed',
      payload: <String, Object?>{
        'return_id': 'return-1',
        'original_sale_id': 'sale-1',
        'lines': <Object?>[line(10)],
        'refund_method': 'cash',
        'operator_id': 'bob',
      },
    ),
    event(
      deviceId: 'device-a',
      at: DateTime.utc(2026, 12, 12, 11),
      type: 'sale.committed',
      payload: <String, Object?>{
        'sale_id': 'sale-2',
        'lines': <Object?>[line(25)],
        'payments': <Object?>[payment('cash', 25)],
        'total': 25,
        'operator_id': 'alice',
        'shift_id': 'shift-1',
      },
    ),
    event(
      deviceId: 'device-b',
      at: DateTime.utc(2026, 12, 12, 12),
      type: 'sale.voided',
      payload: <String, Object?>{
        'sale_id': 'sale-2',
        'reason': '测试冲正',
        'operator_id': 'manager',
      },
    ),
    event(
      deviceId: 'device-a',
      at: DateTime.utc(2026, 12, 12, 18),
      type: 'shift.closed',
      payload: <String, Object?>{
        'shift_id': 'shift-1',
        'closing_cash': 115,
        'expected_cash': 120,
        'variance': -5,
      },
    ),
    event(
      deviceId: 'device-b',
      at: DateTime.utc(2026, 12, 13, 8),
      type: 'shift.opened',
      payload: <String, Object?>{
        'shift_id': 'shift-2',
        'operator_id': 'bob',
        'opening_cash': 50,
      },
    ),
    event(
      deviceId: 'device-b',
      at: DateTime.utc(2026, 12, 13, 10),
      type: 'sale.committed',
      payload: <String, Object?>{
        'sale_id': 'sale-3',
        'lines': <Object?>[line(40)],
        'payments': <Object?>[payment('card', 40)],
        'total': 40,
        'operator_id': 'bob',
        'shift_id': 'shift-2',
      },
    ),
  ];
}

ReportBundle buildFixtureBundle({
  int utcOffsetMinutes = 0,
  Map<String, List<SyncSeqGap>> syncGaps = const <String, List<SyncSeqGap>>{},
}) {
  final List<LedgerEvent> events = buildFixtureEvents();
  final LedgerProjection projection = LedgerProjection.rebuild(events);
  return LedgerReportBuilder(utcOffsetMinutes: utcOffsetMinutes).build(
    projection: projection,
    events: events,
    syncGaps: syncGaps,
    generatedAt: DateTime.utc(2026, 12, 13, 12),
  );
}
