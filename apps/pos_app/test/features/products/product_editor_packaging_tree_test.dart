// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_editor_page.dart';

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

  Future<void> pumpEditor(WidgetTester tester, {String? initialSku}) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
        ],
        child: MaterialApp(home: ProductEditorPage(initialSku: initialSku)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> enterField(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.byKey(ValueKey<String>(key)), text);
  }

  Future<void> selectParent(
    WidgetTester tester,
    int index,
    String parentName,
  ) async {
    await tester.tap(
      find.byKey(ValueKey<String>('packaging-form-parent-$index')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(parentName).last);
    await tester.pumpAndSettle();
  }

  testWidgets('新建商品：包装形态树 条→盒→支 自动算 1 条 = 10 盒 = 200 支', (
    WidgetTester tester,
  ) async {
    await pumpEditor(tester);
    await enterField(tester, 'product-name-field', '中华（烟）');
    await enterField(tester, 'product-category-field', '烟');

    await enterField(tester, 'packaging-form-name-0', '条');
    await enterField(tester, 'packaging-form-price-0', '700');
    await enterField(tester, 'packaging-form-barcode-0', '690001');

    await tester.tap(
      find.byKey(const ValueKey<String>('packaging-form-add-button')),
    );
    await tester.pumpAndSettle();
    await enterField(tester, 'packaging-form-name-1', '盒');
    await enterField(tester, 'packaging-form-price-1', '70');
    await enterField(tester, 'packaging-form-barcode-1', '690002');
    await selectParent(tester, 1, '条');
    await enterField(tester, 'packaging-form-qty-1', '10');

    await tester.tap(
      find.byKey(const ValueKey<String>('packaging-form-add-button')),
    );
    await tester.pumpAndSettle();
    await enterField(tester, 'packaging-form-name-2', '支');
    await enterField(tester, 'packaging-form-price-2', '3.5');
    await enterField(tester, 'packaging-form-barcode-2', '690003');
    await selectParent(tester, 2, '盒');
    await enterField(tester, 'packaging-form-qty-2', '20');
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('packaging-tree-summary')),
      findsOneWidget,
    );
    expect(find.text('1 条 = 10 盒 = 200 支'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    final product = repository.listProducts().single;
    expect(product.name, '中华（烟）');
    final detail = repository.productDetail(product.productId)!;
    expect(detail.forms.map((form) => form.name).toSet(), {'条', '盒', '支'});
    expect(detail.edges, hasLength(2));
    PackagingFormRecord named(String n) =>
        detail.forms.firstWhere((form) => form.name == n);
    expect(repository.leafQtyOf(named('条').formId), 200);
    expect(repository.leafQtyOf(named('盒').formId), 20);
    expect(repository.leafQtyOf(named('支').formId), 1);
    expect(detail.bindings, hasLength(3));

    final types = store
        .eventsForDevice('device-test')
        .map((e) => e.type)
        .toList();
    expect(types.where((t) => t == 'packaging.form.created'), hasLength(3));
    expect(types.where((t) => t == 'packaging.edge.created'), hasLength(2));
    expect(types.where((t) => t == 'barcode.binding.created'), hasLength(3));
  });

  testWidgets('新建商品表单校验必填项且不写事件', (WidgetTester tester) async {
    await pumpEditor(tester);
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('请输入商品名称'), findsOneWidget);
    expect(find.text('请输入包装形态名称'), findsOneWidget);
    expect(find.text('请输入初始售价'), findsOneWidget);
    expect(store.count(), 0);
  });

  testWidgets('编辑页无「单位」字样，包装形态树通过管理页维护', (WidgetTester tester) async {
    final product = repository.createProductWithPackaging(
      name: '娃哈哈',
      forms: <PackagingFormDraft>[
        PackagingFormDraft(name: '瓶', initialPrice: Money.zero),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
        ],
        child: MaterialApp(home: ProductEditorPage(product: product)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('单位'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('packaging-tree-manage')),
      findsOneWidget,
    );
  });

  testWidgets('initialSku 预填到第一个包装形态的条码字段', (WidgetTester tester) async {
    await pumpEditor(tester, initialSku: ' 6900000000012 ');
    final TextFormField field = tester.widget<TextFormField>(
      find.byKey(const ValueKey<String>('packaging-form-barcode-0')),
    );
    expect(field.controller!.text, '6900000000012');
  });

  testWidgets('新建带初始库存按叶件数计入库存', (WidgetTester tester) async {
    await pumpEditor(tester);
    await enterField(tester, 'product-name-field', '可乐');
    await enterField(tester, 'packaging-form-name-0', '瓶');
    await enterField(tester, 'packaging-form-price-0', '3.5');
    await enterField(tester, 'product-initial-stock-field', '12');
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    final product = repository.listProducts().single;
    expect(repository.stockForProduct(product.productId), 12);
  });
}
