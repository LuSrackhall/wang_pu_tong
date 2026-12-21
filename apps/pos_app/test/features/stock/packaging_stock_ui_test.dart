// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/stock/stock_detail_page.dart';
import 'package:pos_app/features/stock/stock_page.dart';

void main() {
  late SqliteEventStore store;
  late ProductRepository products;
  late StockRepository stock;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
    products = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
    stock = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
  });

  tearDown(() => store.database.dispose());

  ProductRecord createCigarette() {
    return products.createProductWithPackaging(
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
  }

  testWidgets('库存总览混合展示「8 条 8 盒 19 支」', (WidgetTester tester) async {
    final product = createCigarette();
    final tiao = products
        .packagingForms(product.productId)
        .firstWhere((f) => f.name == '条');
    stock.recordMovement(
      productId: product.productId,
      direction: StockDirection.inbound,
      qty: 10,
      formId: tiao.formId,
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
    for (final entry in <String, num>{'支': 1, '盒': 1, '条': 1}.entries) {
      final form = products
          .packagingForms(product.productId)
          .firstWhere((f) => f.name == entry.key);
      stock.recordMovement(
        productId: product.productId,
        direction: StockDirection.outbound,
        qty: entry.value,
        formId: form.formId,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: const MaterialApp(home: StockPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1779 支'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(
              ValueKey<String>('stock-breakdown-${product.productId}'),
            ),
          )
          .data,
      '8 条 8 盒 19 支',
    );
  });

  testWidgets('库存详情流水显示原录入「10 条 / 2000 支」', (WidgetTester tester) async {
    final product = createCigarette();
    final tiao = products
        .packagingForms(product.productId)
        .firstWhere((f) => f.name == '条');
    stock.recordMovement(
      productId: product.productId,
      direction: StockDirection.inbound,
      qty: 10,
      formId: tiao.formId,
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        ],
        child: MaterialApp(home: StockDetailPage(productId: product.productId)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('原录入：10 条 / 2000 支'), findsOneWidget);
  });
}
