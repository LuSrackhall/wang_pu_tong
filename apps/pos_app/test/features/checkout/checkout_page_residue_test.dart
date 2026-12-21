// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/app.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_editor_page.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';

DateTime _fixedClock() => DateTime.utc(2026, 2, 3, 10, 30);

void main() {
  late SqliteEventStore store;
  late ProductRepository productRepository;
  late CheckoutRepository checkoutRepository;
  late ShiftRepository shiftRepository;
  late StockRepository stockRepository;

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
    stockRepository = StockRepository(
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

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith(
            (Ref ref) async => productRepository,
          ),
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => checkoutRepository,
          ),
          shiftRepositoryProvider.overrideWith(
            (Ref ref) async => shiftRepository,
          ),
          stockRepositoryProvider.overrideWith(
            (Ref ref) async => stockRepository,
          ),
        ],
        child: const WangPuTongApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> addBarcode(WidgetTester tester, String code) async {
    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-barcode-field')),
      code,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-barcode-add')),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapNav(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey<String>(key)).first);
    await tester.pumpAndSettle();
  }

  testWidgets('切到其他 Tab 再回到收银页不显示上次的收款成功横幅', (WidgetTester tester) async {
    productRepository.createProduct(
      sku: '6901234567890',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));
    await pumpApp(tester);

    await addBarcode(tester, '6901234567890');
    await tester.tap(find.byKey(const ValueKey<String>('checkout-pay')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-payment-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('checkout-success-panel')),
      findsOneWidget,
    );

    await tapNav(tester, 'nav-inventory');
    await tapNav(tester, 'nav-checkout');

    expect(
      find.byKey(const ValueKey<String>('checkout-success-panel')),
      findsNothing,
    );
    expect(find.text('收款成功'), findsNothing);
  });

  testWidgets('快捷添加商品后按返回放弃建档时清空未匹配条码', (WidgetTester tester) async {
    await pumpApp(tester);

    await addBarcode(tester, '1234567890123');
    expect(find.text('未找到条码 1234567890123 对应的商品'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-quick-add-action')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ProductEditorPage), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(ProductEditorPage), findsNothing);
    expect(productRepository.listProducts(), isEmpty);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('checkout-barcode-field')),
          )
          .controller!
          .text,
      isEmpty,
    );
  });

  testWidgets('快捷添加保存成功返回收银后输入框不残留条码', (WidgetTester tester) async {
    await pumpApp(tester);

    await addBarcode(tester, '6900000000123');
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-quick-add-action')),
    );
    await tester.pumpAndSettle();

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

    expect(find.text('已添加商品：新商品'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('checkout-barcode-field')),
          )
          .controller!
          .text,
      isEmpty,
    );
  });
}
