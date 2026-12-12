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
        ],
        child: const MaterialApp(home: CheckoutPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  ProductRecord createProduct() {
    return productRepository.createProduct(
      sku: '6901234567890',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: 3.5,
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
    final product = createProduct();
    shiftRepository.openShift(operatorId: '店员', openingCash: 0);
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

    expect(find.text('改价成功'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('checkout-total')))
          .data,
      '¥6.00',
    );

    // 等待改价成功的 SnackBar 消失，避免遮挡底部结账按钮。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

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

    expect(find.text('管理授权码不正确，改价未生效'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('checkout-total')))
          .data,
      '¥3.50',
    );
  });
}
