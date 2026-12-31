import 'dart:async';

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
import 'package:pos_app/features/stock/application/stock_controller.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/stock/data/stock_unpack_preference_store.dart';
import 'package:pos_app/features/stock/stock_page.dart';
import 'package:pos_app/features/stock/stock_unpack_page.dart';
import 'package:pos_app/features/stock/widgets/stock_empty_action_view.dart';

class FakeStockUnpackPreferenceStore implements StockUnpackPreferenceStore {
  FakeStockUnpackPreferenceStore({this.stored});

  StockUnpackPreference? stored;
  StockUnpackPreference? lastWritten;
  int writeCount = 0;
  int clearCount = 0;
  Object? readError;
  Object? writeError;
  Completer<StockUnpackPreference?>? pendingRead;

  @override
  Future<StockUnpackPreference?> read() async {
    if (pendingRead != null) {
      return pendingRead!.future;
    }
    if (readError != null) {
      throw readError!;
    }
    return stored;
  }

  @override
  Future<void> write(StockUnpackPreference preference) async {
    writeCount++;
    if (writeError != null) {
      throw writeError!;
    }
    stored = preference;
    lastWritten = preference;
  }

  @override
  Future<void> clear() async {
    clearCount++;
    stored = null;
  }
}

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

  Future<void> pumpPage(
    WidgetTester tester,
    String sourceStockUnitId, {
    FakeStockUnpackPreferenceStore? preferenceStore,
  }) async {
    final store = preferenceStore ?? FakeStockUnpackPreferenceStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
          stockUnpackPreferenceStoreProvider.overrideWithValue(store),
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
    expect(find.text('从：整箱 → 拆成：单瓶 → 实点数量'), findsOneWidget);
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

    expect(find.text('从：条 → 拆成：盒 → 实点数量'), findsOneWidget);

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

    final prefStore = FakeStockUnpackPreferenceStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
          stockUnpackPreferenceStoreProvider.overrideWithValue(prefStore),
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
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('stock-unpack-operator-field')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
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
    final prefStore = FakeStockUnpackPreferenceStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
          stockUnpackPreferenceStoreProvider.overrideWithValue(prefStore),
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
    final prefStore = FakeStockUnpackPreferenceStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
          stockUnpackPreferenceStoreProvider.overrideWithValue(prefStore),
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

  group('拆箱单预填、快捷搭配与上次记忆 (#223)', () {
    StockUnitRecord addUnit(
      String barcode,
      String unit, {
      String productName = '可口可乐',
    }) {
      return stock.createStockUnit(
        barcode: barcode,
        unit: unit,
        priceCents: 100,
        name: productName,
        category: '饮料',
      );
    }

    void addInbound(StockUnitRecord unit, {num qty = 10}) {
      stock.recordMovement(
        stockUnitId: unit.stockUnitId,
        direction: StockDirection.inbound,
        qty: qty,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
    }

    void addPair(StockUnitRecord source, StockUnitRecord target) {
      stock.createStockUnitPair(
        sourceStockUnitId: source.stockUnitId,
        targetStockUnitId: target.stockUnitId,
        operatorId: '店员',
      );
    }

    Future<void> pumpEntry(
      WidgetTester tester, {
      FakeStockUnpackPreferenceStore? preferenceStore,
      String? sourceStockUnitId,
    }) async {
      final store = preferenceStore ?? FakeStockUnpackPreferenceStore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stockRepositoryProvider.overrideWith((Ref ref) async => stock),
            stockUnpackPreferenceStoreProvider.overrideWithValue(store),
          ],
          child: MaterialApp(
            home: StockUnpackPage(sourceStockUnitId: sourceStockUnitId),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> pumpEntryFrame(
      WidgetTester tester, {
      FakeStockUnpackPreferenceStore? preferenceStore,
      String? sourceStockUnitId,
    }) async {
      final store = preferenceStore ?? FakeStockUnpackPreferenceStore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stockRepositoryProvider.overrideWith((Ref ref) async => stock),
            stockUnpackPreferenceStoreProvider.overrideWithValue(store),
          ],
          child: MaterialApp(
            home: StockUnpackPage(sourceStockUnitId: sourceStockUnitId),
          ),
        ),
      );
    }

    DropdownButtonFormField<String> srcField(WidgetTester t) {
      return t.widget<DropdownButtonFormField<String>>(
        find.byKey(const ValueKey<String>('stock-unpack-source-field')),
      );
    }

    DropdownButtonFormField<String> tgtField(WidgetTester t) {
      return t.widget<DropdownButtonFormField<String>>(
        find.byKey(const ValueKey<String>('stock-unpack-target-field')),
      );
    }

    Finder pairBtn(String s, String t) =>
        find.byKey(ValueKey<String>('stock-unpack-configured-pair-$s>$t'));

    testWidgets('无参入口全店唯一 active 搭配自动预填源和目标', (WidgetTester tester) async {
      final pair = createPair();
      await pumpEntry(tester);

      expect(srcField(tester).initialValue, pair.source.stockUnitId);
      expect(tgtField(tester).initialValue, pair.target.stockUnitId);
      expect(find.text('从：箱 → 拆成：瓶 → 实点数量'), findsOneWidget);
      expect(
        pairBtn(pair.source.stockUnitId, pair.target.stockUnitId),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('快捷区点击一次同时带入源与目标且不自动提交、手动目标覆盖', (WidgetTester tester) async {
      final a = addUnit('BC-223-2-A', '箱');
      final b = addUnit('BC-223-2-B', '瓶');
      final c = addUnit('BC-223-2-C', '罐');
      stock.createStockUnitGroup(<String>[
        a.stockUnitId,
        b.stockUnitId,
        c.stockUnitId,
      ]);
      addPair(a, b);
      addPair(a, c);
      addInbound(a);

      await pumpEntry(tester);
      expect(srcField(tester).initialValue, isNull);
      expect(tgtField(tester).initialValue, isNull);

      await tester.ensureVisible(pairBtn(a.stockUnitId, b.stockUnitId));
      await tester.pump();
      await tester.tap(pairBtn(a.stockUnitId, b.stockUnitId));
      await tester.pumpAndSettle();
      expect(srcField(tester).initialValue, a.stockUnitId);
      expect(tgtField(tester).initialValue, b.stockUnitId);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
            )
            .onPressed,
        isNull,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('stock-unpack-target-field')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('罐（条码 BC-223-2-C）').last);
      await tester.pumpAndSettle();
      expect(tgtField(tester).initialValue, c.stockUnitId);
      expect(tester.takeException(), isNull);
    });

    testWidgets('快捷区无重复按钮且视口高度 ≤72 不随搭配数增长', (WidgetTester tester) async {
      final a = addUnit('BC-223-3-A', '箱');
      final b = addUnit('BC-223-3-B', '瓶');
      final c = addUnit('BC-223-3-C', '罐');
      final d = addUnit('BC-223-3-D', '盒');
      stock.createStockUnitGroup(<String>[
        a.stockUnitId,
        b.stockUnitId,
        c.stockUnitId,
        d.stockUnitId,
      ]);
      addPair(a, b);
      addPair(a, c);

      await pumpEntry(tester);
      final Finder quickArea = find.byKey(
        const ValueKey<String>('stock-unpack-configured-pairs'),
      );
      expect(quickArea, findsOneWidget);
      final double h1 = tester.getSize(quickArea).height;
      expect(h1, greaterThan(0));
      expect(h1, lessThanOrEqualTo(72.0));

      addPair(a, d);
      addPair(b, c);
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(StockUnpackPage)),
      );
      container.invalidate(stockProvider);
      container.invalidate(allStockUnitPairsProvider);
      await tester.pumpAndSettle();

      final double h2 = tester.getSize(quickArea).height;
      expect(h2, h1);
      expect(h2, lessThanOrEqualTo(72.0));
      expect(pairBtn(a.stockUnitId, b.stockUnitId), findsOneWidget);
      expect(pairBtn(a.stockUnitId, c.stockUnitId), findsOneWidget);
      expect(pairBtn(a.stockUnitId, d.stockUnitId), findsOneWidget);
      expect(pairBtn(b.stockUnitId, c.stockUnitId), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('源只有一个 active 目标自动带出，两个目标不自动带出（手动源下拉路径）', (
      WidgetTester tester,
    ) async {
      final s = addUnit('BC-223-4-S', '箱');
      final t1 = addUnit('BC-223-4-T1', '瓶');
      final u = addUnit('BC-223-4-U', '袋');
      final v1 = addUnit('BC-223-4-V1', '罐');
      final v2 = addUnit('BC-223-4-V2', '盒');
      stock.createStockUnitGroup(<String>[
        s.stockUnitId,
        t1.stockUnitId,
        u.stockUnitId,
        v1.stockUnitId,
        v2.stockUnitId,
      ]);
      addPair(s, t1);
      addPair(u, v1);
      addPair(u, v2);

      await pumpEntry(tester);
      expect(srcField(tester).initialValue, isNull);
      expect(tgtField(tester).initialValue, isNull);

      await tester.tap(
        find.byKey(const ValueKey<String>('stock-unpack-source-field')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('箱（条码 BC-223-4-S）').last);
      await tester.pumpAndSettle();
      expect(srcField(tester).initialValue, s.stockUnitId);
      expect(tgtField(tester).initialValue, t1.stockUnitId);

      await tester.tap(
        find.byKey(const ValueKey<String>('stock-unpack-source-field')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('袋（条码 BC-223-4-U）').last);
      await tester.pumpAndSettle();
      expect(srcField(tester).initialValue, u.stockUnitId);
      expect(tgtField(tester).initialValue, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('核心回归：≥2 条 active 搭配 + 无参入口 + 预置记忆（非排序首项）优先于兜底，提交成功后写入 store', (
      WidgetTester tester,
    ) async {
      final sA = addUnit('BC-223-5-SA', '箱');
      final tA = addUnit('BC-223-5-TA', '瓶');
      final sB = addUnit('BC-223-5-SB', '条');
      final tB = addUnit('BC-223-5-TB', '罐');
      stock.createStockUnitGroup(<String>[
        sA.stockUnitId,
        tA.stockUnitId,
        sB.stockUnitId,
        tB.stockUnitId,
      ]);
      addPair(sA, tA);
      addPair(sB, tB);
      addInbound(sA);
      addInbound(sB);

      final List<String> keys = <String>[
        '${sA.stockUnitId}>${tA.stockUnitId}',
        '${sB.stockUnitId}>${tB.stockUnitId}',
      ]..sort();
      final List<String> parts = keys[1].split('>');
      final String memSrc = parts[0];
      final String memTgt = parts[1];

      final FakeStockUnpackPreferenceStore store =
          FakeStockUnpackPreferenceStore(
            stored: StockUnpackPreference(
              sourceStockUnitId: memSrc,
              targetStockUnitId: memTgt,
            ),
          );
      await pumpEntry(tester, preferenceStore: store);
      expect(srcField(tester).initialValue, memSrc);
      expect(tgtField(tester).initialValue, memTgt);

      await tester.enterText(
        find.byKey(const ValueKey<String>('stock-unpack-actual-qty-field')),
        '1',
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('stock-unpack-note-field')),
        '测试拆箱',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
      );
      await tester.pumpAndSettle();

      expect(store.writeCount, 1);
      expect(store.lastWritten, isNotNull);
      expect(store.lastWritten!.sourceStockUnitId, memSrc);
      expect(store.lastWritten!.targetStockUnitId, memTgt);
      expect(tester.takeException(), isNull);
    });

    testWidgets('对照：无参多搭配无记忆保持空态、无参唯一搭配无记忆走兜底、显式源不被异源记忆覆盖也不清文件、显式源同源记忆带出目标', (
      WidgetTester tester,
    ) async {
      final uniquePair = createPair();
      await pumpEntry(tester);
      expect(srcField(tester).initialValue, uniquePair.source.stockUnitId);
      expect(tgtField(tester).initialValue, uniquePair.target.stockUnitId);

      stock.removeStockUnitPair(
        pairId: stock.listStockUnitPairs().single.pairId,
      );
      await tester.pumpWidget(const SizedBox());

      final srcX = addUnit('BC-223-6-SRCX', '箱');
      final tx1 = addUnit('BC-223-6-TX1', '瓶');
      final tx2 = addUnit('BC-223-6-TX2', '罐');
      final srcY = addUnit('BC-223-6-SRCY', '条');
      final ty1 = addUnit('BC-223-6-TY1', '盒');
      stock.createStockUnitGroup(<String>[
        srcX.stockUnitId,
        tx1.stockUnitId,
        tx2.stockUnitId,
        srcY.stockUnitId,
        ty1.stockUnitId,
      ]);
      addPair(srcX, tx1);
      addPair(srcX, tx2);
      addPair(srcY, ty1);

      final FakeStockUnpackPreferenceStore emptyStore =
          FakeStockUnpackPreferenceStore();
      await pumpEntry(tester, preferenceStore: emptyStore);
      expect(srcField(tester).initialValue, isNull);
      expect(tgtField(tester).initialValue, isNull);
      expect(emptyStore.clearCount, 0);

      await tester.pumpWidget(const SizedBox());
      final FakeStockUnpackPreferenceStore crossStore =
          FakeStockUnpackPreferenceStore(
            stored: StockUnpackPreference(
              sourceStockUnitId: srcY.stockUnitId,
              targetStockUnitId: ty1.stockUnitId,
            ),
          );
      await pumpPage(tester, srcX.stockUnitId, preferenceStore: crossStore);
      expect(srcField(tester).initialValue, srcX.stockUnitId);
      expect(crossStore.clearCount, 0);

      await tester.pumpWidget(const SizedBox());
      final FakeStockUnpackPreferenceStore sameStore =
          FakeStockUnpackPreferenceStore(
            stored: StockUnpackPreference(
              sourceStockUnitId: srcX.stockUnitId,
              targetStockUnitId: tx2.stockUnitId,
            ),
          );
      await pumpPage(tester, srcX.stockUnitId, preferenceStore: sameStore);
      expect(srcField(tester).initialValue, srcX.stockUnitId);
      expect(tgtField(tester).initialValue, tx2.stockUnitId);
      expect(tester.takeException(), isNull);
    });

    testWidgets('失效记忆（配对被移除）进入表单触发 clear() 并回退到有效兜底或空态', (
      WidgetTester tester,
    ) async {
      final a1s = addUnit('BC-223-7-A1S', '箱');
      final a1t = addUnit('BC-223-7-A1T', '瓶');
      final a2s = addUnit('BC-223-7-A2S', '条');
      final a2t = addUnit('BC-223-7-A2T', '罐');
      stock.createStockUnitGroup(<String>[
        a1s.stockUnitId,
        a1t.stockUnitId,
        a2s.stockUnitId,
        a2t.stockUnitId,
      ]);
      addPair(a1s, a1t);
      addPair(a2s, a2t);

      final StockUnitPairRecord a1Pair = stock.listStockUnitPairs().firstWhere(
        (StockUnitPairRecord p) =>
            p.sourceStockUnitId == a1s.stockUnitId &&
            p.targetStockUnitId == a1t.stockUnitId,
      );
      stock.removeStockUnitPair(pairId: a1Pair.pairId);

      final FakeStockUnpackPreferenceStore store =
          FakeStockUnpackPreferenceStore(
            stored: StockUnpackPreference(
              sourceStockUnitId: a1s.stockUnitId,
              targetStockUnitId: a1t.stockUnitId,
            ),
          );
      await pumpEntry(tester, preferenceStore: store);

      expect(store.clearCount, greaterThan(0));
      expect(store.stored, isNull);
      expect(tgtField(tester).initialValue, isNot(a1t.stockUnitId));
      expect(srcField(tester).initialValue, a2s.stockUnitId);
      expect(tgtField(tester).initialValue, a2t.stockUnitId);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      final FakeStockUnpackPreferenceStore readErrorStore =
          FakeStockUnpackPreferenceStore()..readError = StateError('io error');
      await pumpEntry(tester, preferenceStore: readErrorStore);
      expect(readErrorStore.clearCount, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('运行中当前搭配失效触发 _scheduleTargetCleanup 清空与记忆清理', (
      WidgetTester tester,
    ) async {
      final source = addUnit('BC-223-8-S', '箱');
      final target = addUnit('BC-223-8-T', '瓶');
      stock.createStockUnitGroup(<String>[
        source.stockUnitId,
        target.stockUnitId,
      ]);
      addPair(source, target);

      final FakeStockUnpackPreferenceStore store =
          FakeStockUnpackPreferenceStore(
            stored: StockUnpackPreference(
              sourceStockUnitId: source.stockUnitId,
              targetStockUnitId: target.stockUnitId,
            ),
          );
      await pumpEntry(tester, preferenceStore: store);
      expect(srcField(tester).initialValue, source.stockUnitId);
      expect(tgtField(tester).initialValue, target.stockUnitId);

      stock.deactivateStockUnit(target.stockUnitId);
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(StockUnpackPage)),
      );
      container.invalidate(stockProvider);
      container.invalidate(allStockUnitPairsProvider);
      await tester.pumpAndSettle();

      expect(tgtField(tester).initialValue, isNull);
      expect(store.clearCount, greaterThan(0));
      expect(store.stored, isNull);
      expect(find.text('瓶（条码 BC-223-8-T）'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('用户手动改选后迟到的异步记忆不覆盖手动选择，dispose 后恢复不抛 setState 异常', (
      WidgetTester tester,
    ) async {
      final mSrc = addUnit('BC-223-9-MS', '箱');
      final mTgt = addUnit('BC-223-9-MT', '瓶');
      final hSrc = addUnit('BC-223-9-HS', '条');
      final hTgt = addUnit('BC-223-9-HT', '罐');
      stock.createStockUnitGroup(<String>[
        mSrc.stockUnitId,
        mTgt.stockUnitId,
        hSrc.stockUnitId,
        hTgt.stockUnitId,
      ]);
      addPair(mSrc, mTgt);
      addPair(hSrc, hTgt);

      final FakeStockUnpackPreferenceStore store =
          FakeStockUnpackPreferenceStore();
      store.pendingRead = Completer<StockUnpackPreference?>();
      await pumpEntryFrame(tester, preferenceStore: store);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      await tester.ensureVisible(pairBtn(hSrc.stockUnitId, hTgt.stockUnitId));
      await tester.pump();
      await tester.tap(pairBtn(hSrc.stockUnitId, hTgt.stockUnitId));
      await tester.pump();
      expect(srcField(tester).initialValue, hSrc.stockUnitId);
      expect(tgtField(tester).initialValue, hTgt.stockUnitId);

      store.pendingRead!.complete(
        StockUnpackPreference(
          sourceStockUnitId: mSrc.stockUnitId,
          targetStockUnitId: mTgt.stockUnitId,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(srcField(tester).initialValue, hSrc.stockUnitId);
      expect(tgtField(tester).initialValue, hTgt.stockUnitId);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      final FakeStockUnpackPreferenceStore store2 =
          FakeStockUnpackPreferenceStore();
      store2.pendingRead = Completer<StockUnpackPreference?>();
      await pumpEntryFrame(tester, preferenceStore: store2);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pumpWidget(const SizedBox());
      store2.pendingRead!.complete(
        StockUnpackPreference(
          sourceStockUnitId: mSrc.stockUnitId,
          targetStockUnitId: mTgt.stockUnitId,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('read() 抛异常与 read() 挂起假边界', (WidgetTester tester) async {
      final uniquePair = createPair();
      final FakeStockUnpackPreferenceStore readErrorStore =
          FakeStockUnpackPreferenceStore()..readError = StateError('io error');
      await pumpEntry(tester, preferenceStore: readErrorStore);
      expect(tester.takeException(), isNull);
      expect(srcField(tester).initialValue, uniquePair.source.stockUnitId);
      expect(tgtField(tester).initialValue, uniquePair.target.stockUnitId);

      final s2 = addUnit('BC-223-10-S2', '条');
      final t2 = addUnit('BC-223-10-T2', '罐');
      stock.createStockUnitGroup(<String>[s2.stockUnitId, t2.stockUnitId]);
      addPair(s2, t2);
      await tester.pumpWidget(const SizedBox());
      await pumpEntry(tester, preferenceStore: readErrorStore);
      expect(tester.takeException(), isNull);
      expect(srcField(tester).initialValue, isNull);
      expect(tgtField(tester).initialValue, isNull);
      await tester.tap(pairBtn(s2.stockUnitId, t2.stockUnitId));
      await tester.pumpAndSettle();
      expect(srcField(tester).initialValue, s2.stockUnitId);
      expect(tgtField(tester).initialValue, t2.stockUnitId);

      await tester.pumpWidget(const SizedBox());
      final FakeStockUnpackPreferenceStore hangStore =
          FakeStockUnpackPreferenceStore();
      hangStore.pendingRead = Completer<StockUnpackPreference?>();
      await pumpEntryFrame(tester, preferenceStore: hangStore);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(srcField(tester).initialValue, isNull);
      expect(tgtField(tester).initialValue, isNull);
      expect(
        find.byKey(const ValueKey<String>('stock-unpack-configured-pairs')),
        findsOneWidget,
      );
      await tester.tap(pairBtn(s2.stockUnitId, t2.stockUnitId));
      await tester.pump();
      expect(srcField(tester).initialValue, s2.stockUnitId);
      expect(tgtField(tester).initialValue, t2.stockUnitId);
      hangStore.pendingRead!.complete(null);
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      final FakeStockUnpackPreferenceStore hangingStore =
          FakeStockUnpackPreferenceStore();
      hangingStore.pendingRead = Completer<StockUnpackPreference?>();
      await pumpEntryFrame(
        tester,
        preferenceStore: hangingStore,
        sourceStockUnitId: uniquePair.source.stockUnitId,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(tgtField(tester).initialValue, uniquePair.target.stockUnitId);
      hangingStore.pendingRead!.complete(null);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
