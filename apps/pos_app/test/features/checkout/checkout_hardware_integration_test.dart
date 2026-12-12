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

  @override
  bool get isRunning => running;

  @override
  Stream<ScanEvent> get scans => _controller.stream;

  @override
  Future<void> start() async => running = true;

  @override
  Future<void> stop() async => running = false;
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

void main() {
  testWidgets('现金结账后自动打印小票并打开钱箱', (WidgetTester tester) async {
    final SqliteEventStore store = SqliteEventStore(
      openInMemoryLedgerDatabase(),
    );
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
    shiftRepository.openShift(operatorId: '店员', openingCash: 0);
    productRepository.createProduct(
      sku: '6901234567890',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: 3.5,
    );
    final _FakePosHardware hardware = _FakePosHardware();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => checkoutRepository,
          ),
          shiftRepositoryProvider.overrideWith(
            (Ref ref) async => shiftRepository,
          ),
          posHardwareProvider.overrideWithValue(hardware),
          initialHardwareSettingsProvider.overrideWithValue(
            const HardwareSettings(printerName: 'XP-58'),
          ),
        ],
        child: const MaterialApp(home: CheckoutPage()),
      ),
    );
    await tester.pumpAndSettle();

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
    expect(hardware.fakePrinter.receipts.single.total, 3.5);
    expect(hardware.fakeDrawer.opens, 1);
  });
}
