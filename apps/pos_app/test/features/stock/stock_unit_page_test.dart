// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/stock/stock_unit_page.dart';

void main() {
  late SqliteEventStore store;
  late ProductRepository products;
  late StockRepository stock;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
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

  testWidgets('规格页展示一货多码规格与可拆配对', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stock.createStockUnit(
      productId: product.productId,
      barcode: 'BC-BOX',
      unit: '箱',
      priceCents: 3500,
    );
    final bottle = stock.createStockUnit(
      productId: product.productId,
      barcode: 'BC-BOTTLE',
      unit: '瓶',
      priceCents: 350,
    );
    final pair = stock.createStockUnitPair(
      sourceStockUnitId: box.stockUnitId,
      targetStockUnitId: bottle.stockUnitId,
      operatorId: '店员',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(home: StockUnitPage(productId: product.productId)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('规格'), findsOneWidget);
    expect(find.text('添加规格'), findsOneWidget);
    expect(find.textContaining('库存单位'), findsNothing);

    expect(
      find.byKey(ValueKey<String>('stock-unit-card-${box.stockUnitId}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey<String>('stock-unit-card-${bottle.stockUnitId}')),
      findsOneWidget,
    );
    expect(find.text('可拆配对'), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('stock-unit-pair-card-${pair.pairId}')),
      findsOneWidget,
    );
    expect(find.text('可拆'), findsOneWidget);
  });

  testWidgets('可拆配对可从页面移除', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stock.createStockUnit(
      productId: product.productId,
      barcode: 'BC-BOX',
      unit: '箱',
      priceCents: 3500,
    );
    final bottle = stock.createStockUnit(
      productId: product.productId,
      barcode: 'BC-BOTTLE',
      unit: '瓶',
      priceCents: 350,
    );
    final pair = stock.createStockUnitPair(
      sourceStockUnitId: box.stockUnitId,
      targetStockUnitId: bottle.stockUnitId,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(home: StockUnitPage(productId: product.productId)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(ValueKey<String>('stock-unit-pair-remove-${pair.pairId}')),
    );
    await tester.pumpAndSettle();

    expect(find.text('已移除'), findsOneWidget);
    expect(
      stock.hasActiveStockUnitPair(box.stockUnitId, bottle.stockUnitId),
      isFalse,
    );
  });
}
