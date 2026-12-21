// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/checkout_page.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_editor_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';

DateTime _fixedClock() => DateTime.utc(2026, 2, 3, 10, 30);

void main() {
  late SqliteEventStore store;
  late ProductRepository productRepository;
  late CheckoutRepository checkoutRepository;
  late ShiftRepository shiftRepository;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
    productRepository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
    checkoutRepository = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: productRepository,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
    shiftRepository = ShiftRepository(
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

  Future<void> pumpCheckout(
    WidgetTester tester, {
    BarcodeScanPlatform platform = const BarcodeScanPlatform(),
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => checkoutRepository,
          ),
          shiftRepositoryProvider.overrideWith(
            (Ref ref) async => shiftRepository,
          ),
          productRepositoryProvider.overrideWith(
            (Ref ref) async => productRepository,
          ),
          barcodeScanPlatformProvider.overrideWithValue(platform),
        ],
        child: const MaterialApp(home: CheckoutPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  ProductRecord createProduct({num initialStock = 0}) {
    return productRepository.createProduct(
      sku: '6901234567890',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
      initialStock: initialStock,
    );
  }

  Future<void> addBarcode(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-barcode-field')),
      '6901234567890',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-barcode-add')),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('扫码/手输条码→改数量→授权改价→现金结账完整流程', (WidgetTester tester) async {
    final product = createProduct(initialStock: 2);
    shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));
    await pumpCheckout(tester);

    expect(find.text('购物车为空'), findsOneWidget);

    await addBarcode(tester);
    expect(find.text('可口可乐'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(ValueKey<String>('checkout-qty-${product.productId}')),
          )
          .data,
      '1',
    );

    await tester.tap(
      find.byKey(ValueKey<String>('checkout-qty-plus-${product.productId}')),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            find.byKey(ValueKey<String>('checkout-qty-${product.productId}')),
          )
          .data,
      '2',
    );

    await tester.tap(
      find.byKey(ValueKey<String>('checkout-price-${product.productId}')),
    );
    await tester.pumpAndSettle();
    expect(find.text('本单优惠价（需管理授权）'), findsOneWidget);
    expect(find.text('仅本单生效，不修改商品档案的售价。'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-price-field')),
      '3.00',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-price-operator-field')),
      '店长',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-price-pin-field')),
      '8888',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-price-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.text('本单优惠价已生效'), findsOneWidget);
    expect(productRepository.priceHistory(product.productId), isEmpty);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('checkout-total')))
          .data,
      '¥6.00',
    );

    // #25 回归：SnackBar 仍在显示时，结账按钮也应可点（不得被底部通知遮挡）。
    await tester.tap(find.byKey(const ValueKey<String>('checkout-pay')));
    await tester.pumpAndSettle();
    expect(find.text('结账收款'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-payment-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.text('结账成功：¥6.00'), findsOneWidget);
    expect(find.text('购物车为空'), findsOneWidget);

    final saleEvents = store
        .eventsForDevice('device-test')
        .where((LedgerEvent event) => event.type == 'sale.committed')
        .toList();
    expect(saleEvents, hasLength(1));
    final payload = saleEvents.single.payload;
    expect(payload['total'], 6);
    expect(payload['operator_id'], '店员');
    final line =
        (payload['lines']! as List<Object?>).single! as Map<String, Object?>;
    expect(line['qty'], 2);
    expect(line['unit_price'], 3);
    final payment =
        (payload['payments']! as List<Object?>).single! as Map<String, Object?>;
    expect(payment['method'], 'cash');
    expect(payment['amount'], 6);
  });

  testWidgets('挂单与取单完整流程', (WidgetTester tester) async {
    createProduct();
    await pumpCheckout(tester);
    await addBarcode(tester);

    await tester.tap(find.byKey(const ValueKey<String>('checkout-hold')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-hold-note')),
      '顾客A',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-hold-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.text('已挂单'), findsOneWidget);
    expect(find.text('取单 (1)'), findsOneWidget);
    expect(find.text('购物车为空'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('checkout-retrieve')));
    await tester.pumpAndSettle();
    expect(find.text('顾客A'), findsOneWidget);

    await tester.tap(find.text('顾客A'));
    await tester.pumpAndSettle();

    expect(find.text('可口可乐'), findsOneWidget);
    expect(find.text('取单 (0)'), findsOneWidget);
  });

  testWidgets('应用重启后未结单购物车自动恢复', (WidgetTester tester) async {
    createProduct();
    await pumpCheckout(tester);
    await addBarcode(tester);
    expect(find.text('可口可乐'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await pumpCheckout(tester);

    expect(find.text('可口可乐'), findsOneWidget);
    expect(find.text('购物车为空'), findsNothing);
  });

  testWidgets('管理授权码错误时拒绝改价', (WidgetTester tester) async {
    final product = createProduct();
    await pumpCheckout(tester);
    await addBarcode(tester);

    await tester.tap(
      find.byKey(ValueKey<String>('checkout-price-${product.productId}')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-price-field')),
      '3.00',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-price-pin-field')),
      '0000',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-price-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('管理授权码不正确，本单优惠价未生效'),
      ),
      findsOneWidget,
    );
    expect(find.text('本单优惠价（需管理授权）'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('checkout-total')))
          .data,
      '¥3.50',
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-price-pin-field')),
      '8888',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-price-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.text('本单优惠价已生效'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('checkout-total')))
          .data,
      '¥3.00',
    );
  });

  testWidgets('空购物车可直接新建商品并加入购物车', (WidgetTester tester) async {
    await pumpCheckout(tester);

    expect(find.text('购物车为空'), findsOneWidget);
    expect(find.textContaining('先新建商品，或输入未知条码快捷建档'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('checkout-new-product')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-new-product')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ProductEditorPage), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      '6901234567890',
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

    expect(find.byType(ProductEditorPage), findsNothing);
    expect(find.text('可口可乐'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('checkout-total')))
          .data,
      '¥3.50',
    );
  });

  testWidgets('未找到条码的「快捷添加商品」入口打开 initialSku 新建表单', (
    WidgetTester tester,
  ) async {
    await pumpCheckout(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-barcode-field')),
      '555569050077',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-barcode-add')),
    );
    await tester.pumpAndSettle();
    expect(find.text('未找到条码 555569050077 对应的商品'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-quick-add-action')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ProductEditorPage), findsOneWidget);
    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, '555569050077');
  });

  testWidgets('结账成功后显示收款成功确认：流水号、找零与查看小票入口', (WidgetTester tester) async {
    createProduct(initialStock: 1);
    shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));
    await pumpCheckout(tester);
    await addBarcode(tester);

    await tester.tap(find.byKey(const ValueKey<String>('checkout-pay')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-payment-confirm')),
    );
    await tester.pumpAndSettle();

    final LedgerEvent saleEvent = store
        .eventsForDevice('device-test')
        .singleWhere((LedgerEvent event) => event.type == 'sale.committed');
    final String saleId = saleEvent.payload['sale_id']! as String;

    expect(
      find.byKey(const ValueKey<String>('checkout-success-panel')),
      findsOneWidget,
    );
    expect(find.text('收款成功'), findsOneWidget);
    expect(find.text('收款流水号：$saleId'), findsOneWidget);
    expect(find.text('应收 ¥3.50 · 实收 ¥3.50 · 找零 ¥0.00'), findsOneWidget);

    // 反馈停留时间应超过 SnackBar，避免眨眼即逝看不到。
    await tester.pump(const Duration(seconds: 30));
    expect(
      find.byKey(const ValueKey<String>('checkout-success-panel')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-success-view-receipt')),
    );
    await tester.pumpAndSettle();
    expect(find.text('销售小票'), findsOneWidget);
    expect(find.text('小票单号：$saleId'), findsOneWidget);
    expect(find.text('支付方式：现金 ¥3.50'), findsWidgets);

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-receipt-close')),
    );
    await tester.pumpAndSettle();
    expect(find.text('销售小票'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-success-dismiss')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('checkout-success-panel')),
      findsNothing,
    );
  });

  testWidgets('小屏键盘弹起时本单优惠价对话框可滚动不溢出', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: 400 * 3);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    final product = createProduct();
    shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));
    await pumpCheckout(tester);
    await addBarcode(tester);

    await tester.tap(
      find.byKey(ValueKey<String>('checkout-price-${product.productId}')),
    );
    await tester.pumpAndSettle();

    expect(find.text('本单优惠价（需管理授权）'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('库存不足时购物车行显示库存不足警告', (WidgetTester tester) async {
    final product = createProduct();
    final stock = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
    final unit = stock.createStockUnit(
      productId: product.productId,
      barcode: '6901234567890',
      unit: '瓶',
      priceCents: 350,
    );
    shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));
    await pumpCheckout(tester);
    await addBarcode(tester);

    expect(
      find.byKey(
        ValueKey<String>('checkout-stock-warning-${unit.stockUnitId}'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('库存不足：当前库存 0 件，本单 1 件'), findsOneWidget);
  });

  testWidgets('库存充足时购物车行不显示库存不足警告', (WidgetTester tester) async {
    final product = productRepository.createProduct(
      sku: '6901234567890',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
      initialStock: 5,
    );
    shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));
    await pumpCheckout(tester);
    await addBarcode(tester);

    expect(
      find.byKey(
        ValueKey<String>('checkout-stock-warning-${product.productId}'),
      ),
      findsNothing,
    );
  });

  testWidgets('手机窄屏收银页首屏显示离线提示且不溢出', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 1979);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pumpCheckout(tester);

    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey<String>('checkout-offline-banner')),
      findsOneWidget,
    );
  });

  testWidgets('macOS 800x600 窗口结账成功后仍能查到购物车为空', (WidgetTester tester) async {
    // macOS 窗口 800x600，AppShell 底部 NavigationBar 占 80，收银页可用高度 520。
    tester.view.physicalSize = const Size(800, 520);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    createProduct(initialStock: 1);
    shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));
    await pumpCheckout(tester);
    await addBarcode(tester);

    await tester.tap(find.byKey(const ValueKey<String>('checkout-pay')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-payment-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.text('结账成功：¥3.50'), findsOneWidget);
    expect(find.text('购物车为空'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('条码命中多个库存单位时显式列候选并手工选择', (WidgetTester tester) async {
    final product = createProduct();
    final stock = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
    final first = stock.createStockUnit(
      productId: product.productId,
      barcode: 'DUP-1',
      unit: '瓶',
      priceCents: 350,
    );
    final second = stock.createStockUnit(
      productId: product.productId,
      barcode: 'DUP-1',
      unit: '箱',
      priceCents: 3500,
    );
    shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));
    await pumpCheckout(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-barcode-field')),
      'DUP-1',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-barcode-add')),
    );
    await tester.pumpAndSettle();

    expect(find.text('条码对应多个库存单位，请选择'), findsOneWidget);
    expect(
      find.byKey(
        ValueKey<String>('checkout-stock-unit-candidate-${first.stockUnitId}'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(
        ValueKey<String>('checkout-stock-unit-candidate-${second.stockUnitId}'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('可口可乐'), findsOneWidget);
  });
}
