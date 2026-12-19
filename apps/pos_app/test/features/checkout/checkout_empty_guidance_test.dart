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
import 'package:pos_app/features/products/products_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';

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

  testWidgets('新店空购物车展示新增商品与商品管理入口', (WidgetTester tester) async {
    await pumpCheckout(tester);

    expect(find.text('购物车为空'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('checkout-empty-create-product')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('checkout-empty-manage-products')),
      findsOneWidget,
    );
  });

  testWidgets('空购物车点「新增商品」直接打开空白建档表单', (WidgetTester tester) async {
    await pumpCheckout(tester);

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-empty-create-product')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ProductEditorPage), findsOneWidget);
    expect(find.text('新建商品'), findsOneWidget);
    final TextFormField skuField = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('product-sku-field')),
    );
    expect(skuField.controller!.text, isEmpty);
  });

  testWidgets('空购物车点「商品管理」进入商品页', (WidgetTester tester) async {
    await pumpCheckout(tester);

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-empty-manage-products')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ProductsPage), findsOneWidget);
    expect(find.text('暂无商品'), findsOneWidget);
  });

  testWidgets('空购物车建档保存后自动加入购物车', (WidgetTester tester) async {
    await pumpCheckout(tester);

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-empty-create-product')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      '6900000000010',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '首件商品',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '9.9',
    );
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    expect(find.byType(ProductEditorPage), findsNothing);
    expect(find.text('购物车为空'), findsNothing);
    expect(find.text('首件商品'), findsOneWidget);
    expect(find.text('已添加商品：首件商品'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('checkout-total')))
          .data,
      '¥9.90',
    );
  });
}
