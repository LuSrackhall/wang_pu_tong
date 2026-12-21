// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/products_page.dart';

void main() {
  late SqliteEventStore store;
  late ProductRepository repository;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    repository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
  });

  Future<void> pumpProductsPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
        ],
        child: const MaterialApp(home: ProductsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('商品建档 → 包装形态树 → 改价 → 改资料 → 停用完整流程', (WidgetTester tester) async {
    await pumpProductsPage(tester);
    expect(find.text('暂无商品'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('product-create-fab')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-category-field')),
      '饮料',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-name-0')),
      '瓶',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-price-0')),
      '3.5',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
      'SKU-001',
    );
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('可口可乐'), findsOneWidget);
    expect(find.text('在售'), findsOneWidget);
    expect(find.textContaining('单位'), findsNothing);

    final productId = repository.listProducts().single.productId;
    await tester.tap(find.byKey(ValueKey<String>('product-tile-$productId')));
    await tester.pumpAndSettle();

    expect(find.text('包装形态'), findsWidgets);
    expect(find.text('1 瓶'), findsOneWidget);

    final form = repository.productDetail(productId)!.forms.single;
    await tester.tap(
      find.byKey(
        ValueKey<String>('packaging-form-change-price-${form.formId}'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('price-change-price-field')),
      '4',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('price-change-operator-field')),
      '王五',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('price-change-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('¥3.50 → ¥4.00'), findsOneWidget);
    expect(find.textContaining('操作人：王五'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('product-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐 500ml',
    );
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();
    expect(find.text('可口可乐 500ml'), findsWidgets);

    await tester.tap(
      find.byKey(const ValueKey<String>('product-toggle-active')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('product-toggle-confirm')),
    );
    await tester.pumpAndSettle();
    expect(find.text('已停用'), findsOneWidget);
  });

  testWidgets('商品列表可按形态名 / 条码搜索', (WidgetTester tester) async {
    repository.createProductWithPackaging(
      name: '中华（烟）',
      forms: <PackagingFormDraft>[
        PackagingFormDraft(
          name: '条',
          initialPrice: Money.fromYuan(700),
          barcodes: <String>['690001'],
        ),
        PackagingFormDraft(
          name: '盒',
          initialPrice: Money.fromYuan(70),
          parentIndex: 0,
          qty: 10,
        ),
      ],
    );
    repository.createProductWithPackaging(
      name: '娃哈哈',
      forms: <PackagingFormDraft>[
        PackagingFormDraft(name: '瓶', initialPrice: Money.fromYuan(2)),
      ],
    );
    await pumpProductsPage(tester);
    expect(find.text('中华（烟）'), findsOneWidget);
    expect(find.text('娃哈哈'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-search-field')),
      '盒',
    );
    await tester.pumpAndSettle();
    expect(find.text('中华（烟）'), findsOneWidget);
    expect(find.text('娃哈哈'), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-search-field')),
      '690001',
    );
    await tester.pumpAndSettle();
    expect(find.text('中华（烟）'), findsOneWidget);
    expect(find.text('娃哈哈'), findsNothing);
  });
}
