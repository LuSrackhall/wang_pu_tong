import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_editor_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/scanner/barcode_scan_dialog.dart';
import 'package:pos_app/platform/hardware_providers.dart';
import 'package:pos_app/platform/hardware_settings.dart';
import 'package:pos_app/platform/pos_hardware.dart';

class _FakeScanner implements BarcodeScanner {
  final StreamController<ScanEvent> _controller =
      StreamController<ScanEvent>.broadcast();
  bool running = false;
  int startCount = 0;
  int stopCount = 0;
  int failuresRemaining = 0;

  @override
  bool get isRunning => running;

  @override
  Stream<ScanEvent> get scans => _controller.stream;

  @override
  Future<void> start() async {
    startCount += 1;
    if (failuresRemaining > 0) {
      failuresRemaining -= 1;
      throw const HardwareException('无法打开串口 COM9（错误码 5）');
    }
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
        key: const ValueKey<String>('fake-scan-result'),
        onPressed: () => onScan(result),
        child: const Text('模拟扫码'),
      );
}

void _appendHistoricalDuplicate(SqliteEventStore store, String sku) {
  store.appendNew(
    storeId: 'store-test',
    deviceId: 'device-test',
    type: 'product.created',
    payload: <String, Object?>{
      'product_id': newEventId(),
      'sku': sku,
      'name': '历史重复商品',
      'category': '饮料',
      'unit': '瓶',
      'initial_price': 12,
    },
  );
}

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
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
  });

  tearDown(() {
    store.database.dispose();
  });

  Future<void> pumpEditor(
    WidgetTester tester, {
    ProductRecord? product,
    BarcodeScanPlatform platform = const BarcodeScanPlatform(),
    ScannerMode scannerMode = ScannerMode.hidKeyboard,
    BarcodeScanWidgetBuilder? barcodeScanBuilder,
    String? initialSku,
    PosHardware? hardware,
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          barcodeScanPlatformProvider.overrideWithValue(platform),
          initialHardwareSettingsProvider.overrideWithValue(
            HardwareSettings(scannerMode: scannerMode),
          ),
          if (hardware != null) posHardwareProvider.overrideWithValue(hardware),
        ],
        child: MaterialApp(
          home: ProductEditorPage(
            product: product,
            barcodeScanBuilder: barcodeScanBuilder,
            initialSku: initialSku,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String barcodeText(WidgetTester tester, int index) {
    final TextFormField field = tester.widget<TextFormField>(
      find.byKey(ValueKey<String>('packaging-form-barcode-$index')),
    );
    return field.controller!.text;
  }

  Finder scanButtonInRow(int index) => find.descendant(
    of: find.byKey(ValueKey<String>('packaging-form-card-$index')),
    matching: find.byKey(const ValueKey<String>('product-sku-scan-button')),
  );

  Future<void> tapScanAndEmit(WidgetTester tester, {int row = 0}) async {
    await tester.tap(scanButtonInRow(row));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('fake-scan-result')));
    await tester.pumpAndSettle();
  }

  testWidgets('Android 平台新建页每个包装形态条码行都显示扫码按钮并带 Semantics/tooltip', (
    WidgetTester tester,
  ) async {
    const BarcodeScanPlatform android = BarcodeScanPlatform(isAndroid: true);

    await pumpEditor(tester, platform: android);
    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsOneWidget,
    );
    expect(find.byTooltip('扫码输入条码'), findsOneWidget);

    final SemanticsHandle semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('扫码输入条码'), findsWidgets);
    semantics.dispose();

    await tester.tap(
      find.byKey(const ValueKey<String>('packaging-form-add-button')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsNWidgets(2),
    );
    expect(scanButtonInRow(0), findsOneWidget);
    expect(scanButtonInRow(1), findsOneWidget);
  });

  testWidgets('无扫码能力平台不显示扫码按钮', (WidgetTester tester) async {
    await pumpEditor(tester);

    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsNothing,
    );
  });

  testWidgets('Windows 扫码枪能力显示扫码按钮，disabled 时隐藏', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isWindows: true),
      scannerMode: ScannerMode.hidKeyboard,
    );
    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsOneWidget,
    );

    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isWindows: true),
      scannerMode: ScannerMode.disabled,
    );
    expect(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
      findsNothing,
    );
  });

  testWidgets('相机扫码结果 rawValue.trim() 写入对应包装形态条码字段，其它字段不变', (
    WidgetTester tester,
  ) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(
          rawValue: '  6901234567892  ',
          format: BarcodeFormat.ean13,
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '原商品名',
    );

    await tapScanAndEmit(tester);

    final TextFormField barcodeField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
    );
    expect(barcodeField.controller!.text, '6901234567892');
    expect(
      barcodeField.controller!.selection,
      const TextSelection.collapsed(offset: 13),
    );
    final TextFormField nameField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-name-field')),
    );
    expect(nameField.controller!.text, '原商品名');
  });

  testWidgets('条码字段已有多个条码时扫码结果按逗号追加到对应行', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(
          rawValue: '6901234567892',
          format: BarcodeFormat.ean13,
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      '690001, 690002',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('packaging-form-add-button')),
    );
    await tester.pumpAndSettle();

    await tapScanAndEmit(tester);

    expect(barcodeText(tester, 0), '690001,690002,6901234567892');
    expect(barcodeText(tester, 1), isEmpty);
  });

  testWidgets('第二行扫码只写入第二行的条码字段', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(
          rawValue: '6901234567001',
          format: BarcodeFormat.ean13,
        ),
      ),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('packaging-form-add-button')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      '690001',
    );

    await tapScanAndEmit(tester, row: 1);

    expect(barcodeText(tester, 0), '690001');
    expect(barcodeText(tester, 1), '6901234567001');
  });

  testWidgets('扫码结果已在当前条码字段中时提示条码已存在且不重复追加', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(
          rawValue: '6901234567892',
          format: BarcodeFormat.ean13,
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      '6901234567892',
    );

    await tapScanAndEmit(tester);

    expect(barcodeText(tester, 0), '6901234567892');
    expect(find.textContaining('条码已存在'), findsOneWidget);
  });

  testWidgets('不支持的码制提示且不改字段', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(rawValue: '999', format: BarcodeFormat.unknown),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      '690001',
    );

    await tapScanAndEmit(tester);

    expect(barcodeText(tester, 0), '690001');
    expect(find.textContaining('不支持的条码格式'), findsOneWidget);
  });

  testWidgets('空白扫描结果忽略并提示', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(rawValue: '   ', format: BarcodeFormat.qrCode),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      '690001',
    );

    await tapScanAndEmit(tester);

    expect(barcodeText(tester, 0), '690001');
    expect(find.textContaining('扫描结果为空'), findsOneWidget);
  });

  testWidgets('取消扫码不改字段', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder:
          (BuildContext context, ValueChanged<BarcodeScanResult> onScan) =>
              const Text('扫描控件'),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      '690001',
    );

    await tester.tap(scanButtonInRow(0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('barcode-scan-cancel')));
    await tester.pumpAndSettle();

    expect(barcodeText(tester, 0), '690001');
  });

  testWidgets('手动输入与必填校验路径保持原样', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
    );

    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();
    expect(find.text('请输入商品名称'), findsOneWidget);
    expect(find.text('请输入包装形态名称'), findsOneWidget);
    expect(find.text('请输入初始售价'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      '690009',
    );
    expect(barcodeText(tester, 0), '690009');
  });

  testWidgets('已存在 SKU 扫码提示「SKU 已存在：<SKU>」并可取消保持原值', (
    WidgetTester tester,
  ) async {
    repository.createProduct(
      sku: 'SKU-1',
      name: '已有商品',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(rawValue: 'SKU-1', format: BarcodeFormat.ean13),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      'SKU-OLD',
    );

    await tapScanAndEmit(tester);

    expect(find.text('SKU 已存在：SKU-1'), findsOneWidget);
    expect(find.text('修改'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(barcodeText(tester, 0), 'SKU-OLD');
  });

  testWidgets('已存在 SKU 扫码点「修改」后写入该值', (WidgetTester tester) async {
    repository.createProduct(
      sku: 'SKU-1',
      name: '已有商品',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(rawValue: 'SKU-1', format: BarcodeFormat.ean13),
      ),
    );

    await tapScanAndEmit(tester);

    await tester.tap(find.text('修改'));
    await tester.pumpAndSettle();

    expect(barcodeText(tester, 0), 'SKU-1');
  });

  testWidgets('历史重复 SKU 提示「SKU 对应多个商品，请手工选择」且不改字段', (
    WidgetTester tester,
  ) async {
    repository.createProduct(
      sku: 'DUP-1',
      name: '重复商品 A',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(10),
    );
    _appendHistoricalDuplicate(store, 'DUP-1');
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(rawValue: 'DUP-1', format: BarcodeFormat.ean13),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      '原值',
    );

    await tapScanAndEmit(tester);

    expect(find.text('SKU 对应多个商品，请手工选择'), findsOneWidget);
    expect(barcodeText(tester, 0), '原值');
  });

  testWidgets('initialSku 预填到第一个包装形态条码字段后仍可扫码追加', (WidgetTester tester) async {
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      initialSku: '  6901234567001  ',
      barcodeScanBuilder: _resultBuilder(
        const BarcodeScanResult(
          rawValue: '6901234567899',
          format: BarcodeFormat.ean13,
        ),
      ),
    );

    expect(barcodeText(tester, 0), '6901234567001');

    await tapScanAndEmit(tester);

    expect(barcodeText(tester, 0), '6901234567001,6901234567899');
  });

  testWidgets('Windows hardwareScanner 能力下进入页面即绑定并启动扫码枪', (
    WidgetTester tester,
  ) async {
    final _FakePosHardware hardware = _FakePosHardware();
    addTearDown(hardware.fakeScanner.close);
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isWindows: true),
      hardware: hardware,
    );

    expect(hardware.fakeScanner.startCount, 1);
    expect(hardware.fakeScanner.isRunning, isTrue);
  });

  testWidgets('非 hardwareScanner 能力不绑定扫码枪', (WidgetTester tester) async {
    final _FakePosHardware hardware = _FakePosHardware();
    addTearDown(hardware.fakeScanner.close);
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
      hardware: hardware,
    );

    expect(hardware.fakeScanner.startCount, 0);
    expect(hardware.fakeScanner.isRunning, isFalse);
  });

  testWidgets('串口扫码不受焦点守卫影响：扫码态下 ScanEvent.code 写入条码字段', (
    WidgetTester tester,
  ) async {
    final _FakePosHardware hardware = _FakePosHardware();
    addTearDown(hardware.fakeScanner.close);
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isWindows: true),
      scannerMode: ScannerMode.serial,
      hardware: hardware,
    );

    await tester.tap(scanButtonInRow(0));
    await tester.pump();

    hardware.fakeScanner.emit('6901234567892');
    await tester.pump();
    await tester.pumpAndSettle();

    expect(barcodeText(tester, 0), '6901234567892');

    hardware.fakeScanner.emit('6901234567000');
    await tester.pump();
    expect(barcodeText(tester, 0), '6901234567892');
  });

  testWidgets('HID 焦点在条码字段时忽略全局事件，不重复回填', (WidgetTester tester) async {
    final _FakePosHardware hardware = _FakePosHardware();
    addTearDown(hardware.fakeScanner.close);
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isWindows: true),
      hardware: hardware,
    );

    await tester.tap(scanButtonInRow(0));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      '6901234567892',
    );

    hardware.fakeScanner.emit('6901234567892');
    await tester.pump();

    expect(barcodeText(tester, 0), '6901234567892');
  });

  testWidgets('扫码枪启动失败显示扫码枪不可用提示并可重试', (WidgetTester tester) async {
    final _FakePosHardware hardware = _FakePosHardware();
    hardware.fakeScanner.failuresRemaining = 1;
    addTearDown(hardware.fakeScanner.close);
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isWindows: true),
      hardware: hardware,
    );

    expect(find.textContaining('扫码枪不可用'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('product-scanner-retry')),
      findsOneWidget,
    );
    expect(hardware.fakeScanner.isRunning, isFalse);

    await tester.tap(
      find.byKey(const ValueKey<String>('product-scanner-retry')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('扫码枪不可用'), findsNothing);
    expect(hardware.fakeScanner.isRunning, isTrue);
    expect(hardware.fakeScanner.startCount, 2);
  });

  testWidgets('页面销毁时取消扫码订阅并停止扫码枪', (WidgetTester tester) async {
    final _FakePosHardware hardware = _FakePosHardware();
    addTearDown(hardware.fakeScanner.close);
    await pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isWindows: true),
      hardware: hardware,
    );
    expect(hardware.fakeScanner.isRunning, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    expect(hardware.fakeScanner.stopCount, greaterThanOrEqualTo(1));
    expect(hardware.fakeScanner.isRunning, isFalse);
  });
}
