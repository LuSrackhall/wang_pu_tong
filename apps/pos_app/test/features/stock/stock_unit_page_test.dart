// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_detail_page.dart';
import 'package:pos_app/features/products/product_editor_page.dart';
import 'package:pos_app/features/products/products_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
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

  Future<void> pumpStockUnitPage(
    WidgetTester tester,
    String stockUnitId,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => products),
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(home: StockUnitPage(stockUnitId: stockUnitId)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpProductsPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => products),
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: const MaterialApp(home: ProductsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('规格页展示一货多码规格与这箱可拆成什么', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stock.createStockUnit(
      barcode: 'BC-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    final bottle = stock.createStockUnit(
      barcode: 'BC-BOTTLE',
      unit: '瓶',
      priceCents: 350,
      name: '可口可乐',
    );
    stock.createStockUnitGroup(<String>[
      product.stockUnitId,
      box.stockUnitId,
      bottle.stockUnitId,
    ]);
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
        child: MaterialApp(
          home: StockUnitPage(stockUnitId: product.stockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('规格'), findsOneWidget);
    expect(find.text('添加规格'), findsOneWidget);
    expect(find.textContaining('库存单位'), findsNothing);
    expect(find.textContaining('同款组'), findsNothing);

    expect(
      find.byKey(ValueKey<String>('stock-unit-card-${box.stockUnitId}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey<String>('stock-unit-card-${bottle.stockUnitId}')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey<String>('stock-unit-card-${box.stockUnitId}')),
        matching: find.text('售价 ¥35.00'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(
          ValueKey<String>('stock-unit-card-${bottle.stockUnitId}'),
        ),
        matching: find.text('售价 ¥3.50'),
      ),
      findsOneWidget,
    );
    expect(find.text('这箱可拆成什么'), findsOneWidget);
    expect(find.text('添加拆箱搭配'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const ValueKey<String>('stock-unit-pair-add-button')),
          )
          .onPressed,
      isNotNull,
    );
    expect(find.textContaining('可拆配对'), findsNothing);
    expect(find.textContaining('源库存单位'), findsNothing);
    expect(find.textContaining('目标库存单位'), findsNothing);
    expect(find.text('箱 → 瓶'), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('stock-unit-pair-card-${pair.pairId}')),
      findsOneWidget,
    );
    expect(find.text('可拆'), findsOneWidget);
  });

  testWidgets('拆箱搭配可从页面移除', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stock.createStockUnit(
      barcode: 'BC-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    final bottle = stock.createStockUnit(
      barcode: 'BC-BOTTLE',
      unit: '瓶',
      priceCents: 350,
      name: '可口可乐',
    );
    stock.createStockUnitGroup(<String>[
      product.stockUnitId,
      box.stockUnitId,
      bottle.stockUnitId,
    ]);
    final pair = stock.createStockUnitPair(
      sourceStockUnitId: box.stockUnitId,
      targetStockUnitId: bottle.stockUnitId,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(
          home: StockUnitPage(stockUnitId: product.stockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.byKey(ValueKey<String>('stock-unit-pair-remove-${pair.pairId}')),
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

  testWidgets('移除搭配后建议卡片消失、显示恢复入口，点恢复复用原 pairId 且不再出现建议', (
    WidgetTester tester,
  ) async {
    final product = products.createProduct(
      sku: 'SKU-RESTORE',
      name: '箱装可乐',
      category: '饮料',
      unit: '整箱',
      initialPrice: Money.fromYuan(35),
    );
    final bottle = stock.createStockUnit(
      barcode: 'BC-BOTTLE',
      unit: '单瓶',
      priceCents: 350,
      name: '箱装可乐',
    );
    stock.createStockUnitGroup(<String>[
      product.stockUnitId,
      bottle.stockUnitId,
    ]);
    final box = product;
    final pair = stock.createStockUnitPair(
      sourceStockUnitId: box.stockUnitId,
      targetStockUnitId: bottle.stockUnitId,
    );

    await pumpStockUnitPage(tester, product.stockUnitId);
    expect(find.text('整箱 可拆成单瓶'), findsNothing);
    expect(
      find.byKey(ValueKey<String>('stock-unit-pair-card-${pair.pairId}')),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.byKey(ValueKey<String>('stock-unit-pair-remove-${pair.pairId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey<String>('stock-unit-pair-remove-${pair.pairId}')),
    );
    await tester.pumpAndSettle();

    expect(find.text('已移除'), findsOneWidget);
    expect(find.text('整箱 可拆成单瓶'), findsNothing);
    final Finder restoreButton = find.byKey(
      ValueKey<String>('stock-unit-pair-restore-${pair.pairId}'),
    );
    expect(restoreButton, findsOneWidget);
    await tester.ensureVisible(restoreButton);
    await tester.pumpAndSettle();
    await tester.tap(restoreButton);
    await tester.pumpAndSettle();

    expect(find.text('可拆'), findsOneWidget);
    expect(find.text('已移除'), findsNothing);
    expect(find.text('整箱 可拆成单瓶'), findsNothing);
    expect(
      stock.listStockUnitPairs().where((p) => p.pairId == pair.pairId),
      hasLength(1),
    );
    expect(
      stock.hasActiveStockUnitPair(box.stockUnitId, bottle.stockUnitId),
      isTrue,
    );

    await tester.ensureVisible(
      find.byKey(ValueKey<String>('stock-unit-pair-remove-${pair.pairId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey<String>('stock-unit-pair-remove-${pair.pairId}')),
    );
    await tester.pumpAndSettle();
    expect(find.text('整箱 可拆成单瓶'), findsNothing);
    expect(
      find.byKey(ValueKey<String>('stock-unit-pair-restore-${pair.pairId}')),
      findsOneWidget,
    );
  });

  testWidgets('停用有 active 搭配的规格提示不可用且不出现在搭配弹窗下拉', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-DEACTIVATE-PAIR',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stock.createStockUnit(
      barcode: 'BC-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    stock.createStockUnitGroup(<String>[product.stockUnitId, box.stockUnitId]);
    stock.createStockUnitPair(
      sourceStockUnitId: box.stockUnitId,
      targetStockUnitId: product.stockUnitId,
    );

    await pumpStockUnitPage(tester, product.stockUnitId);
    await tester.ensureVisible(
      find.byKey(ValueKey<String>('stock-unit-toggle-${box.stockUnitId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey<String>('stock-unit-toggle-${box.stockUnitId}')),
    );
    await tester.pumpAndSettle();

    expect(find.text('规格已停用，关联拆箱搭配暂不可用，启用后恢复'), findsOneWidget);
    expect(
      stock.hasActiveStockUnitPair(box.stockUnitId, product.stockUnitId),
      isFalse,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('stock-unit-pair-add-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-pair-add-button')),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-pair-source-field')),
    );
    await tester.pumpAndSettle();
    expect(find.text('BC-BOX · 箱'), findsNothing);
    expect(find.text('${product.barcode} · 瓶'), findsWidgets);
  });

  testWidgets('停用无 active 搭配的规格不弹停用提示', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-DEACTIVATE-NO-PAIR',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stock.createStockUnit(
      barcode: 'BC-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    stock.createStockUnitGroup(<String>[product.stockUnitId, box.stockUnitId]);

    await pumpStockUnitPage(tester, product.stockUnitId);
    await tester.ensureVisible(
      find.byKey(ValueKey<String>('stock-unit-toggle-${box.stockUnitId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey<String>('stock-unit-toggle-${box.stockUnitId}')),
    );
    await tester.pumpAndSettle();

    expect(find.text('规格已停用，关联拆箱搭配暂不可用，启用后恢复'), findsNothing);
    expect(find.text('已停用'), findsOneWidget);
  });

  testWidgets('搭配弹窗目标过滤已存在方向且源下拉仅列 activeUnits', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-DIALOG-FILTER',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stock.createStockUnit(
      barcode: 'BC-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    final can = stock.createStockUnit(
      barcode: 'BC-CAN',
      unit: '罐',
      priceCents: 350,
      name: '可口可乐',
    );
    stock.createStockUnitGroup(<String>[
      product.stockUnitId,
      box.stockUnitId,
      can.stockUnitId,
    ]);
    final bottle = product;
    stock.createStockUnitPair(
      sourceStockUnitId: box.stockUnitId,
      targetStockUnitId: bottle.stockUnitId,
    );
    stock.deactivateStockUnit(can.stockUnitId);

    await pumpStockUnitPage(tester, product.stockUnitId);
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('stock-unit-pair-add-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-pair-add-button')),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-pair-source-field')),
    );
    await tester.pumpAndSettle();
    expect(find.text('BC-BOX · 箱'), findsOneWidget);
    expect(find.text('${product.barcode} · 瓶'), findsOneWidget);
    expect(find.text('BC-CAN · 罐'), findsNothing);

    await tester.tap(find.text('BC-BOX · 箱').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-pair-target-field')),
    );
    await tester.pumpAndSettle();
    expect(find.text('${product.barcode} · 瓶'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('stock-unit-pair-no-candidates')),
      findsOneWidget,
    );
  });

  testWidgets('整箱/单瓶自动建议「整箱 可拆成单瓶」，确认即建 pair', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-BOX-001',
      name: '箱装可乐',
      category: '饮料',
      unit: '整箱',
      initialPrice: Money.fromYuan(35),
    );
    final bottle = stock.createStockUnit(
      barcode: 'BC-BOTTLE',
      unit: '单瓶',
      priceCents: 350,
      name: '箱装可乐',
    );
    stock.createStockUnitGroup(<String>[
      product.stockUnitId,
      bottle.stockUnitId,
    ]);
    final box = product;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(
          home: StockUnitPage(stockUnitId: product.stockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('这箱可拆成什么'), findsOneWidget);
    expect(find.text('整箱 可拆成单瓶'), findsOneWidget);
    expect(
      find.byKey(
        ValueKey<String>(
          'stock-unit-pair-suggestion-${box.stockUnitId}-${bottle.stockUnitId}',
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(
        ValueKey<String>(
          'stock-unit-pair-suggestion-confirm-${box.stockUnitId}-${bottle.stockUnitId}',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      stock.hasActiveStockUnitPair(box.stockUnitId, bottle.stockUnitId),
      isTrue,
    );
    expect(find.text('整箱 → 单瓶'), findsOneWidget);
  });

  testWidgets('无自动建议时显示「从：… 拆成：…」提示', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-NO-SUGGEST',
      name: '拖把',
      category: '日用',
      unit: '大号',
      initialPrice: Money.fromYuan(20),
    );
    final small = stock.createStockUnit(
      barcode: 'BC-SMALL',
      unit: '小号',
      priceCents: 1500,
      name: '拖把',
    );
    stock.createStockUnitGroup(<String>[
      product.stockUnitId,
      small.stockUnitId,
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(
          home: StockUnitPage(stockUnitId: product.stockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('stock-unit-pair-hint')),
      findsOneWidget,
    );
    expect(find.text('从：大号 拆成：小号'), findsOneWidget);
  });

  testWidgets('<2 个库存单位时显示可操作的前置引导', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-ONE-UNIT',
      name: '只有一种规格的商品',
      category: '日用',
      unit: '个',
      initialPrice: Money.fromYuan(5),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(
          home: StockUnitPage(stockUnitId: product.stockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('还差一个规格，先点「添加规格」'), findsOneWidget);
    expect(find.text('添加拆箱搭配'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('stock-unit-pair-add-button')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-pair-add-spec-button')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('stock-unit-barcode-field')),
      findsOneWidget,
    );
  });

  testWidgets('同组规格全部作为卡片展示，不在关联规格区重复列出', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-GROUP',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stock.createStockUnit(
      barcode: 'BC-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    final other = products.createProduct(
      sku: 'SKU-OTHER',
      name: '可口可乐大箱',
      category: '饮料',
      unit: '大箱',
      initialPrice: Money.fromYuan(60),
    );
    const String groupId = 'group-test';
    final List<String> unitIds = <String>[
      product.stockUnitId,
      box.stockUnitId,
      other.stockUnitId,
    ];
    for (int i = 0; i < unitIds.length; i++) {
      store.appendNew(
        storeId: 'store-test',
        deviceId: 'device-test',
        type: LedgerEventType.stockUnitGroupJoined.wireName,
        payload: <String, Object?>{
          'stock_unit_id': unitIds[i],
          'group_id': groupId,
          'operator_id': '',
        },
        now: DateTime.utc(2026, 1, 2, 3, 4 + i),
      );
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
          productRepositoryProvider.overrideWith((Ref ref) async => products),
        ],
        child: MaterialApp(
          home: StockUnitPage(stockUnitId: product.stockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(ValueKey<String>('stock-unit-card-${product.stockUnitId}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey<String>('stock-unit-card-${box.stockUnitId}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey<String>('stock-unit-card-${other.stockUnitId}')),
      findsOneWidget,
    );
    expect(find.text('关联规格'), findsOneWidget);
    for (final StockUnitRecord unit in <StockUnitRecord>[product, box, other]) {
      expect(
        find.byKey(
          ValueKey<String>('stock-unit-group-member-${unit.stockUnitId}'),
        ),
        findsNothing,
      );
    }
    expect(find.text('条码 BC-BOX · 箱'), findsOneWidget);
  });

  testWidgets('关联已有规格：多选未入组规格一次成组，自身不重复出现且已关联规格不可选', (
    WidgetTester tester,
  ) async {
    final target = products.createProduct(
      sku: 'SKU-TARGET',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final targetBox = stock.createStockUnit(
      barcode: 'SKU-TARGET-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    final otherA = products.createProduct(
      sku: 'SKU-A',
      name: '可口可乐大瓶',
      category: '饮料',
      unit: '大瓶',
      initialPrice: Money.fromYuan(5),
    );
    final otherB = products.createProduct(
      sku: 'SKU-B',
      name: '可口可乐礼盒',
      category: '饮料',
      unit: '盒',
      initialPrice: Money.fromYuan(60),
    );
    final otherC = products.createProduct(
      sku: 'SKU-C',
      name: '可口可乐小瓶',
      category: '饮料',
      unit: '小瓶',
      initialPrice: Money.fromYuan(2),
    );
    final grouped = products.createProduct(
      sku: 'SKU-GROUPED',
      name: '雪碧',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    stock.createStockUnitGroup(<String>[
      grouped.stockUnitId,
      otherA.stockUnitId,
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
          productRepositoryProvider.overrideWith((Ref ref) async => products),
        ],
        child: MaterialApp(
          home: StockUnitPage(stockUnitId: target.stockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-group-link-button')),
    );
    await tester.pumpAndSettle();
    expect(find.text('关联已有规格'), findsWidgets);
    expect(
      find.byKey(
        ValueKey<String>('stock-unit-group-candidate-${target.stockUnitId}'),
      ),
      findsNothing,
    );
    expect(
      find.byKey(
        ValueKey<String>('stock-unit-group-candidate-${targetBox.stockUnitId}'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        ValueKey<String>('stock-unit-group-candidate-${grouped.stockUnitId}'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(
          ValueKey<String>('stock-unit-group-candidate-${grouped.stockUnitId}'),
        ),
        matching: find.text('已关联'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        ValueKey<String>('stock-unit-group-checkbox-${grouped.stockUnitId}'),
      ),
      findsNothing,
    );
    for (final candidate in <StockUnitRecord>[targetBox, otherB, otherC]) {
      expect(
        find.byKey(
          ValueKey<String>(
            'stock-unit-group-checkbox-${candidate.stockUnitId}',
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(
          ValueKey<String>(
            'stock-unit-group-checkbox-${candidate.stockUnitId}',
          ),
        ),
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-group-link-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('stock-unit-group-link-confirm')),
      findsNothing,
    );
    expect(find.textContaining('关联已有规格失败'), findsNothing);
    final units = products.listAllStockUnits();
    final List<StockUnitRecord> linked =
        <StockUnitRecord>[target, targetBox, otherB, otherC]
            .map(
              (StockUnitRecord u) =>
                  units.singleWhere((x) => x.stockUnitId == u.stockUnitId),
            )
            .toList();
    expect(linked.map((StockUnitRecord u) => u.groupId).toSet(), hasLength(1));
    expect(linked.first.groupId, isNotNull);
    final joined = store
        .deviceIds()
        .expand((String deviceId) => store.eventsForDevice(deviceId))
        .where((e) => e.type == 'stock.unit.group.joined')
        .toList();
    expect(joined, hasLength(6));
    expect(stock.listStockUnitPairs(), isEmpty);
  });

  testWidgets('规格卡片单条停用只停该条并可在卡片内启用', (WidgetTester tester) async {
    final product = products.createProduct(
      sku: 'SKU-TOGGLE',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stock.createStockUnit(
      barcode: 'BC-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    stock.createStockUnitGroup(<String>[product.stockUnitId, box.stockUnitId]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(
          home: StockUnitPage(stockUnitId: product.stockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('在售'), findsNWidgets(2));
    await tester.tap(
      find.byKey(ValueKey<String>('stock-unit-toggle-${box.stockUnitId}')),
    );
    await tester.pumpAndSettle();

    expect(
      stock
          .listStockUnits(stockUnitId: product.stockUnitId)
          .firstWhere((unit) => unit.stockUnitId == box.stockUnitId)
          .active,
      isFalse,
    );
    expect(
      stock
          .listStockUnits(stockUnitId: product.stockUnitId)
          .firstWhere((unit) => unit.stockUnitId == product.stockUnitId)
          .active,
      isTrue,
    );
    expect(find.text('已停用'), findsOneWidget);

    await tester.tap(
      find.byKey(ValueKey<String>('stock-unit-toggle-${box.stockUnitId}')),
    );
    await tester.pumpAndSettle();
    expect(
      stock
          .listStockUnits(stockUnitId: product.stockUnitId)
          .firstWhere((unit) => unit.stockUnitId == box.stockUnitId)
          .active,
      isTrue,
    );
  });

  testWidgets('规格卡「删除」按钮位于「停用」旁，弹窗展示条码、单位、售价与不可恢复文案', (
    WidgetTester tester,
  ) async {
    final product = products.createProduct(
      sku: 'SKU-DELETE-DIALOG',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    await pumpStockUnitPage(tester, product.stockUnitId);

    final Finder deleteButton = find.byKey(
      ValueKey<String>('stock-unit-delete-${product.stockUnitId}'),
    );
    expect(deleteButton, findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('stock-unit-toggle-${product.stockUnitId}')),
      findsOneWidget,
    );

    await tester.tap(deleteButton);
    await tester.pumpAndSettle();

    final Finder dialog = find.byKey(
      const ValueKey<String>('stock-unit-delete-dialog'),
    );
    expect(dialog, findsOneWidget);
    expect(find.text('确认删除规格'), findsOneWidget);
    expect(
      find.descendant(
        of: dialog,
        matching: find.text('条码 SKU-DELETE-DIALOG · 瓶'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('售价 ¥3.50')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('彻底删除')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('不可恢复')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('历史流水保留')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('原条码')),
      findsOneWidget,
    );
    expect(find.text('取消'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('stock-unit-delete-confirm')),
      findsOneWidget,
    );

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(deleteButton, findsOneWidget);
  });

  testWidgets('确认删除成功后规格卡消失且仓库投影 isDeleted 为 true', (
    WidgetTester tester,
  ) async {
    final product = products.createProduct(
      sku: 'SKU-DELETE-OK',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    await pumpStockUnitPage(tester, product.stockUnitId);

    await tester.tap(
      find.byKey(ValueKey<String>('stock-unit-delete-${product.stockUnitId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-delete-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(ValueKey<String>('stock-unit-card-${product.stockUnitId}')),
      findsNothing,
    );
    expect(
      SqliteProjectionStore(
        store,
      ).restore().stockUnits.isDeleted(product.stockUnitId),
      isTrue,
    );
    expect(find.text('该商品规格已删除或暂无规格'), findsOneWidget);
  });

  testWidgets('有库存规格删除被拒：显示 stock-unit-delete-error SnackBar 且规格卡仍在', (
    WidgetTester tester,
  ) async {
    final product = products.createProduct(
      sku: 'SKU-DELETE-BLOCKED',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
      initialStock: 5,
    );
    await pumpStockUnitPage(tester, product.stockUnitId);
    final int before = store.eventsForDevice('device-test').length;

    await tester.tap(
      find.byKey(ValueKey<String>('stock-unit-delete-${product.stockUnitId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-delete-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('stock-unit-delete-error')),
      findsOneWidget,
    );
    expect(find.textContaining('该规格暂不能删除'), findsOneWidget);
    expect(find.textContaining('当前库存余额不为 0'), findsOneWidget);
    expect(find.textContaining('请先改用「停用」'), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('stock-unit-card-${product.stockUnitId}')),
      findsOneWidget,
    );
    expect(store.eventsForDevice('device-test').length, before);
    expect(
      store
          .eventsForDevice('device-test')
          .where((event) => event.type == 'stock.unit.deleted'),
      isEmpty,
    );
  });

  testWidgets(
    '真实 push 链路：ProductsPage→ProductDetailPage→StockUnitPage 删除唯一规格回商品列表',
    (WidgetTester tester) async {
      final product = products.createProduct(
        sku: 'SKU-DELETE-NAV-1',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      await pumpProductsPage(tester);

      await tester.tap(
        find.byKey(ValueKey<String>('product-tile-${product.stockUnitId}')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ProductDetailPage), findsOneWidget);
      expect(
        find.byWidgetPredicate((Widget widget) {
          final Key? key = widget.key;
          return key is ValueKey<String> &&
              key.value.startsWith('stock-unit-delete-');
        }),
        findsNothing,
      );
      expect(
        find.byKey(
          ValueKey<String>('product-stock-unit-toggle-${product.stockUnitId}'),
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('product-stock-units-manage')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(StockUnitPage), findsOneWidget);

      await tester.tap(
        find.byKey(
          ValueKey<String>('stock-unit-delete-${product.stockUnitId}'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('stock-unit-delete-confirm')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(StockUnitPage), findsNothing);
      expect(find.byType(ProductDetailPage), findsNothing);
      expect(find.text('商品不存在或已被移除'), findsNothing);
      expect(find.byType(ProductsPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('product-refresh')),
        findsOneWidget,
      );
      expect(find.text('暂无商品'), findsOneWidget);
      expect(
        find.byKey(ValueKey<String>('product-tile-${product.stockUnitId}')),
        findsNothing,
      );
    },
  );

  testWidgets(
    '真实 push 链路：ProductDetailPage→ProductEditorPage→StockUnitPage 删除唯一规格回商品列表',
    (WidgetTester tester) async {
      final product = products.createProduct(
        sku: 'SKU-DELETE-NAV-2',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      await pumpProductsPage(tester);

      await tester.tap(
        find.byKey(ValueKey<String>('product-tile-${product.stockUnitId}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('product-edit')));
      await tester.pumpAndSettle();
      expect(find.byType(ProductEditorPage), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('product-stock-units-manage')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('product-stock-units-manage')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(StockUnitPage), findsOneWidget);

      await tester.tap(
        find.byKey(
          ValueKey<String>('stock-unit-delete-${product.stockUnitId}'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('stock-unit-delete-confirm')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(StockUnitPage), findsNothing);
      expect(find.byType(ProductEditorPage), findsNothing);
      expect(find.byType(ProductDetailPage), findsNothing);
      expect(find.text('商品不存在或已被移除'), findsNothing);
      expect(find.byType(ProductsPage), findsOneWidget);
      expect(find.text('暂无商品'), findsOneWidget);
    },
  );

  testWidgets('多规格商品删一条后仍留在 StockUnitPage，剩余规格卡可见', (
    WidgetTester tester,
  ) async {
    final product = products.createProduct(
      sku: 'SKU-DELETE-MULTI',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final box = stock.createStockUnit(
      barcode: 'SKU-DELETE-MULTI-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
    );
    stock.createStockUnitGroup(<String>[product.stockUnitId, box.stockUnitId]);
    await pumpStockUnitPage(tester, product.stockUnitId);

    await tester.tap(
      find.byKey(ValueKey<String>('stock-unit-delete-${box.stockUnitId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-delete-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(StockUnitPage), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('stock-unit-card-${box.stockUnitId}')),
      findsNothing,
    );
    expect(
      find.byKey(ValueKey<String>('stock-unit-card-${product.stockUnitId}')),
      findsOneWidget,
    );
    expect(find.text('已删除规格，可用原条码重新建档'), findsOneWidget);
  });
}
