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
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/stock/stock_unit_page.dart';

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
      find.byKey(const ValueKey<String>('product-join-group-entry')),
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
      <String>['stock.unit.created'],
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

  testWidgets('添加规格（可选）入口默认收起，展开后只读展示已有规格', (WidgetTester tester) async {
    await pumpEditor(tester);

    final Finder entry = find.byKey(
      const ValueKey<String>('product-join-group-entry'),
    );
    expect(entry, findsOneWidget);
    expect(find.text('添加规格（可选）'), findsOneWidget);
    expect(find.text('加入同款组（可选）'), findsNothing);
    expect(find.text('添加一行规格'), findsNothing);

    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('暂无可选规格'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('product-add-spec-barcode-0')),
      findsNothing,
    );
  });

  testWidgets('从已有规格列表点选添加，不重复录入条码/单位/售价', (WidgetTester tester) async {
    final existing = repository.createProduct(
      sku: '6900000000012',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );

    await pumpEditor(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('product-name-field')),
      '可口可乐箱装',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-sku-field')),
      '6900000000099',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-unit-field')),
      '箱',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('product-price-field')),
      '35',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('product-join-group-entry')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(
        ValueKey<String>('product-join-group-${existing.stockUnitId}'),
      ),
      findsOneWidget,
    );
    expect(find.text('条码 6900000000012 · 瓶 · 售价 ¥3.50'), findsOneWidget);
    expect(find.text('从已有规格中点选添加，无需重复录入条码/单位/售价'), findsOneWidget);
    expect(find.text('添加规格'), findsOneWidget);
    await tester.tap(
      find.byKey(
        ValueKey<String>('product-join-group-button-${existing.stockUnitId}'),
      ),
    );
    await tester.pumpAndSettle();

    final units = repository.listStockUnits();
    expect(units, hasLength(2));
    final created = units.singleWhere((u) => u.barcode == '6900000000099');
    final other = units.singleWhere((u) => u.barcode == '6900000000012');
    expect(created.groupId, isNotNull);
    expect(created.groupId, other.groupId);
    expect(
      store.eventsForDevice('device-test').map((e) => e.type).toList(),
      containsAll(<String>[
        'stock.unit.group.joined',
        'stock.unit.group.joined',
      ]),
    );
  });

  testWidgets('编辑态「关联已有规格」可多选未入组规格一次成组', (WidgetTester tester) async {
    final target = repository.createProduct(
      sku: '6900000000101',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final stock = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
    final targetBox = stock.createStockUnit(
      productId: target.productId,
      barcode: '6900000000102',
      unit: '箱',
      priceCents: 3500,
    );
    final otherA = repository.createProduct(
      sku: '6900000000201',
      name: '雪碧',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final otherB = repository.createProduct(
      sku: '6900000000301',
      name: '芬达',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: MaterialApp(home: ProductEditorPage(stockUnit: target)),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('product-join-group-entry')),
      findsNothing,
    );
    expect(find.text('关联已有规格'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('product-link-existing-specs-button')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(
        ValueKey<String>('stock-unit-group-candidate-${target.stockUnitId}'),
      ),
      findsNothing,
    );
    expect(
      find.byKey(
        ValueKey<String>('stock-unit-group-candidate-${targetBox.stockUnitId}'),
      ),
      findsNothing,
    );
    for (final candidate in <StockUnitRecord>[otherA, otherB]) {
      await tester.tap(
        find.byKey(
          ValueKey<String>(
            'stock-unit-group-checkbox-${candidate.stockUnitId}',
          ),
        ),
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(
      find.byKey(const ValueKey<String>('stock-unit-group-link-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('stock-unit-group-link-confirm')),
      findsNothing,
    );
    expect(find.textContaining('关联已有规格失败'), findsNothing);
    final units = repository.listAllStockUnits();
    final List<StockUnitRecord> linked =
        <StockUnitRecord>[target, targetBox, otherA, otherB]
            .map(
              (StockUnitRecord u) =>
                  units.singleWhere((x) => x.stockUnitId == u.stockUnitId),
            )
            .toList();
    expect(linked.map((StockUnitRecord u) => u.groupId).toSet(), hasLength(1));
    expect(linked.first.groupId, isNotNull);
    expect(
      store
          .deviceIds()
          .expand((String deviceId) => store.eventsForDevice(deviceId))
          .where((e) => e.type == 'stock.unit.group.joined')
          .length,
      4,
    );
  });

  testWidgets('编辑态与新建态共用商品名称→条码→单位→售价布局且分类收在高级选项', (WidgetTester tester) async {
    final existing = repository.createProduct(
      sku: '6900000000012',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: MaterialApp(home: ProductEditorPage(stockUnit: existing)),
      ),
    );
    await tester.pumpAndSettle();

    final List<String> fieldKeys = <String>[
      'product-name-field',
      'product-sku-field',
      'product-unit-field',
      'product-price-field',
    ];
    final List<double> tops = fieldKeys
        .map(
          (String key) =>
              tester.getTopLeft(find.byKey(ValueKey<String>(key))).dy,
        )
        .toList();
    for (int i = 1; i < tops.length; i++) {
      expect(tops[i], greaterThan(tops[i - 1]));
    }
    final List<double> lefts = fieldKeys
        .map(
          (String key) =>
              tester.getTopLeft(find.byKey(ValueKey<String>(key))).dx,
        )
        .toList();
    for (final double left in lefts) {
      expect(left, lefts.first);
    }
    expect(
      find.byKey(const ValueKey<String>('product-category-field')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('product-advanced-options')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('product-initial-stock-field')),
      findsNothing,
    );
    expect(find.text('当前售价：¥3.50'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('product-advanced-options')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('product-category-field')),
      findsOneWidget,
    );
  });

  testWidgets('编辑态无「删除规格」残留入口，管理规格进入 StockUnitPage', (
    WidgetTester tester,
  ) async {
    final existing = repository.createProduct(
      sku: '6900000000012',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final stockRepository = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
          stockRepositoryProvider.overrideWith(
            (Ref ref) async => stockRepository,
          ),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
        ],
        child: MaterialApp(home: ProductEditorPage(stockUnit: existing)),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('product-add-spec-barcode-0')),
      findsNothing,
    );
    expect(find.text('添加一行规格'), findsNothing);
    expect(find.byTooltip('删除规格'), findsNothing);
    expect(
      find.byWidgetPredicate((Widget widget) {
        final Key? key = widget.key;
        return key is ValueKey<String> &&
            key.value.startsWith('product-add-spec-remove');
      }),
      findsNothing,
    );
    expect(
      find.byWidgetPredicate((Widget widget) {
        final Key? key = widget.key;
        return key is ValueKey<String> &&
            key.value.startsWith('stock-unit-delete-');
      }),
      findsNothing,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('product-stock-units-manage')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('product-stock-units-manage')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(StockUnitPage), findsOneWidget);
  });
}
