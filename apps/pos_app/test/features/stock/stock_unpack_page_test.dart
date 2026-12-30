// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_editor_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/stock/stock_page.dart';
import 'package:pos_app/features/stock/stock_unpack_page.dart';
import 'package:pos_app/features/stock/widgets/stock_empty_action_view.dart';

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

  ({StockUnitRecord source, StockUnitRecord target}) createPair({
    String productName = '可口可乐',
    String sourceBarcode = 'BC-BOX',
    String targetBarcode = 'BC-BOTTLE',
    String sourceUnit = '箱',
    String targetUnit = '瓶',
  }) {
    final source = stock.createStockUnit(
      barcode: sourceBarcode,
      unit: sourceUnit,
      priceCents: 3500,
      name: productName,
      category: '饮料',
    );
    final target = stock.createStockUnit(
      barcode: targetBarcode,
      unit: targetUnit,
      priceCents: 350,
      name: productName,
      category: '饮料',
    );
    stock.createStockUnitGroup(<String>[
      source.stockUnitId,
      target.stockUnitId,
    ]);
    stock.createStockUnitPair(
      sourceStockUnitId: source.stockUnitId,
      targetStockUnitId: target.stockUnitId,
      operatorId: '店员',
    );
    stock.recordMovement(
      stockUnitId: source.stockUnitId,
      direction: StockDirection.inbound,
      qty: 2,
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
    return (source: source, target: target);
  }

  Future<void> pumpPage(WidgetTester tester, String sourceStockUnitId) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(
          home: StockUnpackPage(sourceStockUnitId: sourceStockUnitId),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('拆箱单页填写实点并确认后源 −1、目标 +actual_qty', (WidgetTester tester) async {
    final pair = createPair();
    await pumpPage(tester, pair.source.stockUnitId);

    expect(find.text('拆箱单'), findsWidgets);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('stock-unpack-current-quantity')),
          )
          .data,
      '当前库存：2 箱',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('瓶（条码 BC-BOTTLE）').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-unpack-actual-qty-field')),
      '5',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-unpack-note-field')),
      '实点 5 瓶',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
    );
    await tester.pumpAndSettle();

    expect(stock.stockItem(pair.source.stockUnitId)!.quantity, 1);
    expect(stock.stockItem(pair.target.stockUnitId)!.quantity, 5);
    expect(stock.stockUnpacksFor(pair.source.stockUnitId), hasLength(1));
  });

  testWidgets('拆箱单页文案为从：/拆成：/实点数量，下拉显示规格名且无库存单位', (WidgetTester tester) async {
    final pair = createPair(sourceUnit: '整箱', targetUnit: '单瓶');
    await pumpPage(tester, pair.source.stockUnitId);

    expect(find.text('从：'), findsOneWidget);
    expect(find.text('拆成：'), findsOneWidget);
    expect(find.text('实点数量'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('stock-unpack-flow-hint')),
      findsOneWidget,
    );
    expect(find.text('从：整箱 → 拆成：选择目标规格 → 实点数量'), findsOneWidget);
    expect(find.textContaining('库存单位'), findsNothing);
    expect(find.text('实点 0 时请填备注'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('stock-unpack-authorizer-field')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('stock-unpack-pin-field')),
      findsNothing,
    );
    expect(find.text('整箱（条码 BC-BOX）'), findsWidgets);

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    expect(find.text('单瓶（条码 BC-BOTTLE）'), findsWidgets);
    await tester.tap(find.text('单瓶（条码 BC-BOTTLE）').last);
    await tester.pumpAndSettle();
    expect(find.text('从：整箱 → 拆成：单瓶 → 实点数量'), findsOneWidget);
  });

  testWidgets('动态 hint 三态随源与目标选择更新', (WidgetTester tester) async {
    final pair = createPair(sourceUnit: '条', targetUnit: '盒');
    await pumpPage(tester, pair.source.stockUnitId);

    expect(find.text('从：条 → 拆成：选择目标规格 → 实点数量'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('盒（条码 BC-BOTTLE）').last);
    await tester.pumpAndSettle();
    expect(find.text('从：条 → 拆成：盒 → 实点数量'), findsOneWidget);

    await pumpPage(tester, '');
    expect(find.text('从：选择源规格 → 拆成：选择目标规格 → 实点数量'), findsOneWidget);
  });

  testWidgets('未配对阻断与跳转按钮：push 添加配对后 pop 返回即时恢复目标候选', (
    WidgetTester tester,
  ) async {
    final pair = createPair();
    stock.removeStockUnitPair(pairId: stock.listStockUnitPairs().single.pairId);
    await pumpPage(tester, pair.source.stockUnitId);

    expect(find.text('当前规格没有可拆搭配，请到规格页「这箱可拆成什么」添加拆箱搭配'), findsOneWidget);
    final Finder goButton = find.byKey(
      const ValueKey<String>('stock-unpack-go-pair-settings-button'),
    );
    expect(goButton, findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
          )
          .onPressed,
      isNull,
    );

    await tester.tap(goButton);
    await tester.pumpAndSettle();
    expect(find.text('这箱可拆成什么'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(
        ValueKey<String>(
          'stock-unit-pair-restore-${stock.listStockUnitPairs().first.pairId}',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(
        ValueKey<String>(
          'stock-unit-pair-restore-${stock.listStockUnitPairs().first.pairId}',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      stock.hasActiveStockUnitPair(
        pair.source.stockUnitId,
        pair.target.stockUnitId,
      ),
      isTrue,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('当前规格没有可拆搭配，请到规格页「这箱可拆成什么」添加拆箱搭配'), findsNothing);
    expect(goButton, findsNothing);
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    expect(find.text('瓶（条码 BC-BOTTLE）'), findsWidgets);
  });

  testWidgets('停用规格不在下拉，传入停用源显示停用阻断提示', (WidgetTester tester) async {
    final pair = createPair();
    stock.deactivateStockUnit(pair.target.stockUnitId);
    await pumpPage(tester, pair.source.stockUnitId);

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    expect(find.text('瓶（条码 BC-BOTTLE）'), findsNothing);

    stock.deactivateStockUnit(pair.source.stockUnitId);
    await pumpPage(tester, pair.source.stockUnitId);

    expect(find.text('当前规格已停用，不能拆箱，请选择其他规格'), findsOneWidget);
    expect(
      find.byKey(
        const ValueKey<String>('stock-unpack-go-pair-settings-button'),
      ),
      findsOneWidget,
    );
    expect(find.text('请先选择从：的规格'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('源/目标双归一化：移除目标配对及停用选中源均无 DropdownButton 断言', (
    WidgetTester tester,
  ) async {
    final source = stock.createStockUnit(
      barcode: 'BC-BOX',
      unit: '箱',
      priceCents: 3500,
      name: '可口可乐',
      category: '饮料',
    );
    final target = stock.createStockUnit(
      barcode: 'BC-BOTTLE',
      unit: '瓶',
      priceCents: 350,
      name: '可口可乐',
      category: '饮料',
    );
    final second = stock.createStockUnit(
      barcode: 'BC-CAN',
      unit: '罐',
      priceCents: 350,
      name: '可口可乐',
      category: '饮料',
    );
    stock.createStockUnitGroup(<String>[
      source.stockUnitId,
      target.stockUnitId,
      second.stockUnitId,
    ]);
    stock.createStockUnitPair(
      sourceStockUnitId: source.stockUnitId,
      targetStockUnitId: target.stockUnitId,
    );
    stock.recordMovement(
      stockUnitId: source.stockUnitId,
      direction: StockDirection.inbound,
      qty: 2,
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
    await pumpPage(tester, source.stockUnitId);
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('瓶（条码 BC-BOTTLE）').last);
    await tester.pumpAndSettle();

    stock.removeStockUnitPair(pairId: stock.listStockUnitPairs().single.pairId);
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpPage(tester, source.stockUnitId);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const ValueKey<String>('stock-unpack-target-field')),
          )
          .initialValue,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
          )
          .onPressed,
      isNull,
    );

    stock.createStockUnitPair(
      sourceStockUnitId: source.stockUnitId,
      targetStockUnitId: target.stockUnitId,
    );
    stock.createStockUnitPair(
      sourceStockUnitId: second.stockUnitId,
      targetStockUnitId: target.stockUnitId,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpPage(tester, second.stockUnitId);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('瓶（条码 BC-BOTTLE）').last);
    await tester.pumpAndSettle();

    stock.deactivateStockUnit(second.stockUnitId);
    await pumpPage(tester, source.stockUnitId);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('全店多商品：源下拉含全部启用规格，目标候选按所选源 active 配对过滤', (
    WidgetTester tester,
  ) async {
    final first = createPair(sourceUnit: '箱', targetUnit: '瓶');
    final otherProduct = products.createProduct(
      sku: 'SKU-002',
      name: '雪碧',
      category: '饮料',
      unit: '盒',
      initialPrice: Money.fromYuan(3.5),
    );
    final otherBox = stock.createStockUnit(
      barcode: 'BC-SPRITE-BOX',
      unit: '条',
      priceCents: 3500,
      name: '雪碧',
      category: '饮料',
    );
    final otherTarget = stock.createStockUnit(
      barcode: 'BC-SPRITE-CAN',
      unit: '罐',
      priceCents: 350,
      name: '雪碧',
      category: '饮料',
    );
    final unpaired = stock.createStockUnit(
      barcode: 'BC-SPRITE-BAG',
      unit: '袋',
      priceCents: 350,
      name: '雪碧',
      category: '饮料',
    );
    stock.createStockUnitGroup(<String>[
      otherProduct.stockUnitId,
      otherBox.stockUnitId,
      otherTarget.stockUnitId,
      unpaired.stockUnitId,
    ]);
    stock.createStockUnitPair(
      sourceStockUnitId: otherBox.stockUnitId,
      targetStockUnitId: otherTarget.stockUnitId,
    );
    stock.recordMovement(
      stockUnitId: first.source.stockUnitId,
      direction: StockDirection.inbound,
      qty: 2,
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
    stock.recordMovement(
      stockUnitId: unpaired.stockUnitId,
      direction: StockDirection.inbound,
      qty: 2,
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: const MaterialApp(home: StockUnpackPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-source-field')),
    );
    await tester.pumpAndSettle();
    expect(find.text('袋（条码 BC-SPRITE-BAG）'), findsWidgets);
    expect(find.text('条（条码 BC-SPRITE-BOX）'), findsWidgets);
    expect(find.text('箱（条码 BC-BOX）'), findsWidgets);

    await tester.tap(find.text('袋（条码 BC-SPRITE-BAG）').last);
    await tester.pumpAndSettle();
    expect(find.text('当前规格没有可拆搭配，请到规格页「这箱可拆成什么」添加拆箱搭配'), findsOneWidget);
    expect(
      find.byKey(
        const ValueKey<String>('stock-unpack-go-pair-settings-button'),
      ),
      findsOneWidget,
    );
    expect(find.text('请先选择从：的规格'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-source-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('箱（条码 BC-BOX）').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    expect(find.text('瓶（条码 BC-BOTTLE）'), findsWidgets);
    expect(find.text('罐（条码 BC-SPRITE-CAN）'), findsNothing);
  });

  testWidgets('拆箱单页实点 0 未填备注时确认按钮前置禁用并提示', (WidgetTester tester) async {
    final pair = createPair();
    await pumpPage(tester, pair.source.stockUnitId);

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('瓶（条码 BC-BOTTLE）').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-unpack-actual-qty-field')),
      '0',
    );
    await tester.pumpAndSettle();

    expect(find.text('实点 0 时请填备注'), findsWidgets);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
          )
          .onPressed,
      isNull,
    );
    expect(stock.stockItem(pair.source.stockUnitId)!.quantity, 2);
    expect(stock.stockItem(pair.target.stockUnitId)!.quantity, 0);
  });

  testWidgets('拆箱单页只要求操作人，不再显示授权人和管理授权码字段', (WidgetTester tester) async {
    final pair = createPair();
    await pumpPage(tester, pair.source.stockUnitId);

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('瓶（条码 BC-BOTTLE）').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-unpack-actual-qty-field')),
      '1',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('stock-unpack-operator-field')),
      '',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
    );
    await tester.pumpAndSettle();

    expect(find.text('请填写操作人'), findsOneWidget);
    expect(find.text('请填写授权人'), findsNothing);
    expect(find.text('请填写管理授权码'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('stock-unpack-authorizer-field')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('stock-unpack-pin-field')),
      findsNothing,
    );
    expect(stock.stockItem(pair.source.stockUnitId)!.quantity, 2);
    expect(stock.stockUnpacksFor(pair.source.stockUnitId), isEmpty);
  });

  testWidgets('拆箱单页 0 库存时确认按钮前置禁用并提示', (WidgetTester tester) async {
    final pair = createPair();
    stock.recordMovement(
      stockUnitId: pair.source.stockUnitId,
      direction: StockDirection.outbound,
      qty: 2,
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
    await pumpPage(tester, pair.source.stockUnitId);

    expect(find.text('当前库存：0 箱'), findsOneWidget);
    expect(find.text('当前库存为 0，请先入库后再拆箱'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('拆箱单页未填实点时确认按钮前置禁用并提示', (WidgetTester tester) async {
    final pair = createPair();
    await pumpPage(tester, pair.source.stockUnitId);

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('瓶（条码 BC-BOTTLE）').last);
    await tester.pumpAndSettle();

    expect(find.text('请先填写实点数量'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('库存页有拆箱单入口', (WidgetTester tester) async {
    createPair();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: const MaterialApp(home: StockPage()),
      ),
    );
    await tester.pumpAndSettle();
    final entry = find.byKey(
      const ValueKey<String>('stock-unpack-entry-button'),
    );
    expect(entry, findsOneWidget);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('拆箱单'), findsWidgets);
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-source-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('箱（条码 BC-BOX）').last);
    await tester.pumpAndSettle();
    expect(find.text('当前库存：2 箱'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    expect(find.text('瓶（条码 BC-BOTTLE）'), findsWidgets);
  });

  testWidgets('窄屏下拆箱单两个库存单位下拉不溢出', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pair = createPair(
      productName: '中华（烟）',
      sourceBarcode: '6900000000201',
      targetBarcode: '6900000000202',
    );
    await pumpPage(tester, pair.source.stockUnitId);
    expect(tester.takeException(), isNull);

    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unpack-target-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('瓶（条码 6900000000202）').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('无商品时显示共享可执行空态', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
          productRepositoryProvider.overrideWith((Ref ref) async => products),
          eventStoreProvider.overrideWith((Ref ref) async => store),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: const MaterialApp(home: StockUnpackPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(StockEmptyActionView), findsOneWidget);
    expect(find.text('还没有商品'), findsOneWidget);
    expect(find.text('先新建一个商品，再回来入库或盘点。'), findsOneWidget);
    expect(find.textContaining('库存单位'), findsNothing);

    final Finder createButton = find.byKey(
      const ValueKey<String>('stock-empty-create-product-button'),
    );
    expect(createButton, findsOneWidget);
    await tester.tap(createButton);
    await tester.pumpAndSettle();
    expect(find.byType(ProductEditorPage), findsOneWidget);
  });
}
