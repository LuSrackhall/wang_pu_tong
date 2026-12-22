import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/reports/data/report_repository.dart';
import 'package:pos_app/features/reports/domain/report_models.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';

void main() {
  test('开班→收银→关班→班结报表端到端一致', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    var now = DateTime.utc(2026, 5, 1, 9);
    DateTime clock() {
      final value = now;
      now = now.add(const Duration(minutes: 1));
      return value;
    }

    final products = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: clock,
    );
    final checkout = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: products,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: clock,
    );
    final shifts = ShiftRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: clock,
    );

    final product = products.createProduct(
      sku: 'SKU-1',
      name: '可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(10),
      initialStock: 10,
    );
    final shift = shifts.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );

    final draft = checkout.createDraft();
    final stockUnit = products
        .listStockUnits()
        .where((StockUnitRecord unit) => unit.productId == product.productId)
        .single;
    final populated = draft.copyWith(
      lines: <CheckoutLine>[
        CheckoutLine.fromStockUnit(stockUnit, product, qty: 2),
      ],
    );
    checkout.saveDraft(populated);
    final commit = checkout.commitSale(
      draft: populated,
      operatorId: '店员',
      payments: <CheckoutPayment>[
        CheckoutPayment(
          method: PaymentMethods.cash,
          amount: Money.fromYuan(20),
        ),
      ],
      shiftId: shift.shiftId,
    );
    expect(commit.duplicate, isFalse);

    final closed = shifts.closeShift(
      shiftId: shift.shiftId,
      closingCash: Money.fromYuan(120),
    );
    expect(closed.reportedExpectedCash, Money.fromYuan(120));
    expect(closed.reportedVariance, Money.fromYuan(0));

    final bundle = ReportRepository(eventStore: store).loadReports();
    final ShiftCashReport report = bundle.shiftReports.singleWhere(
      (ShiftCashReport entry) => entry.shiftId == shift.shiftId,
    );
    expect(report.operatorId, '店员');
    expect(report.openingCash, Money.fromYuan(100));
    expect(report.expectedCash, Money.fromYuan(120));
    expect(report.closingCash, Money.fromYuan(120));
    expect(report.variance, Money.fromYuan(0));
    expect(report.totals.grossSales, Money.fromYuan(20));
    expect(report.totals.saleCount, 1);
    expect(bundle.totals.grossSales, Money.fromYuan(20));
  });

  test('历史 local-shift 流水生成 unassigned_shift 差异项', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.appendNew(
      storeId: 'store-test',
      deviceId: 'device-test',
      type: 'sale.committed',
      payload: <String, Object?>{
        'sale_id': 'legacy-sale',
        'lines': <Object?>[
          <String, Object?>{
            'product_id': 'p1',
            'sku': 'SKU-1',
            'name': '商品',
            'qty': 1,
            'unit_price': 10,
            'discount': 0,
          },
        ],
        'payments': <Object?>[
          <String, Object?>{'method': 'cash', 'amount': 10},
        ],
        'total': 10,
        'operator_id': '店员',
        'shift_id': 'local-shift',
      },
    );

    final bundle = ReportRepository(eventStore: store).loadReports();
    final DiscrepancyEntry entry = bundle.discrepancies.singleWhere(
      (DiscrepancyEntry item) => item.code == 'unassigned_shift',
    );
    expect(entry.referenceId, 'local-shift');
    expect(entry.severity, DiscrepancySeverity.warning);
  });
}
