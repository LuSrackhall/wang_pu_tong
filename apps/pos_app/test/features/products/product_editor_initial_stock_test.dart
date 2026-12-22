// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_editor_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';

DateTime _fixedClock() => DateTime.utc(2026, 1, 2, 3, 4);

void main() {
  late SqliteEventStore store;
  late ProductRepository repository;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    repository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
  });

  tearDown(() {
    store.database.dispose();
  });

  Future<void> pumpEditor(WidgetTester tester, {ProductRecord? product}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: MaterialApp(home: ProductEditorPage(product: product)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('新建商品表单有「初始库存（可选）」字段并写入库存投影', (WidgetTester tester) async {
    await pumpEditor(tester);

    expect(find.text('初始库存（可选）'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey<String>('product-advanced-options')),
    );
    await tester.pumpAndSettle();
    expect(find.text('初始库存（可选）'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      'SKU-001',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '3.5',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-initial-stock-field')),
      '12',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    final ProductRecord product = repository.listProducts().single;
    final String stockUnitId = repository
        .listStockUnits()
        .where((StockUnitRecord unit) => unit.productId == product.productId)
        .single
        .stockUnitId;
    expect(
      SqliteProjectionStore(store).restore().inventory.stockFor(stockUnitId),
      12,
    );
  });

  testWidgets('初始库存留空时按 0 处理，不写 stock.moved 事件', (WidgetTester tester) async {
    await pumpEditor(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      'SKU-001',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '3.5',
    );
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    expect(
      store.eventsForDevice('device-test').map((event) => event.type),
      <String>['product.created', 'stock.unit.created'],
    );
  });

  testWidgets('初始库存为负数时提示并阻止保存', (WidgetTester tester) async {
    await pumpEditor(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      'SKU-001',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '3.5',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('product-advanced-options')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-initial-stock-field')),
      '-1',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('初始库存不能为负数'), findsOneWidget);
    expect(repository.listProducts(), isEmpty);
  });

  testWidgets('编辑商品时不显示「初始库存（可选）」字段', (WidgetTester tester) async {
    final ProductRecord product = repository.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    await pumpEditor(tester, product: product);

    expect(find.text('初始库存（可选）'), findsNothing);
  });
}
