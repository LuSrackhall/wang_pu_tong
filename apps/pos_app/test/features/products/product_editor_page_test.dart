// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_editor_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';

DateTime _fixedClock() => DateTime.utc(2026, 1, 2, 3, 4);

void main() {
  late SqliteEventStore store;
  late ProductRepository repository;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    store.setMeta('device_id', 'device-test');
    repository = ProductRepository(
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

  Future<void> pumpEditor(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: const MaterialApp(home: ProductEditorPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('新建商品默认只显示四字段，其余字段收在高级选项（可选）折叠', (WidgetTester tester) async {
    await pumpEditor(tester);

    expect(
      find.byKey(const ValueKey<String>('product-name-field')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('product-sku-field')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('product-unit-field')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('product-price-field')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('product-category-field')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('product-initial-stock-field')),
      findsNothing,
    );

    expect(
      find.byKey(const ValueKey<String>('product-advanced-options')),
      findsOneWidget,
    );
    expect(find.text('高级选项（可选）'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('product-add-spec-entry')),
      findsOneWidget,
    );
    expect(find.text('添加规格（可选）'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('product-add-spec-barcode-0')),
      findsNothing,
    );
    expect(find.textContaining('库存单位'), findsNothing);
    expect(find.text('SKU / 条码'), findsNothing);
    expect(find.text('初始售价'), findsNothing);
    expect(find.text('条码'), findsOneWidget);
    expect(find.text('售价'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('product-advanced-options')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('product-category-field')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('product-initial-stock-field')),
      findsOneWidget,
    );
  });

  testWidgets('条码、单位与售价为必填校验', (WidgetTester tester) async {
    await pumpEditor(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      '',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-unit-field')),
      '',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '',
    );
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('请输入条码'), findsOneWidget);
    expect(find.text('请输入单位'), findsOneWidget);
    expect(find.text('请输入售价'), findsOneWidget);
    expect(repository.listProducts(), isEmpty);
  });

  testWidgets('保存普通商品自动建同条码同单位库存单位（价格=售价）', (WidgetTester tester) async {
    await pumpEditor(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      '6900000000012',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-unit-field')),
      '瓶',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '3.5',
    );
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    final ProductRecord product = repository.listProducts().single;
    final StockUnitRecord stockUnit = repository
        .listStockUnits()
        .where((StockUnitRecord unit) => unit.productId == product.productId)
        .single;
    expect(stockUnit.productId, product.productId);
    expect(stockUnit.barcode, '6900000000012');
    expect(stockUnit.unit, '瓶');
    expect(stockUnit.priceCents, 350);
    expect(
      store.eventsForDevice('device-test').map((event) => event.type),
      <String>['product.created', 'stock.unit.created'],
    );
  });

  testWidgets('高级选项折叠可填写分类与初始库存并保存', (WidgetTester tester) async {
    await pumpEditor(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      '6900000000012',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '3.5',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('product-advanced-options')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-category-field')),
      '饮料',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-initial-stock-field')),
      '12',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    final ProductRecord product = repository.listProducts().single;
    expect(product.category, '饮料');
    final StockUnitRecord stockUnit = repository
        .listStockUnits()
        .where((StockUnitRecord unit) => unit.productId == product.productId)
        .single;
    expect(repository.stockForStockUnit(stockUnit.stockUnitId), 12);
  });

  testWidgets('添加规格（可选）入口默认收起，展开后可增删多行规格', (WidgetTester tester) async {
    await pumpEditor(tester);

    final Finder entry = find.byKey(
      const ValueKey<String>('product-add-spec-entry'),
    );
    expect(entry, findsOneWidget);
    expect(find.text('添加规格（可选）'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('product-add-spec-barcode-0')),
      findsNothing,
    );

    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('product-add-spec-barcode-0')),
      findsNothing,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-add-spec-add-button')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('product-add-spec-barcode-0')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-add-spec-add-button')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('product-add-spec-barcode-1')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-add-spec-remove-1')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('product-add-spec-barcode-1')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('product-add-spec-barcode-0')),
      findsOneWidget,
    );
  });

  testWidgets('展开添加两行规格并保存，同商品多规格各带条码、单位与售价', (WidgetTester tester) async {
    await pumpEditor(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      '6900000000012',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-unit-field')),
      '瓶',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '3.5',
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('product-add-spec-entry')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('product-add-spec-add-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('product-add-spec-add-button')),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-add-spec-barcode-0')),
      '6900000000030',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-add-spec-unit-0')),
      '箱',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-add-spec-price-0')),
      '35',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-add-spec-barcode-1')),
      '6900000000031',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-add-spec-unit-1')),
      '提',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-add-spec-price-1')),
      '12.5',
    );

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('product-save-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    final ProductRecord product = repository.listProducts().single;
    final List<StockUnitRecord> units = repository
        .listStockUnits()
        .where((StockUnitRecord unit) => unit.productId == product.productId)
        .toList();
    expect(units.length, 3);
    final StockUnitRecord box = units.singleWhere(
      (StockUnitRecord unit) => unit.barcode == '6900000000030',
    );
    expect(box.unit, '箱');
    expect(box.priceCents, 3500);
    final StockUnitRecord bundle = units.singleWhere(
      (StockUnitRecord unit) => unit.barcode == '6900000000031',
    );
    expect(bundle.unit, '提');
    expect(bundle.priceCents, 1250);
    expect(
      store.eventsForDevice('device-test').map((event) => event.type),
      <String>[
        'product.created',
        'stock.unit.created',
        'stock.unit.created',
        'stock.unit.created',
      ],
    );
  });
}
