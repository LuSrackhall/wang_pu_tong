// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/checkout_page.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/returns/data/returns_repository.dart';
import 'package:pos_app/features/returns/data/returns_repository_provider.dart';
import 'package:pos_app/features/returns/returns_page.dart';

class _Harness {
  _Harness() : store = SqliteEventStore(openInMemoryLedgerDatabase()) {
    store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
    var current = DateTime.utc(2026, 3, 4, 9, 30);
    DateTime clock() {
      final value = current;
      current = current.add(const Duration(minutes: 1));
      return value;
    }

    products = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: clock,
    );
    checkout = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: products,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: clock,
    );
    returns = ReturnsRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: clock,
    );
  }

  final SqliteEventStore store;
  late final ProductRepository products;
  late final CheckoutRepository checkout;
  late final ReturnsRepository returns;

  ProductRecord createProduct() {
    return products.createProduct(
      sku: '690000000001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(10),
      initialStock: 100,
    );
  }

  StockUnitRecord stockUnitFor(ProductRecord product) => products
      .listStockUnits()
      .where((StockUnitRecord unit) => unit.productId == product.productId)
      .single;

  CommitSaleResult sell(ProductRecord product, {num qty = 2}) {
    final CartDraft draft = checkout.createDraft();
    final CartDraft populated = draft.copyWith(
      lines: <CheckoutLine>[
        CheckoutLine(
          productId: product.productId,
          stockUnitId: stockUnitFor(product).stockUnitId,
          sku: product.sku,
          name: product.name,
          qty: qty,
          unitPrice: product.currentPrice,
        ),
      ],
    );
    checkout.saveDraft(populated);
    return checkout.commitSale(
      draft: populated,
      operatorId: '店员',
      payments: <CheckoutPayment>[
        CheckoutPayment(method: PaymentMethods.cash, amount: populated.total),
      ],

      shiftId: 'shift-test',
    );
  }
}

void main() {
  late _Harness harness;

  setUp(() {
    harness = _Harness();
  });

  tearDown(() {
    harness.store.database.dispose();
  });

  Future<void> pumpReturns(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          returnsRepositoryProvider.overrideWith(
            (Ref ref) async => harness.returns,
          ),
        ],
        child: const MaterialApp(home: ReturnsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openReturnForm(WidgetTester tester, String saleId) async {
    await pumpReturns(tester);
    await tester.tap(find.byKey(ValueKey<String>('returns-sale-tile-$saleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('return-start-button')));
    await tester.pumpAndSettle();
  }

  testWidgets('收银页可进入退货与冲正页', (WidgetTester tester) async {
    final product = harness.createProduct();
    final sale = harness.sell(product);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => harness.store),
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => harness.checkout,
          ),
          returnsRepositoryProvider.overrideWith(
            (Ref ref) async => harness.returns,
          ),
        ],
        child: const MaterialApp(home: CheckoutPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('checkout-returns')));
    await tester.pumpAndSettle();

    expect(find.text('退货与冲正'), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('returns-sale-tile-${sale.saleId}')),
      findsOneWidget,
    );
  });

  testWidgets('退货列表展示原单状态并可进入详情', (WidgetTester tester) async {
    final product = harness.createProduct();
    final sale = harness.sell(product);

    await pumpReturns(tester);

    expect(find.text('可口可乐 等 1 项'), findsOneWidget);
    expect(find.text('可退货'), findsOneWidget);

    await tester.tap(
      find.byKey(ValueKey<String>('returns-sale-tile-${sale.saleId}')),
    );
    await tester.pumpAndSettle();

    expect(find.text('原单商品'), findsOneWidget);
    expect(find.text('发起退货'), findsOneWidget);
    expect(find.text('作废收银单'), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('return-detail-line-${product.productId}')),
      findsOneWidget,
    );
  });

  testWidgets('按原单部分退货生成退货记录并更新状态', (WidgetTester tester) async {
    final product = harness.createProduct();
    final sale = harness.sell(product, qty: 2);

    await pumpReturns(tester);
    await tester.tap(
      find.byKey(ValueKey<String>('returns-sale-tile-${sale.saleId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('return-start-button')));
    await tester.pumpAndSettle();

    final qtyField = find.byKey(
      ValueKey<String>(
        'return-qty-field-'
        '${harness.returns.saleView(sale.saleId)!.lines.single.lineId}',
      ),
    );
    expect(tester.widget<TextField>(qtyField).controller!.text, '2');
    await tester.enterText(qtyField, '1');
    await tester.enterText(
      find.byKey(const ValueKey<String>('return-authorized-by-field')),
      '店长',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('return-pin-field')),
      '8888',
    );
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('return-reason-field')),
      '客户退货',
    );
    await tester.tap(find.byKey(const ValueKey<String>('return-submit')));
    await tester.pumpAndSettle();

    expect(find.textContaining('退货成功'), findsOneWidget);
    expect(find.text('部分退货'), findsOneWidget);
    expect(find.text('退货记录'), findsOneWidget);
    expect(find.textContaining('可退 1'), findsOneWidget);

    final returnEvents = harness.store
        .eventsForDevice('device-test')
        .where((event) => event.type == 'return.committed')
        .toList();
    expect(returnEvents, hasLength(1));
    expect(returnEvents.single.payload['reason'], '客户退货');
  });

  testWidgets('作废收银单生成冲正事件并更新状态', (WidgetTester tester) async {
    final product = harness.createProduct();
    final sale = harness.sell(product);

    await pumpReturns(tester);
    await tester.tap(
      find.byKey(ValueKey<String>('returns-sale-tile-${sale.saleId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('return-void-button')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('void-reason-field')),
      '收银员误操作',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('void-authorized-by-field')),
      '店长',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('void-pin-field')),
      '8888',
    );
    await tester.tap(find.byKey(const ValueKey<String>('void-confirm')));
    await tester.pumpAndSettle();

    expect(find.textContaining('收银单已作废'), findsOneWidget);
    expect(find.text('已作废（冲正）'), findsOneWidget);
    expect(find.text('已作废'), findsOneWidget);

    final voidEvents = harness.store
        .eventsForDevice('device-test')
        .where((event) => event.type == 'sale.voided')
        .toList();
    expect(voidEvents, hasLength(1));
    expect(voidEvents.single.payload['reason'], '收银员误操作');
  });

  testWidgets('退货表单默认展示管理授权区及管理授权提示', (WidgetTester tester) async {
    final product = harness.createProduct();
    final sale = harness.sell(product, qty: 2);

    await openReturnForm(tester, sale.saleId);

    expect(
      find.byKey(const ValueKey<String>('return-auth-section')),
      findsOneWidget,
    );
    expect(find.text('管理授权'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('return-auth-hint')),
      findsOneWidget,
    );
    expect(find.text('此操作需管理授权'), findsOneWidget);
    expect(
      find
          .byKey(const ValueKey<String>('return-authorized-by-field'))
          .hitTestable(),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('return-pin-field')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('点击去填写滚回管理授权区', (WidgetTester tester) async {
    final product = harness.createProduct();
    final sale = harness.sell(product, qty: 2);

    await openReturnForm(tester, sale.saleId);
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(
      find
          .byKey(const ValueKey<String>('return-authorized-by-field'))
          .hitTestable(),
      findsNothing,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('return-auth-hint-action')),
    );
    await tester.pumpAndSettle();
    expect(
      find
          .byKey(const ValueKey<String>('return-authorized-by-field'))
          .hitTestable(),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('return-pin-field')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('未填管理授权直接确认时提示此操作需管理授权', (WidgetTester tester) async {
    final product = harness.createProduct();
    final sale = harness.sell(product, qty: 2);

    await openReturnForm(tester, sale.saleId);
    await tester.tap(find.byKey(const ValueKey<String>('return-submit')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('return-form-error')),
      findsOneWidget,
    );
    expect(find.text('此操作需管理授权：请填写授权人与管理授权码'), findsWidgets);
    expect(find.text('管理授权码不正确，操作未生效'), findsNothing);
    expect(
      harness.store
          .eventsForDevice('device-test')
          .where((event) => event.type == 'return.committed'),
      isEmpty,
    );
  });
}
