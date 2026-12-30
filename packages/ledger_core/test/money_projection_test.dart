import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  test('投影优先采用事件 payload 的 *_cents 整数分字段', () {
    final LedgerEvent event = LedgerEvent.create(
      storeId: 'store-1',
      deviceId: 'device-a',
      seq: 1,
      type: 'sale.committed',
      payload: <String, Object?>{
        'sale_id': 'sale-1',
        'lines': <Object?>[
          <String, Object?>{
            'line_id': 'line-1',
            'stock_unit_id': 'stock-unit-1',
            'sku': 'SKU-1',
            'name': '商品',
            'qty': 1,
            'unit_price': 0.99,
            'unit_price_cents': 1,
            'discount': 0.99,
            'discount_cents': 0,
          },
        ],
        'payments': <Object?>[
          <String, Object?>{
            'method': 'cash',
            'amount': 0.99,
            'amount_cents': 1,
          },
        ],
        'total': 0.99,
        'total_cents': 1,
        'operator_id': 'op-1',
        'shift_id': 'shift-1',
      },
      now: DateTime.utc(2026, 12, 18),
    );

    final LedgerProjection projection = LedgerProjection.rebuild(<LedgerEvent>[
      event,
    ]);
    final SaleRecord sale = projection.sales.sale('sale-1')!;

    expect(sale.lines.single.unitPrice, Money.cents(1));
    expect(sale.lines.single.discount, Money.cents(0));
    expect(sale.payments.single.amount, Money.cents(1));
    expect(sale.total, Money.cents(1));
  });
}
