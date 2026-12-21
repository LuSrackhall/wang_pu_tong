import 'dart:async';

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
import 'package:pos_app/features/checkout/domain/receipt.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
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
}

class _FakePrinter implements PosReceiptPrinter {
  final List<ReceiptDocument> receipts = <ReceiptDocument>[];

  @override
  Future<void> printReceipt(ReceiptDocument document) async {
    receipts.add(document);
  }

  @override
  Future<void> printTestPage() async {}
}

class _FakeCashDrawer implements CashDrawer {
  int opens = 0;

  @override
  Future<void> open() async => opens += 1;
}

class _FakeCustomerDisplay implements CustomerDisplay {
  @override
  Future<void> clear() async {}

  @override
  Future<void> showLines(List<String> lines) async {}
}

class _FakePosHardware implements PosHardware {
  final _FakeScanner fakeScanner = _FakeScanner();
  final _FakePrinter fakePrinter = _FakePrinter();
  final _FakeCashDrawer fakeDrawer = _FakeCashDrawer();
  final _FakeCustomerDisplay fakeDisplay = _FakeCustomerDisplay();

  @override
  bool get isSupported => true;

  @override
  BarcodeScanner get scanner => fakeScanner;

  @override
  PosReceiptPrinter get printer => fakePrinter;

  @override
  CashDrawer get cashDrawer => fakeDrawer;

  @override
  CustomerDisplay get customerDisplay => fakeDisplay;

  @override
  Future<void> dispose() async {}
}

DateTime _fixedClock() => DateTime.utc(2026, 2, 3, 10, 30);

class _HardwareHolder {
  _HardwareHolder(this.value);

  _FakePosHardware value;
}

final Provider<_HardwareHolder> _hardwareHolderProvider =
    Provider<_HardwareHolder>((Ref ref) => throw UnimplementedError());

Future<_FakePosHardware> _pumpCheckoutPage(
  WidgetTester tester, {
  HardwareSettings settings = const HardwareSettings(),
  int scannerFailures = 0,
  _FakePosHardware? existingHardware,
  _HardwareHolder? hardwareHolder,
}) async {
  final SqliteEventStore store = SqliteEventStore(openInMemoryLedgerDatabase());
  addTearDown(store.database.dispose);
  final ProductRepository productRepository = ProductRepository(
    eventStore: store,
    projectionStore: SqliteProjectionStore(store),
    storeId: 'store-test',
    deviceId: 'device-test',
    clock: _fixedClock,
  );
  final CheckoutRepository checkoutRepository = CheckoutRepository(
    eventStore: store,
    localStore: CheckoutLocalStore(store.database),
    productRepository: productRepository,
    permissions: CheckoutPermissions(store),
    storeId: 'store-test',
    deviceId: 'device-test',
    clock: _fixedClock,
  );
  final ShiftRepository shiftRepository = ShiftRepository(
    eventStore: store,
    projectionStore: SqliteProjectionStore(store),
    storeId: 'store-test',
    deviceId: 'device-test',
    clock: _fixedClock,
  );
  shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));
  productRepository.createProduct(
    sku: '6901234567890',
    name: '可口可乐',
    category: '饮料',
    unit: '瓶',
    initialPrice: Money.fromYuan(3.5),
    initialStock: 1,
  );
  final _FakePosHardware hardware =
      hardwareHolder?.value ?? existingHardware ?? _FakePosHardware();
  hardware.fakeScanner.failuresRemaining = scannerFailures;

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        checkoutRepositoryProvider.overrideWith(
          (Ref ref) async => checkoutRepository,
        ),
        shiftRepositoryProvider.overrideWith(
          (Ref ref) async => shiftRepository,
        ),
        if (hardwareHolder == null)
          posHardwareProvider.overrideWithValue(hardware)
        else ...[
          _hardwareHolderProvider.overrideWithValue(hardwareHolder),
          posHardwareProvider.overrideWith(
            (Ref ref) => ref.watch(_hardwareHolderProvider).value,
          ),
        ],
        initialHardwareSettingsProvider.overrideWithValue(settings),
      ],
      child: const MaterialApp(home: CheckoutPage()),
    ),
  );
  await tester.pumpAndSettle();
  return hardware;
}

void main() {
  testWidgets('现金结账后自动打印小票并打开钱箱', (WidgetTester tester) async {
    final _FakePosHardware hardware = await _pumpCheckoutPage(
      tester,
      settings: const HardwareSettings(printerName: 'XP-58'),
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-barcode-field')),
      '6901234567890',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-barcode-add')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('checkout-pay')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-payment-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('结账成功'), findsOneWidget);
    expect(hardware.fakePrinter.receipts, hasLength(1));
    expect(hardware.fakePrinter.receipts.single.total, Money.fromYuan(3.5));
    expect(hardware.fakeDrawer.opens, 1);
  });

  testWidgets('串口扫码启动失败显示提示并可重试', (WidgetTester tester) async {
    final _FakePosHardware hardware = await _pumpCheckoutPage(
      tester,
      scannerFailures: 1,
    );

    expect(find.textContaining('扫码枪不可用'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('checkout-scanner-retry')),
      findsOneWidget,
    );
    expect(hardware.fakeScanner.isRunning, isFalse);

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-scanner-retry')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('扫码枪不可用'), findsNothing);
    expect(hardware.fakeScanner.isRunning, isTrue);
    expect(hardware.fakeScanner.startCount, 2);
  });

  testWidgets('页面销毁与重新进入时停止并重启扫码硬件', (WidgetTester tester) async {
    final _FakePosHardware first = _FakePosHardware();
    await _pumpCheckoutPage(tester, existingHardware: first);
    expect(first.fakeScanner.startCount, greaterThanOrEqualTo(1));
    expect(first.fakeScanner.isRunning, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(first.fakeScanner.stopCount, greaterThanOrEqualTo(1));
    expect(first.fakeScanner.isRunning, isFalse);

    await _pumpCheckoutPage(tester, existingHardware: first);
    expect(first.fakeScanner.startCount, greaterThanOrEqualTo(2));
    expect(first.fakeScanner.isRunning, isTrue);
  });

  testWidgets('切换 posHardwareProvider 时停止旧扫码器并启动新扫码器', (
    WidgetTester tester,
  ) async {
    final _FakePosHardware first = _FakePosHardware();
    final _FakePosHardware second = _FakePosHardware();
    final _HardwareHolder holder = _HardwareHolder(first);
    await _pumpCheckoutPage(tester, hardwareHolder: holder);
    expect(first.fakeScanner.isRunning, isTrue);

    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byType(CheckoutPage)),
    );
    holder.value = second;
    container.invalidate(posHardwareProvider);
    await tester.pumpAndSettle();

    expect(first.fakeScanner.stopCount, greaterThanOrEqualTo(1));
    expect(first.fakeScanner.isRunning, isFalse);
    expect(second.fakeScanner.startCount, greaterThanOrEqualTo(1));
    expect(second.fakeScanner.isRunning, isTrue);
  });
}
