// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/checkout_page.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';
import 'package:pos_app/features/shifts/shift_page.dart';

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

  Future<void> pumpCheckout(WidgetTester tester) async {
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
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: const MaterialApp(home: CheckoutPage()),
      ),
    );
    await tester.pumpAndSettle();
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

  testWidgets('收银页购物车有未结商品时关班被拦截并提示挂单或清空', (WidgetTester tester) async {
    productRepository.createProduct(
      sku: '6901234567890',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );
    await pumpCheckout(tester);
    await addBarcode(tester);

    await tester.tap(find.byKey(const ValueKey<String>('shift-close-button')));
    await tester.pumpAndSettle();

    expect(find.text('购物车还有 1 件未结商品，请先挂单或清空后再关班'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('shift-close-cash')),
      findsNothing,
    );
    expect(shiftRepository.currentOpenShift(), isNotNull);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('checkout-clear')));
    await tester.pumpAndSettle();
    expect(find.text('购物车为空'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('shift-close-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-close-cash')),
      '100',
    );
    await tester.tap(find.byKey(const ValueKey<String>('shift-close-submit')));
    await tester.pumpAndSettle();

    expect(find.text('已关班'), findsOneWidget);
    expect(shiftRepository.currentOpenShift(), isNull);
  });

  testWidgets('班次管理页购物车有未结商品时关班被拦截', (WidgetTester tester) async {
    shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );
    final draft = checkoutRepository.createDraft().copyWith(
      lines: <CheckoutLine>[
        const CheckoutLine(
          stockUnitId: 'p1',
          sku: 'SKU-1',
          name: '可口可乐',
          qty: 1,
          unitPrice: Money.cents(350),
        ),
      ],
    );
    checkoutRepository.saveDraft(draft);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => checkoutRepository,
          ),
          shiftRepositoryProvider.overrideWith(
            (Ref ref) async => shiftRepository,
          ),
        ],
        child: const MaterialApp(home: ShiftPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('shift-page-close')));
    await tester.pumpAndSettle();

    expect(find.text('购物车还有未结商品，请先挂单或清空后再关班'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('shift-close-cash')),
      findsNothing,
    );
    expect(shiftRepository.currentOpenShift(), isNotNull);
  });
}
