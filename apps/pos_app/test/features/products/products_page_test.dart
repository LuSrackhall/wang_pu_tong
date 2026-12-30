// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_detail_page.dart';
import 'package:pos_app/features/products/products_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';

void main() {
  late SqliteEventStore store;
  late ProductRepository repository;
  late StockRepository stockRepository;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    repository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
    stockRepository = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
  });

  Future<void> pumpProductsPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          stockRepositoryProvider.overrideWith(
            (Ref ref) async => stockRepository,
          ),
        ],
        child: const MaterialApp(home: ProductsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('商品建档、改价、价格历史与停用完整流程', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpProductsPage(tester);
    expect(find.text('暂无商品'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('product-create-fab')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      'SKU-001',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('product-advanced-options')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-category-field')),
      '饮料',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-unit-field')),
      '瓶',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '3.5',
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

    expect(find.text('可口可乐'), findsOneWidget);
    expect(find.text('在售'), findsOneWidget);
    expect(find.text('¥3.50'), findsOneWidget);

    final String productStockUnitId = repository
        .listStockUnits()
        .single
        .stockUnitId;
    await tester.tap(
      find.byKey(ValueKey<String>('product-tile-$productStockUnitId')),
    );
    await tester.pumpAndSettle();

    expect(find.text('规格'), findsOneWidget);
    expect(find.text('管理规格'), findsOneWidget);
    expect(find.textContaining('同款组'), findsNothing);
    expect(find.text('价格历史'), findsOneWidget);
    expect(find.text('暂无改价记录'), findsOneWidget);
    expect(find.text('当前'), findsOneWidget);
    expect(find.text('在售'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('product-change-price')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('price-change-price-field')),
      '4',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('price-change-operator-field')),
      '王五',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('price-change-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.text('¥3.50 → ¥4.00'), findsOneWidget);
    expect(find.textContaining('操作人：王五'), findsOneWidget);
    expect(find.text('暂无改价记录'), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('product-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐 500ml',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('可口可乐 500ml'), findsWidgets);

    final String stockUnitId = repository.listStockUnits().single.stockUnitId;
    await tester.tap(
      find.byKey(ValueKey<String>('product-stock-unit-toggle-$stockUnitId')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('product-toggle-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.text('已停用'), findsOneWidget);
    expect(find.text('在售'), findsNothing);
    expect(find.text('启用'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('product-toggle-active')),
      findsNothing,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-change-price')),
    );
    await tester.pumpAndSettle();
    expect(find.text('该商品暂无可用规格，无法改价'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    final eventTypes = store
        .eventsForDevice('device-test')
        .map((event) => event.type)
        .toList();
    expect(eventTypes, contains('stock.unit.created'));
    expect(eventTypes, isNot(contains('product.created')));
    expect(eventTypes, isNot(contains('product.updated')));
    expect(eventTypes, contains('stock.unit.deactivated'));
    expect(eventTypes, contains('stock.unit.updated'));
    expect(eventTypes, isNot(contains('price.changed')));
    expect(repository.priceHistory(productStockUnitId).single.operatorId, '王五');
  });

  testWidgets('新建商品表单校验必填项', (WidgetTester tester) async {
    await pumpProductsPage(tester);
    await tester.tap(find.byKey(const ValueKey<String>('product-create-fab')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('请输入条码'), findsOneWidget);
    expect(find.text('请输入商品名称'), findsOneWidget);
    expect(find.text('请输入售价'), findsOneWidget);
    expect(store.count(), 0);
  });

  testWidgets('Android 平台新建与编辑商品页显示扫码入口，手动输入保存回归', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          stockRepositoryProvider.overrideWith(
            (Ref ref) async => stockRepository,
          ),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(isAndroid: true),
          ),
        ],
        child: const MaterialApp(home: ProductsPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('product-create-fab')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      'SKU-MANUAL',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '手动商品',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('product-advanced-options')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-category-field')),
      '饮料',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-unit-field')),
      '瓶',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '2.5',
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

    expect(find.text('手动商品'), findsOneWidget);

    final String stockUnitId = repository.listStockUnits().single.stockUnitId;
    await tester.tap(find.byKey(ValueKey<String>('product-tile-$stockUnitId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('product-edit')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsOneWidget,
    );
  });

  testWidgets('商品详情「当前」按被点 stockUnitId 判定，不落到第一条', (WidgetTester tester) async {
    final primary = repository.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stockRepository.createStockUnit(
      barcode: 'SKU-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    stockRepository.createStockUnitGroup(<String>[
      primary.stockUnitId,
      box.stockUnitId,
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          stockRepositoryProvider.overrideWith(
            (Ref ref) async => stockRepository,
          ),
        ],
        child: MaterialApp(
          home: ProductDetailPage(stockUnitId: box.stockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('product-stock-unit-current')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(
          ValueKey<String>('product-stock-unit-${box.stockUnitId}'),
        ),
        matching: find.text('当前'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(
          ValueKey<String>('product-stock-unit-${primary.stockUnitId}'),
        ),
        matching: find.text('当前'),
      ),
      findsNothing,
    );
  });

  testWidgets('从商品列表点第二条规格进入详情时「当前」标在被点规格上', (WidgetTester tester) async {
    final primary = repository.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stockRepository.createStockUnit(
      barcode: 'SKU-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    stockRepository.createStockUnitGroup(<String>[
      primary.stockUnitId,
      box.stockUnitId,
    ]);

    await pumpProductsPage(tester);
    await tester.tap(
      find.byKey(ValueKey<String>('product-tile-${box.stockUnitId}')),
    );
    await tester.pumpAndSettle();

    final ProductDetailPage page = tester.widget<ProductDetailPage>(
      find.byType(ProductDetailPage),
    );
    expect(page.stockUnitId, box.stockUnitId);
    expect(
      find.descendant(
        of: find.byKey(
          ValueKey<String>('product-stock-unit-${box.stockUnitId}'),
        ),
        matching: find.text('当前'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(
          ValueKey<String>('product-stock-unit-${primary.stockUnitId}'),
        ),
        matching: find.text('当前'),
      ),
      findsNothing,
    );
  });

  testWidgets('商品详情启停只作用于单条 stockUnitId，不整组联动', (WidgetTester tester) async {
    final primary = repository.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stockRepository.createStockUnit(
      barcode: 'SKU-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    stockRepository.createStockUnitGroup(<String>[
      primary.stockUnitId,
      box.stockUnitId,
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          stockRepositoryProvider.overrideWith(
            (Ref ref) async => stockRepository,
          ),
        ],
        child: MaterialApp(
          home: ProductDetailPage(stockUnitId: box.stockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder boxToggle = find.byKey(
      ValueKey<String>('product-stock-unit-toggle-${box.stockUnitId}'),
    );
    await tester.tap(boxToggle);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('product-toggle-confirm')),
    );
    await tester.pumpAndSettle();

    expect(repository.stockUnit(box.stockUnitId)!.active, isFalse);
    expect(repository.stockUnit(primary.stockUnitId)!.active, isTrue);
    final List<String> deactivated = store
        .eventsForDevice('device-test')
        .where((event) => event.type == 'stock.unit.deactivated')
        .map((event) => event.payload['stock_unit_id']! as String)
        .toList();
    expect(deactivated, <String>[box.stockUnitId]);
    expect(
      find.descendant(
        of: find.byKey(
          ValueKey<String>('product-stock-unit-${box.stockUnitId}'),
        ),
        matching: find.text('已停用'),
      ),
      findsOneWidget,
    );

    await tester.tap(boxToggle);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('product-toggle-confirm')),
    );
    await tester.pumpAndSettle();

    expect(repository.stockUnit(box.stockUnitId)!.active, isTrue);
    expect(repository.stockUnit(primary.stockUnitId)!.active, isTrue);
  });
}
