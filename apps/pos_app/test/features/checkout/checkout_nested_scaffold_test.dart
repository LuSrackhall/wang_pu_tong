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
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';

DateTime _fixedClock() => DateTime.utc(2026, 2, 3, 10, 30);

void main() {
  testWidgets('#25 回归：AppShell 嵌套 Scaffold 下 SnackBar 不遮挡结账按钮', (
    WidgetTester tester,
  ) async {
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
    productRepository.createProduct(
      sku: '6901234567890',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
      initialStock: 1,
    );
    shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));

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
        child: MaterialApp(
          home: Scaffold(
            body: const CheckoutPage(),
            bottomNavigationBar: NavigationBar(
              selectedIndex: 0,
              onDestinationSelected: (_) {},
              destinations: const <NavigationDestination>[
                NavigationDestination(
                  icon: Icon(Icons.point_of_sale),
                  label: '收银',
                ),
                NavigationDestination(
                  icon: Icon(Icons.inventory_2),
                  label: '商品',
                ),
              ],
            ),
          ),
        ),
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

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-barcode-field')),
      '555569050077',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-barcode-add')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('未找到条码'), findsOneWidget);
    final Rect snackRect = tester.getRect(find.byType(SnackBar));
    final Rect payRect = tester.getRect(
      find.byKey(const ValueKey<String>('checkout-pay')),
    );
    expect(snackRect.overlaps(payRect), isFalse);

    await tester.tap(find.byKey(const ValueKey<String>('checkout-pay')));
    await tester.pumpAndSettle();
    expect(find.text('结账收款'), findsOneWidget);
  });
}
