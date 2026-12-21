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

  tearDown(() => store.database.dispose());

  testWidgets('扫码按包装形态分行：行文案显示「中华·支」，不同形态不合并', (WidgetTester tester) async {
    final product = productRepository.createProductWithPackaging(
      name: '中华',
      forms: <PackagingFormDraft>[
        PackagingFormDraft(
          name: '条',
          initialPrice: Money.fromYuan(700),
          barcodes: const <String>['6901'],
        ),
        PackagingFormDraft(
          name: '盒',
          initialPrice: Money.fromYuan(70),
          barcodes: const <String>['6902'],
          parentIndex: 0,
          qty: 10,
        ),
        PackagingFormDraft(
          name: '支',
          initialPrice: Money.fromYuan(3.5),
          barcodes: const <String>['6903'],
          parentIndex: 1,
          qty: 20,
        ),
      ],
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

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-barcode-field')),
      '6903',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-barcode-add')),
    );
    await tester.pumpAndSettle();
    expect(find.text('中华·支'), findsOneWidget);
    expect(find.text('中华·盒'), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-barcode-field')),
      '6902',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-barcode-add')),
    );
    await tester.pumpAndSettle();
    expect(find.text('中华·支'), findsOneWidget);
    expect(find.text('中华·盒'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-barcode-field')),
      '6903',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-barcode-add')),
    );
    await tester.pumpAndSettle();
    expect(find.text('中华·支'), findsOneWidget);
    expect(find.text('中华·盒'), findsOneWidget);
    final qtyTexts = tester
        .widgetList<Text>(
          find.byKey(ValueKey<String>('checkout-qty-${product.productId}')),
        )
        .map((Text text) => text.data)
        .toList();
    expect(qtyTexts, containsAll(<String>['2', '1']));
  });
}
