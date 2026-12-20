import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pos_app/features/checkout/checkout_page.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_editor_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/scanner/barcode_scan_dialog.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';
import 'package:pos_app/platform/hardware_providers.dart';
import 'package:pos_app/platform/hardware_settings.dart';
import 'package:pos_app/platform/pos_hardware.dart';

class _FakeScanner implements BarcodeScanner {
  final StreamController<ScanEvent> _controller =
      StreamController<ScanEvent>.broadcast();
  bool running = false;
  int startCount = 0;
  int stopCount = 0;

  @override
  bool get isRunning => running;

  @override
  Stream<ScanEvent> get scans => _controller.stream;

  @override
  Future<void> start() async {
    startCount += 1;
    running = true;
  }

  @override
  Future<void> stop() async {
    stopCount += 1;
    running = false;
  }

  void emit(String code) {
    _controller.add(
      ScanEvent(code: code, scannedAt: DateTime.utc(2026, 12, 15)),
    );
  }

  Future<void> close() => _controller.close();
}

class _FakePosHardware implements PosHardware {
  final _FakeScanner fakeScanner = _FakeScanner();

  @override
  bool get isSupported => true;

  @override
  BarcodeScanner get scanner => fakeScanner;

  @override
  PosReceiptPrinter get printer => throw UnimplementedError();

  @override
  CashDrawer get cashDrawer => throw UnimplementedError();

  @override
  CustomerDisplay get customerDisplay => throw UnimplementedError();

  @override
  Future<void> dispose() async {}
}

BarcodeScanWidgetBuilder _resultBuilder(BarcodeScanResult result) {
  return (BuildContext context, ValueChanged<BarcodeScanResult> onScan) =>
      TextButton(
        key: const ValueKey<String>('fake-camera-scan-result'),
        onPressed: () => onScan(result),
        child: const Text('模拟扫码'),
      );
}

DateTime _fixedClock() => DateTime.utc(2026, 2, 3, 10, 30);

void main() {
  late SqliteEventStore store;
  late ProductRepository productRepository;
  late CheckoutRepository checkoutRepository;
  late ShiftRepository shiftRepository;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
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
    HardwareSettings settings = const HardwareSettings(),
    _FakePosHardware? hardware,
    BarcodeScanWidgetBuilder? barcodeScanBuilder,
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
          initialHardwareSettingsProvider.overrideWithValue(settings),
          if (hardware != null) posHardwareProvider.overrideWithValue(hardware),
        ],
        child: MaterialApp(
          home: CheckoutPage(barcodeScanBuilder: barcodeScanBuilder),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  ProductRecord seedProduct({
    required String sku,
    required String name,
    String category = '饮料',
    String unit = '瓶',
    Money initialPrice = const Money.cents(350),
  }) {
    return productRepository.createProduct(
      sku: sku,
      name: name,
      category: category,
      unit: unit,
      initialPrice: initialPrice,
    );
  }

  Future<void> submitBarcode(WidgetTester tester, String code) async {
    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-barcode-field')),
      code,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-barcode-add')),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openQuickAddFromManual(WidgetTester tester, String code) async {
    await submitBarcode(tester, code);
    expect(find.text('未找到条码 $code 对应的商品'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-quick-add-action')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ProductEditorPage), findsOneWidget);
  }

  Future<void> scrollEditorToTop(WidgetTester tester) async {
    await tester.drag(
      find
          .descendant(
            of: find.byType(ProductEditorPage),
            matching: find.byType(Scrollable),
          )
          .first,
      const Offset(0, 2000),
    );
    await tester.pumpAndSettle();
  }

  String fieldText(WidgetTester tester, String key) {
    final TextFormField field = tester.widget<TextFormField>(
      find.byKey(ValueKey<String>(key)),
    );
    return field.controller!.text;
  }

  testWidgets('手动输入未入库条码显示「快捷添加商品」入口并打开预填 initialSku 的新建表单', (
    WidgetTester tester,
  ) async {
    await pumpCheckout(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-barcode-field')),
      '  6900000000001  ',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-barcode-add')),
    );
    await tester.pumpAndSettle();

    expect(find.text('未找到条码 6900000000001 对应的商品'), findsOneWidget);
    expect(find.text('快捷添加商品'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('checkout-quick-add-action')),
      findsOneWidget,
    );
    final SnackBar snack = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snack.duration, const Duration(seconds: 8));

    final SemanticsHandle semantics = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(RegExp('未找到条码 6900000000001 对应的商品')),
      findsWidgets,
    );
    expect(find.bySemanticsLabel(RegExp('快捷添加商品')), findsWidgets);
    semantics.dispose();

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-quick-add-action')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ProductEditorPage), findsOneWidget);
    expect(find.text('新建商品'), findsOneWidget);
    expect(fieldText(tester, 'packaging-form-barcode-0'), '6900000000001');
    expect(fieldText(tester, 'product-name-field'), isEmpty);
    expect(fieldText(tester, 'product-category-field'), isEmpty);
    expect(fieldText(tester, 'packaging-form-name-0'), isEmpty);
    expect(fieldText(tester, 'packaging-form-price-0'), isEmpty);
  });

  testWidgets('快捷添加保存成功后返回收银并加入购物车（原购物车保留）', (WidgetTester tester) async {
    final ProductRecord existing = seedProduct(
      sku: '6901234567890',
      name: '可口可乐',
    );
    await pumpCheckout(tester);
    await submitBarcode(tester, '6901234567890');
    expect(find.text('可口可乐'), findsOneWidget);

    final CartDraft before = checkoutRepository.loadOrCreateActiveDraft();
    final String? originalLineId = before.lineFor(existing.productId)?.lineId;

    await openQuickAddFromManual(tester, '6900000000002');
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '新商品',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-name-0')),
      '瓶',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-price-0')),
      '12.5',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ProductEditorPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    expect(find.byType(ProductEditorPage), findsNothing);
    expect(find.text('已添加商品：新商品'), findsOneWidget);

    final ProductRecord created = productRepository.listProducts().singleWhere(
      (ProductRecord product) => product.sku == '6900000000002',
    );
    expect(created.name, '新商品');
    expect(created.currentPrice, Money.fromYuan(12.5));

    final CartDraft after = checkoutRepository.loadOrCreateActiveDraft();
    expect(after.lines, hasLength(2));
    expect(after.lineFor(existing.productId)?.lineId, originalLineId);
    expect(after.lineFor(existing.productId)?.qty, 1);
    expect(after.lineFor(existing.productId)?.unitPrice, Money.fromYuan(3.5));
    expect(after.lineFor(created.productId)?.qty, 1);
    expect(after.lineFor(created.productId)?.unitPrice, Money.fromYuan(12.5));
    expect(after.total, Money.fromYuan(16.0));
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('checkout-total')))
          .data,
      '¥16.00',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(ValueKey<String>('checkout-qty-${created.productId}')),
          )
          .data,
      '1',
    );
  });

  testWidgets('快捷添加取消返回不创建商品且购物车不变', (WidgetTester tester) async {
    final ProductRecord existing = seedProduct(
      sku: '6901234567890',
      name: '可口可乐',
    );
    await pumpCheckout(tester);
    await submitBarcode(tester, '6901234567890');
    final CartDraft before = checkoutRepository.loadOrCreateActiveDraft();
    final String beforeLineIds = before.lines
        .map((CheckoutLine line) => '${line.lineId}:${line.qty}')
        .join(',');

    await openQuickAddFromManual(tester, '6900000000003');
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(ProductEditorPage), findsNothing);
    expect(productRepository.listProducts(), hasLength(1));
    final CartDraft after = checkoutRepository.loadOrCreateActiveDraft();
    expect(
      after.lines
          .map((CheckoutLine line) => '${line.lineId}:${line.qty}')
          .join(','),
      beforeLineIds,
    );
    expect(after.total, before.total);
    expect(after.lineFor(existing.productId)?.qty, 1);
  });

  testWidgets('快捷添加重复 SKU 显示「SKU 已存在：<sku>」并留在表单', (WidgetTester tester) async {
    seedProduct(sku: 'SKU-EXIST', name: '已有商品');
    await pumpCheckout(tester);
    await openQuickAddFromManual(tester, '6900000000004');

    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      'SKU-EXIST',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '新商品',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-name-0')),
      '瓶',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-price-0')),
      '5',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ProductEditorPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('条码冲突：SKU-EXIST'), findsOneWidget);
    expect(find.byType(ProductEditorPage), findsOneWidget);
    await scrollEditorToTop(tester);
    expect(fieldText(tester, 'product-name-field'), '新商品');
    expect(productRepository.listProducts(), hasLength(1));
    expect(checkoutRepository.loadOrCreateActiveDraft().lines, isEmpty);
  });

  testWidgets('快捷添加表单必填与价格校验沿用新建商品提示', (WidgetTester tester) async {
    await pumpCheckout(tester);
    await openQuickAddFromManual(tester, '6900000000005');

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ProductEditorPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );

    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();
    await scrollEditorToTop(tester);
    expect(find.text('请输入商品名称'), findsOneWidget);
    expect(find.text('请输入初始售价'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '校验商品',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-name-0')),
      '瓶',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-price-0')),
      'abc',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ProductEditorPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();
    expect(find.text('请输入有效金额'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-price-0')),
      '-1',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ProductEditorPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();
    expect(find.text('售价不能为负数'), findsOneWidget);
    expect(find.byType(ProductEditorPage), findsOneWidget);
    expect(productRepository.listProducts(), isEmpty);
  });

  testWidgets('Android 摄像头扫码未入库条码也能触发同一快捷添加流程', (WidgetTester tester) async {
    await pumpCheckout(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(
          rawValue: '6900000000006',
          format: BarcodeFormat.ean13,
        ),
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-scan-toggle')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('fake-camera-scan-result')),
    );
    await tester.pumpAndSettle();

    expect(find.text('未找到条码 6900000000006 对应的商品'), findsOneWidget);
    expect(find.text('快捷添加商品'), findsOneWidget);
  });

  testWidgets('Windows 扫码枪扫码未入库条码也能触发同一快捷添加流程', (WidgetTester tester) async {
    final _FakePosHardware hardware = _FakePosHardware();
    addTearDown(hardware.fakeScanner.close);
    await pumpCheckout(
      tester,
      platform: const BarcodeScanPlatform(isWindows: true),
      settings: const HardwareSettings(scannerMode: ScannerMode.serial),
      hardware: hardware,
    );
    expect(hardware.fakeScanner.isRunning, isTrue);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    hardware.fakeScanner.emit('6900000000007');
    await tester.pumpAndSettle();

    expect(find.text('未找到条码 6900000000007 对应的商品'), findsOneWidget);
    expect(find.text('快捷添加商品'), findsOneWidget);
  });

  testWidgets('HarmonyOS 可用扫码能力时摄像头入口也能触发同一快捷添加流程', (
    WidgetTester tester,
  ) async {
    await pumpCheckout(
      tester,
      platform: const BarcodeScanPlatform(
        isHarmonyOS: true,
        harmonyScanKitAvailable: true,
      ),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(
          rawValue: '6900000000008',
          format: BarcodeFormat.qrCode,
        ),
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-scan-toggle')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('fake-camera-scan-result')),
    );
    await tester.pumpAndSettle();

    expect(find.text('未找到条码 6900000000008 对应的商品'), findsOneWidget);
    expect(find.text('快捷添加商品'), findsOneWidget);
  });

  testWidgets('快捷添加保存连点只创建一次商品且只加入购物车一次', (WidgetTester tester) async {
    await pumpCheckout(tester);
    await openQuickAddFromManual(tester, '6900000000009');
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '连点商品',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-name-0')),
      '瓶',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-price-0')),
      '8',
    );

    final Finder saveButton = find.byKey(
      const ValueKey<String>('product-save-button'),
    );
    await tester.scrollUntilVisible(
      saveButton,
      200,
      scrollable: find
          .descendant(
            of: find.byType(ProductEditorPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(saveButton);
    await tester.tap(saveButton, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(productRepository.listProducts(), hasLength(1));
    expect(checkoutRepository.loadOrCreateActiveDraft().lines, hasLength(1));
    expect(checkoutRepository.loadOrCreateActiveDraft().lines.single.qty, 1);
    expect(
      store
          .eventsForDevice('device-test')
          .where((LedgerEvent event) => event.type == 'product.created')
          .length,
      1,
    );
  });
}
