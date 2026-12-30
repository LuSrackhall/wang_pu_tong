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

  Future<void> pumpEditor(
    WidgetTester tester, {
    StockUnitRecord? stockUnit,
    String? initialSku,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: MaterialApp(
          home: ProductEditorPage(stockUnit: stockUnit, initialSku: initialSku),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String fieldText(WidgetTester tester, String key) {
    final TextFormField field = tester.widget<TextFormField>(
      find.byKey(ValueKey<String>(key)),
    );
    return field.controller!.text;
  }

  testWidgets('initialSku 预填「SKU / 条码」字段（trim）且只预填该字段', (
    WidgetTester tester,
  ) async {
    await pumpEditor(tester, initialSku: '  6900000000012  ');

    expect(fieldText(tester, 'product-sku-field'), '6900000000012');
    expect(fieldText(tester, 'product-name-field'), isEmpty);
    expect(
      find.byKey(const ValueKey<String>('product-category-field')),
      findsNothing,
    );
    expect(fieldText(tester, 'product-unit-field'), '件');
    expect(fieldText(tester, 'product-price-field'), isEmpty);
    expect(find.text('新建商品'), findsOneWidget);
  });

  testWidgets('编辑模式不受 initialSku 影响，仍用商品自身 SKU', (WidgetTester tester) async {
    final StockUnitRecord product = repository.createProduct(
      sku: 'SKU-OLD',
      name: '已有商品',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );

    await pumpEditor(tester, stockUnit: product, initialSku: 'SKU-NEW');

    expect(fieldText(tester, 'product-sku-field'), 'SKU-OLD');
    expect(fieldText(tester, 'product-name-field'), '已有商品');
    expect(find.text('编辑商品'), findsOneWidget);
  });

  testWidgets('新建保存成功经 Navigator.pop 回传 StockUnitRecord', (
    WidgetTester tester,
  ) async {
    StockUnitRecord? popped;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (BuildContext context) => Center(
              child: TextButton(
                key: const ValueKey<String>('open-editor'),
                onPressed: () async {
                  popped = await Navigator.of(context).push<StockUnitRecord>(
                    MaterialPageRoute<StockUnitRecord>(
                      builder: (_) =>
                          const ProductEditorPage(initialSku: 'NEW-SKU'),
                    ),
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open-editor')));
    await tester.pumpAndSettle();

    expect(fieldText(tester, 'product-sku-field'), 'NEW-SKU');
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '新建商品',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '9.9',
    );
    await tester.tap(find.byKey(const ValueKey<String>('product-save-button')));
    await tester.pumpAndSettle();

    expect(popped, isNotNull);
    expect(popped!.barcode, 'NEW-SKU');
    expect(popped!.name, '新建商品');
    expect(popped!.priceCents, 990);
    expect(repository.listStockUnits(), hasLength(1));
  });

  testWidgets('新建取消返回 null 且不创建商品', (WidgetTester tester) async {
    StockUnitRecord? popped;
    bool returned = false;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (BuildContext context) => Center(
              child: TextButton(
                key: const ValueKey<String>('open-editor'),
                onPressed: () async {
                  popped = await Navigator.of(context).push<StockUnitRecord>(
                    MaterialPageRoute<StockUnitRecord>(
                      builder: (_) =>
                          const ProductEditorPage(initialSku: 'CANCEL-SKU'),
                    ),
                  );
                  returned = true;
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open-editor')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(returned, isTrue);
    expect(popped, isNull);
    expect(repository.listStockUnits(), isEmpty);
  });

  testWidgets('编辑保存分支返回 null', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final StockUnitRecord product = repository.createProduct(
      sku: 'SKU-OLD',
      name: '已有商品',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    StockUnitRecord? popped;
    bool returned = false;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (BuildContext context) => Center(
              child: TextButton(
                key: const ValueKey<String>('open-editor'),
                onPressed: () async {
                  popped = await Navigator.of(context).push<StockUnitRecord>(
                    MaterialPageRoute<StockUnitRecord>(
                      builder: (_) => ProductEditorPage(stockUnit: product),
                    ),
                  );
                  returned = true;
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open-editor')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '已有商品改名',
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

    expect(returned, isTrue);
    expect(popped, isNull);
    expect(repository.listStockUnits().single.name, '已有商品改名');
  });
}
