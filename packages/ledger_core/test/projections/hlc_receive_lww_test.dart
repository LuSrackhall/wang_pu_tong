import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  test('接收远端高 HLC 后本地新改价按 HLC 胜出（时钟回拨场景）', () {
    final base = DateTime.utc(2026, 5, 1, 9);
    final created = LedgerEvent.create(
      storeId: 'store-1',
      deviceId: 'device-a',
      seq: 1,
      type: 'stock.unit.created',
      payload: <String, Object?>{
        'stock_unit_id': 'su-1',
        'product_id': 'p1',
        'barcode': 'SKU-1',
        'name': '测试商品',
        'category': '测试',
        'unit': '件',
        'price_cents': 1000,
        'operator_id': 'op-a',
      },
      hlc: Hlc(
        physical: base.millisecondsSinceEpoch,
        logical: 0,
        deviceId: 'device-a',
      ),
      occurredAt: base,
    );
    final remotePrice = LedgerEvent.create(
      storeId: 'store-1',
      deviceId: 'device-b',
      seq: 1,
      type: 'stock.unit.updated',
      payload: <String, Object?>{
        'stock_unit_id': 'su-1',
        'changed_fields': <Object?>[
          <String, Object?>{'price_cents': 1200},
        ],
        'old_values': <String, Object?>{'price_cents': 1000},
        'effective_at': base.add(const Duration(seconds: 10)).toIso8601String(),
        'operator_id': 'op-b',
      },
      hlc: Hlc(
        physical: base.add(const Duration(seconds: 10)).millisecondsSinceEpoch,
        logical: 0,
        deviceId: 'device-b',
      ),
      occurredAt: base.add(const Duration(seconds: 10)),
    );
    // 本地设备在接收远端 HLC 后生成的新改价：物理时间相同但逻辑计数更高。
    final localPrice = LedgerEvent.create(
      storeId: 'store-1',
      deviceId: 'device-a',
      seq: 2,
      type: 'stock.unit.updated',
      payload: <String, Object?>{
        'stock_unit_id': 'su-1',
        'changed_fields': <Object?>[
          <String, Object?>{'price_cents': 1500},
        ],
        'old_values': <String, Object?>{'price_cents': 1200},
        'effective_at': base.add(const Duration(seconds: 11)).toIso8601String(),
        'operator_id': 'op-a',
      },
      hlc: Hlc(
        physical: base.add(const Duration(seconds: 10)).millisecondsSinceEpoch,
        logical: 1,
        deviceId: 'device-a',
      ),
      occurredAt: base.add(const Duration(seconds: 11)),
    );

    final projection = LedgerProjection.rebuild(<LedgerEvent>[
      localPrice,
      remotePrice,
      created,
    ]);

    expect(projection.stockUnits.stockUnit('su-1')!.priceCents, 1500);
    expect(
      projection.stockUnits.allPriceChanges.map(
        (record) => record.newPrice.cents,
      ),
      <int>[1200, 1500],
    );
  });
}
