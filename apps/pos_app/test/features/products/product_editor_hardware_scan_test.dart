import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_editor_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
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

class _HardwareHolder {
  _HardwareHolder(this.value);

  _FakePosHardware value;
}

final Provider<_HardwareHolder> _hardwareHolderProvider =
    Provider<_HardwareHolder>((Ref ref) => throw UnimplementedError());

Future<_FakePosHardware> _pumpEditor(
  WidgetTester tester, {
  ScannerMode scannerMode = ScannerMode.hidKeyboard,
  BarcodeScanPlatform platform = const BarcodeScanPlatform(isWindows: true),
  int scannerFailures = 0,
  _FakePosHardware? hardware,
  _HardwareHolder? hardwareHolder,
}) async {
  final SqliteEventStore store = SqliteEventStore(openInMemoryLedgerDatabase());
  addTearDown(store.database.dispose);
  final ProductRepository repository = ProductRepository(
    eventStore: store,
    projectionStore: SqliteProjectionStore(store),
    storeId: 'store-test',
    deviceId: 'device-test',
    clock: () => DateTime.utc(2026, 1, 2, 3, 4),
  );
  final _FakePosHardware hardwareValue =
      hardwareHolder?.value ?? hardware ?? _FakePosHardware();
  hardwareValue.fakeScanner.failuresRemaining = scannerFailures;

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        productRepositoryProvider.overrideWith((Ref ref) async => repository),
        barcodeScanPlatformProvider.overrideWithValue(platform),
        initialHardwareSettingsProvider.overrideWithValue(
          HardwareSettings(scannerMode: scannerMode),
        ),
        if (hardwareHolder == null)
          posHardwareProvider.overrideWithValue(hardwareValue)
        else ...[
          _hardwareHolderProvider.overrideWithValue(hardwareHolder),
          posHardwareProvider.overrideWith(
            (Ref ref) => ref.watch(_hardwareHolderProvider).value,
          ),
        ],
      ],
      child: const MaterialApp(home: ProductEditorPage()),
    ),
  );
  await tester.pumpAndSettle();
  return hardwareValue;
}

String _skuText(WidgetTester tester) {
  final TextFormField field = tester.widget<TextFormField>(
    find.byKey(const ValueKey<String>('product-sku-field')),
  );
  return field.controller!.text;
}

void main() {
  testWidgets('Windows hardwareScanner 能力下进入页面即绑定并启动扫码枪', (
    WidgetTester tester,
  ) async {
    final _FakePosHardware hardware = await _pumpEditor(tester);

    expect(hardware.fakeScanner.startCount, 1);
    expect(hardware.fakeScanner.isRunning, isTrue);
  });

  testWidgets('非 hardwareScanner 能力不绑定扫码枪', (WidgetTester tester) async {
    final _FakePosHardware hardware = await _pumpEditor(
      tester,
      platform: const BarcodeScanPlatform(isAndroid: true),
    );

    expect(hardware.fakeScanner.startCount, 0);
    expect(hardware.fakeScanner.isRunning, isFalse);
  });

  testWidgets('串口扫码不受焦点守卫影响：扫码态下 ScanEvent.code 回填 SKU', (
    WidgetTester tester,
  ) async {
    final _FakePosHardware hardware = await _pumpEditor(
      tester,
      scannerMode: ScannerMode.serial,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pump();

    hardware.fakeScanner.emit('6901234567892');
    await tester.pump();

    expect(_skuText(tester), '6901234567892');

    hardware.fakeScanner.emit('6901234567000');
    await tester.pump();
    expect(_skuText(tester), '6901234567892');
  });

  testWidgets('HID 焦点在 SKU 字段时忽略全局事件，不重复回填', (WidgetTester tester) async {
    final _FakePosHardware hardware = await _pumpEditor(tester);

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      '6901234567892',
    );

    hardware.fakeScanner.emit('6901234567892');
    await tester.pump();

    expect(_skuText(tester), '6901234567892');
  });

  testWidgets('HID 扫描态且 SKU 字段无焦点时由 ScanEvent.code 回填一次', (
    WidgetTester tester,
  ) async {
    final _FakePosHardware hardware = await _pumpEditor(tester);

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();

    hardware.fakeScanner.emit('6901234567892');
    await tester.pump();

    expect(_skuText(tester), '6901234567892');
    final TextFormField nameField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-name-field')),
    );
    expect(nameField.controller!.text, isEmpty);

    hardware.fakeScanner.emit('6901234567000');
    await tester.pump();
    expect(_skuText(tester), '6901234567892');
  });

  testWidgets('非当前路由时忽略扫码事件', (WidgetTester tester) async {
    final _FakePosHardware hardware = await _pumpEditor(tester);
    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-sku-scan-button')),
    );
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();

    final BuildContext context = tester.element(find.byType(ProductEditorPage));
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('其他页面')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    hardware.fakeScanner.emit('6901234567892');
    await tester.pump();
    expect(skuField.controller!.text, isEmpty);
  });

  testWidgets('posHardwareProvider 变化时停旧扫码器并启动新扫码器', (
    WidgetTester tester,
  ) async {
    final _FakePosHardware first = _FakePosHardware();
    final _FakePosHardware second = _FakePosHardware();
    final _HardwareHolder holder = _HardwareHolder(first);
    await _pumpEditor(tester, hardwareHolder: holder);
    expect(first.fakeScanner.isRunning, isTrue);

    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byType(ProductEditorPage)),
    );
    holder.value = second;
    container.invalidate(posHardwareProvider);
    await tester.pumpAndSettle();

    expect(first.fakeScanner.stopCount, greaterThanOrEqualTo(1));
    expect(first.fakeScanner.isRunning, isFalse);
    expect(second.fakeScanner.startCount, greaterThanOrEqualTo(1));
    expect(second.fakeScanner.isRunning, isTrue);
  });

  testWidgets('页面销毁时取消扫码订阅并停止扫码枪', (WidgetTester tester) async {
    final _FakePosHardware hardware = await _pumpEditor(tester);
    expect(hardware.fakeScanner.isRunning, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    expect(hardware.fakeScanner.stopCount, greaterThanOrEqualTo(1));
    expect(hardware.fakeScanner.isRunning, isFalse);
  });

  testWidgets('扫码枪启动失败显示扫码枪不可用提示并可重试', (WidgetTester tester) async {
    final _FakePosHardware hardware = await _pumpEditor(
      tester,
      scannerFailures: 1,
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
}
