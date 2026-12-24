import 'package:ledger_core/ledger_core.dart';

/// 生成测试用的 UUIDv7 事件 ID。
String eventIdFor(int ordinal) =>
    '01930000-0000-7000-8000-${ordinal.toString().padLeft(12, '0')}';

Map<String, Object?> movementPayload(int index) => <String, Object?>{
  'movement_id': 'movement-$index',
  'stock_unit_id': 'product-1',
  'direction': 'in',
  'qty': 1,
  'reason': 'test',
  'reference': 'ref-$index',
};

LedgerEvent buildEvent({
  required int ordinal,
  String storeId = 'store-1',
  String deviceId = 'device-a',
  required int seq,
  String type = 'stock.moved',
  required Map<String, Object?> payload,
  required DateTime occurredAt,
}) {
  return LedgerEvent.create(
    eventId: eventIdFor(ordinal),
    storeId: storeId,
    deviceId: deviceId,
    seq: seq,
    type: type,
    payload: payload,
    hlc: Hlc(
      physical: occurredAt.millisecondsSinceEpoch,
      logical: ordinal,
      deviceId: deviceId,
    ),
    occurredAt: occurredAt,
    receivedAt: occurredAt,
  );
}

/// 一份覆盖商品、班次、收银与库存的确定性事件集。
List<LedgerEvent> buildDemoEvents() {
  final t0 = DateTime.utc(2026, 2, 1, 8);
  return <LedgerEvent>[
    buildEvent(
      ordinal: 1,
      seq: 1,
      type: 'stock.unit.created',
      payload: <String, Object?>{
        'stock_unit_id': 'stock-unit-1',
        'product_id': 'product-1',
        'barcode': 'SKU-1',
        'name': '测试商品',
        'category': 'test',
        'unit': '件',
        'price_cents': 500,
        'operator_id': 'op-1',
      },
      occurredAt: t0,
    ),
    buildEvent(
      ordinal: 2,
      seq: 2,
      type: 'shift.opened',
      payload: <String, Object?>{
        'shift_id': 'shift-1',
        'operator_id': 'op-1',
        'opening_cash': 10000,
      },
      occurredAt: t0.add(const Duration(minutes: 1)),
    ),
    buildEvent(
      ordinal: 3,
      seq: 3,
      type: 'sale.committed',
      payload: <String, Object?>{
        'sale_id': 'sale-1',
        'lines': <Map<String, Object?>>[
          <String, Object?>{
            'product_id': 'product-1',
            'sku': 'SKU-1',
            'name': '测试商品',
            'qty': 2,
            'unit_price': 500,
            'discount': 0,
          },
        ],
        'payments': <Map<String, Object?>>[
          <String, Object?>{'method': 'cash', 'amount': 1000},
        ],
        'total': 1000,
        'operator_id': 'op-1',
        'shift_id': 'shift-1',
      },
      occurredAt: t0.add(const Duration(minutes: 2)),
    ),
    buildEvent(
      ordinal: 4,
      deviceId: 'device-b',
      seq: 1,
      payload: <String, Object?>{
        'movement_id': 'movement-in-1',
        'stock_unit_id': 'product-1',
        'direction': 'in',
        'qty': 10,
        'reason': 'purchase',
        'reference': 'ref-in-1',
      },
      occurredAt: t0.add(const Duration(minutes: 3)),
    ),
    buildEvent(
      ordinal: 5,
      deviceId: 'device-b',
      seq: 2,
      payload: <String, Object?>{
        'movement_id': 'movement-out-1',
        'stock_unit_id': 'product-1',
        'direction': 'out',
        'qty': 2,
        'reason': 'sale',
        'reference': 'ref-out-1',
      },
      occurredAt: t0.add(const Duration(minutes: 4)),
    ),
  ];
}

/// 投影快照内容哈希，作为整份投影状态的稳定指纹。
String projectionFingerprint(Iterable<LedgerEvent> events) {
  return LedgerProjection.rebuild(events).snapshot().contentHash;
}
