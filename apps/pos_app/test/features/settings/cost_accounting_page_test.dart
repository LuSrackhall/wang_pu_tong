// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/settings/cost_accounting_page.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';

void main() {
  late SqliteEventStore store;
  late ProductRepository products;
  late StockRepository stock;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    products = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
    stock = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
  });

  tearDown(() {
    store.database.dispose();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: const MaterialApp(home: CostAccountingPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('成本核算（可选）默认关闭', (WidgetTester tester) async {
    await pumpPage(tester);

    expect(find.text('成本核算（可选）'), findsOneWidget);
    expect(find.text('默认关闭'), findsOneWidget);
    expect(
      find.text('成本核算为可选模块，默认关闭。开启后只读汇总进货单实付总额与按库存单位的简单平均，不写回商品档案、不做毛利表。'),
      findsOneWidget,
    );
    expect(stock.costAccountingEnabled, isFalse);
  });

  testWidgets('开启后显示 total_paid_cents 汇总与按库存单位简单平均', (
    WidgetTester tester,
  ) async {
    final product = products.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final unit = stock.createStockUnit(
      productId: product.productId,
      barcode: 'BC-001',
      unit: '瓶',
      priceCents: 350,
    );
    stock.recordPurchase(
      lines: <PurchaseLine>[
        PurchaseLine(stockUnitId: unit.stockUnitId, qty: 10),
      ],
      totalPaidCents: 12345,
      operatorId: '店员',
      authorizedBy: '店长',
    );

    await pumpPage(tester);
    await tester.tap(
      find.byKey(const ValueKey<String>('cost-accounting-enabled-switch')),
    );
    await tester.pumpAndSettle();

    expect(stock.costAccountingEnabled, isTrue);
    expect(find.text('实付总额累计：¥123.45'), findsOneWidget);
    expect(find.text('按库存单位简单平均（只读）'), findsOneWidget);
    expect(find.textContaining('平均 ¥12.35'), findsOneWidget);
  });
}
