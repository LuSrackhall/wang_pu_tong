// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/stock/stock_page.dart';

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

  ProductRecord createProduct({
    String sku = 'SKU-001',
    String name = '可口可乐',
    String unit = '瓶',
  }) {
    return products.createProduct(
      sku: sku,
      name: name,
      category: '饮料',
      unit: unit,
      initialPrice: Money.fromYuan(3.5),
    );
  }

  StockUnitRecord stockUnitOf(ProductRecord product) {
    final units = stock.listStockUnits(productId: product.productId);
    if (units.isNotEmpty) {
      return units.first;
    }
    return stock.createStockUnit(
      productId: product.productId,
      barcode: product.sku,
      unit: product.unit,
      priceCents: product.currentPrice.cents,
    );
  }

  Future<void> pumpStockPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: const MaterialApp(home: StockPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('库存总览展示当前库存并对负库存标红', (WidgetTester tester) async {
    final cola = createProduct(sku: 'SKU-001', name: '可口可乐');
    final sprite = createProduct(sku: 'SKU-002', name: '雪碧');
    stock.recordMovement(
      stockUnitId: stockUnitOf(cola).stockUnitId,
      direction: StockDirection.inbound,
      qty: 10,

      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
    stock.recordMovement(
      stockUnitId: stockUnitOf(sprite).stockUnitId,
      direction: StockDirection.outbound,
      qty: 3,

      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );

    await pumpStockPage(tester);

    expect(find.text('可口可乐'), findsOneWidget);
    expect(find.text('雪碧'), findsOneWidget);
    expect(
      find.byKey(
        ValueKey<String>('stock-quantity-${stockUnitOf(cola).stockUnitId}'),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(
              ValueKey<String>(
                'stock-quantity-${stockUnitOf(cola).stockUnitId}',
              ),
            ),
          )
          .data,
      '10 瓶',
    );
    expect(
      find.byKey(
        ValueKey<String>(
          'stock-negative-label-${stockUnitOf(sprite).stockUnitId}',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        ValueKey<String>(
          'stock-negative-icon-${stockUnitOf(sprite).stockUnitId}',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        ValueKey<String>(
          'stock-negative-label-${stockUnitOf(cola).stockUnitId}',
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('通过出入库入口完成入库并刷新库存', (WidgetTester tester) async {
    final product = createProduct();
    await pumpStockPage(tester);

    await tester.tap(find.byKey(const ValueKey<String>('stock-movement-fab')));
    await tester.pumpAndSettle();
    expect(find.text('录入库存变动'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('stock-operator-field')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('stock-direction-in')));
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-qty-field')),
      '8',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-reason-field')),
      '进货',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-reference-field')),
      'PO-1',
    );
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('stock-submit-button')));
    await tester.pumpAndSettle();

    expect(find.text('库存'), findsWidgets);
    expect(
      tester
          .widget<Text>(
            find.byKey(
              ValueKey<String>(
                'stock-quantity-${stockUnitOf(product).stockUnitId}',
              ),
            ),
          )
          .data,
      '8 瓶',
    );
    final event = store
        .eventsForDevice('device-test')
        .lastWhere((event) => event.type == 'stock.moved');
    expect(event.payload['direction'], 'in');
    expect(event.payload['qty'], 8);
    expect(event.payload['reason'], '进货');
    expect(event.payload['reference'], 'PO-1');
  });

  testWidgets('出库允许负库存并在总览标红', (WidgetTester tester) async {
    final product = createProduct();
    await pumpStockPage(tester);

    await tester.tap(find.byKey(const ValueKey<String>('stock-movement-fab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('stock-direction-out')));
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-qty-field')),
      '2',
    );
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('stock-submit-button')));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(
            find.byKey(
              ValueKey<String>(
                'stock-quantity-${stockUnitOf(product).stockUnitId}',
              ),
            ),
          )
          .data,
      '-2 瓶',
    );
    expect(
      find.byKey(
        ValueKey<String>(
          'stock-negative-label-${stockUnitOf(product).stockUnitId}',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('键盘弹起时保存按钮仍可见且可直接点按', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final product = createProduct();
    await pumpStockPage(tester);
    await tester.tap(find.byKey(const ValueKey<String>('stock-movement-fab')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-qty-field')),
      '24',
    );

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();

    final Finder submit = find.byKey(
      const ValueKey<String>('stock-submit-button'),
    );
    expect(submit, findsOneWidget);
    expect(tester.getRect(submit).bottom, lessThanOrEqualTo(900 - 300));
    expect(submit.hitTestable(), findsOneWidget);

    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(
            find.byKey(
              ValueKey<String>(
                'stock-quantity-${stockUnitOf(product).stockUnitId}',
              ),
            ),
          )
          .data,
      '24 瓶',
    );
  });

  testWidgets('无商品时显示空态引导', (WidgetTester tester) async {
    await pumpStockPage(tester);
    expect(find.text('暂无商品'), findsOneWidget);
    expect(find.textContaining('请先在“商品”页建档'), findsOneWidget);
  });
}
