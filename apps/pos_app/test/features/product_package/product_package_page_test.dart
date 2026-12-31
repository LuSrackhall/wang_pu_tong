// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/product_package/domain/product_package_exporter.dart';
import 'package:pos_app/features/product_package/domain/product_package_parser.dart';
import 'package:pos_app/features/product_package/domain/product_package_spec.dart';
import 'package:pos_app/features/product_package/product_package_export_page.dart';
import 'package:pos_app/features/product_package/product_package_import_page.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/products_page.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';

class _FakeBackupFileService implements BackupFileService {
  _FakeBackupFileService({this.importPath, this.importContent = ''});

  String? importPath;
  String importContent;
  final List<String> saved = <String>[];
  final List<String> shared = <String>[];
  String savedContent = '';

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    saved.add(suggestedName);
    savedContent = content;
    return '/fake/$suggestedName';
  }

  @override
  Future<String> saveExportToPath(String path, String content) async {
    saved.add(path);
    savedContent = content;
    return path;
  }

  @override
  Future<String?> pickImportFile() async => importPath;

  @override
  Future<String> readFile(String path) async => importContent;

  @override
  Future<List<RecentBackupFile>> listRecentBackups() async =>
      const <RecentBackupFile>[];

  @override
  Future<void> shareFile(String path) async {
    shared.add(path);
  }
}

const String _csvWithMixedRows =
    '条码(sku),商品名称(name),分类(category),'
    '单位(unit),初始售价(initial_price),状态(active)\r\n'
    '00123,可乐,饮料,瓶,3.50,在售\r\n'
    '00124,雪碧,饮料,瓶,3.50,在售\r\n'
    ',无SKU商品,饮料,瓶,1.00,在售\r\n';

void main() {
  late SqliteEventStore store;
  late ProductRepository repository;
  late StockRepository stock;
  late SqliteProjectionStore projectionStore;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    projectionStore = SqliteProjectionStore(store);
    repository = ProductRepository(
      eventStore: store,
      projectionStore: projectionStore,
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
    stock = StockRepository(
      eventStore: store,
      projectionStore: projectionStore,
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
  });

  Widget app(Widget home, {required BackupFileService fileService}) {
    return ProviderScope(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        productRepositoryProvider.overrideWith((Ref ref) async => repository),
        stockRepositoryProvider.overrideWith((Ref ref) async => stock),
        backupFileServiceProvider.overrideWithValue(fileService),
      ],
      child: MaterialApp(home: home),
    );
  }

  Future<void> openPackageMenu(WidgetTester tester) async {
    await tester.tap(
      find.byKey(const ValueKey<String>('product-package-menu')),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('商品页 AppBar 菜单提供商品档案包三项入口', (WidgetTester tester) async {
    await tester.pumpWidget(
      app(const ProductsPage(), fileService: _FakeBackupFileService()),
    );
    await tester.pumpAndSettle();

    await openPackageMenu(tester);

    expect(find.text('下载商品档案包模板'), findsOneWidget);
    expect(find.text('导入商品档案包'), findsOneWidget);
    expect(find.text('导出商品档案包'), findsOneWidget);
  });

  testWidgets('下载模板入口保存模板文件并提示路径', (WidgetTester tester) async {
    final fileService = _FakeBackupFileService();
    await tester.pumpWidget(
      app(const ProductsPage(), fileService: fileService),
    );
    await tester.pumpAndSettle();

    await openPackageMenu(tester);
    await tester.tap(find.text('下载商品档案包模板'));
    await tester.pumpAndSettle();

    expect(fileService.saved, <String>['商品档案包模板.csv']);
    expect(find.textContaining('模板已保存'), findsOneWidget);
  });

  testWidgets('导入入口打开导入页', (WidgetTester tester) async {
    await tester.pumpWidget(
      app(const ProductsPage(), fileService: _FakeBackupFileService()),
    );
    await tester.pumpAndSettle();

    await openPackageMenu(tester);
    await tester.tap(find.text('导入商品档案包'));
    await tester.pumpAndSettle();

    expect(find.byType(ProductPackageImportPage), findsOneWidget);
  });

  testWidgets('导出入口打开导出页', (WidgetTester tester) async {
    await tester.pumpWidget(
      app(const ProductsPage(), fileService: _FakeBackupFileService()),
    );
    await tester.pumpAndSettle();

    await openPackageMenu(tester);
    await tester.tap(find.text('导出商品档案包'));
    await tester.pumpAndSettle();

    expect(find.byType(ProductPackageExportPage), findsOneWidget);
  });

  testWidgets('导入页：预检四类计数 → 确认 → 结果报告文案', (WidgetTester tester) async {
    final fileService = _FakeBackupFileService(
      importPath: '/tmp/商品档案包_测试.csv',
      importContent: _csvWithMixedRows,
    );
    await tester.pumpWidget(
      app(const ProductPackageImportPage(), fileService: fileService),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('product-package-pick-file')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('product-package-count-new')),
      findsOneWidget,
    );
    expect(find.text('新增 2'), findsOneWidget);
    expect(find.text('错误 1'), findsOneWidget);
    expect(find.textContaining('第 3 行'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('product-package-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('product-package-result-report')),
      findsOneWidget,
    );
    expect(find.text('新增 2、更新 0、重复跳过 0、错误 1'), findsOneWidget);
    expect(repository.listStockUnits().length, 2);
  });

  testWidgets('导入页：错误行可下载错误明细 CSV', (WidgetTester tester) async {
    final fileService = _FakeBackupFileService(
      importPath: '/tmp/商品档案包_测试.csv',
      importContent: _csvWithMixedRows,
    );
    await tester.pumpWidget(
      app(const ProductPackageImportPage(), fileService: fileService),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('product-package-pick-file')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('product-package-download-errors')),
    );
    await tester.pumpAndSettle();

    expect(fileService.saved, <String>['商品档案包_错误明细.csv']);
    expect(find.textContaining('错误明细已保存'), findsOneWidget);
  });

  testWidgets('导出页：显示导出前提示并可保存分享', (WidgetTester tester) async {
    repository.createProduct(
      sku: '00123',
      name: '可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final fileService = _FakeBackupFileService();
    await tester.pumpWidget(
      app(const ProductPackageExportPage(), fileService: fileService),
    );
    await tester.pumpAndSettle();

    expect(find.text(productPackageExportWarning), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('product-package-export-start')),
    );
    await tester.pumpAndSettle();

    expect(fileService.saved, hasLength(1));
    expect(fileService.shared, hasLength(1));
    expect(
      find.byKey(const ValueKey<String>('product-package-export-result')),
      findsOneWidget,
    );
    expect(find.textContaining('已导出 1 个商品'), findsOneWidget);
    expect(find.textContaining('关联同款组 0 组、拆箱搭配 0 条'), findsOneWidget);
  });

  group('v2 结果可观测与确定性冲突', () {
    String v2Csv({
      required String skuA,
      required String skuB,
      required String groupKey,
      String? pairTargets,
    }) {
      return '$productPackageCsvHeader\r\n'
          '$skuA,商品甲,饮料,瓶,3.50,在售,$groupKey,${pairTargets ?? ''}\r\n'
          '$skuB,商品乙,饮料,瓶,2.00,在售,$groupKey,\r\n';
    }

    testWidgets('导入页：v2 结果报告与跳过搭配 warning 可观测', (WidgetTester tester) async {
      final String groupKey = productPackageGroupKeyFor(<String>[
        'V2-01',
        'V2-02',
      ]);
      final fileService = _FakeBackupFileService(
        importPath: '/tmp/商品档案包_v2.csv',
        importContent: v2Csv(
          skuA: 'V2-01',
          skuB: 'V2-02',
          groupKey: groupKey,
          pairTargets: 'V2-02',
        ),
      );
      await tester.pumpWidget(
        app(const ProductPackageImportPage(), fileService: fileService),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('product-package-pick-file')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('product-package-confirm')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('product-package-result-report')),
        findsOneWidget,
      );
      expect(
        find.text('新增 2、更新 0、重复跳过 0、错误 0\n关联同款组 1 组、拆箱搭配 1 条'),
        findsOneWidget,
      );
      expect(find.text('新增 2、更新 0、重复跳过 0、错误 1'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('product-package-result-relations')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('product-package-result-skipped-pairs'),
        ),
        findsOneWidget,
      );
      expect(stock.listStockUnitPairs(), hasLength(1));
    });

    testWidgets('导入页：确定性组冲突只提示一次、停留 preview、整批 0 事件', (
      WidgetTester tester,
    ) async {
      final String groupKey = productPackageGroupKeyFor(<String>[
        'V2-01',
        'V2-02',
      ]);
      // 目标侧已有 V2-01 与 V2-99 同组，与文件声明冲突。
      final a = repository.createProduct(
        sku: 'V2-01',
        name: '已有甲',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      final b = repository.createProduct(
        sku: 'V2-99',
        name: '已有丙',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      stock.createStockUnitGroup(<String>[a.stockUnitId, b.stockUnitId]);
      final int beforeEvents = store.count();

      final fileService = _FakeBackupFileService(
        importPath: '/tmp/商品档案包_v2.csv',
        importContent: v2Csv(skuA: 'V2-01', skuB: 'V2-02', groupKey: groupKey),
      );
      await tester.pumpWidget(
        app(const ProductPackageImportPage(), fileService: fileService),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('product-package-pick-file')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('product-package-confirm')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('product-package-import-error')),
        findsOneWidget,
      );
      expect(find.textContaining('同款组冲突'), findsOneWidget);
      expect(find.textContaining('条码 V2-01'), findsOneWidget);
      expect(find.textContaining('目标 groupId：'), findsOneWidget);
      expect(find.textContaining('数据已变化，请重新确认'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('product-package-import-error')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('product-package-result-report')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('product-package-confirm')),
        findsOneWidget,
      );
      expect(store.count(), beforeEvents);
      expect(repository.listStockUnits(), hasLength(2));

      // 再点一次确认不会触发 _revalidate，也不产生新的预检文案或事件。
      await tester.tap(
        find.byKey(const ValueKey<String>('product-package-confirm')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('product-package-import-error')),
        findsOneWidget,
      );
      expect(find.textContaining('数据已变化，请重新确认'), findsNothing);
      expect(store.count(), beforeEvents);
    });

    testWidgets('导出页：读取 active 配对并展示 scope-hint 与 groupCount/pairCount', (
      WidgetTester tester,
    ) async {
      final a = repository.createProduct(
        sku: 'V2-01',
        name: '大瓶可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(3.5),
      );
      final b = repository.createProduct(
        sku: 'V2-02',
        name: '小瓶可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(2.0),
      );
      final c = repository.createProduct(
        sku: 'V2-03',
        name: '停用规格',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(1.0),
      );
      stock.deactivateStockUnit(c.stockUnitId);
      stock.createStockUnitGroup(<String>[a.stockUnitId, b.stockUnitId]);
      final pair = stock.createStockUnitPair(
        sourceStockUnitId: a.stockUnitId,
        targetStockUnitId: b.stockUnitId,
      );
      stock.removeStockUnitPair(pairId: pair.pairId);

      final fileService = _FakeBackupFileService();
      await tester.pumpWidget(
        app(const ProductPackageExportPage(), fileService: fileService),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('product-package-export-scope-hint')),
        findsOneWidget,
      );
      expect(find.textContaining('导出范围外成员不随包带出'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('product-package-export-start')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('关联同款组 1 组、拆箱搭配 0 条'), findsOneWidget);
      final ProductPackageParseResult parsed = parseProductPackageCsv(
        fileService.savedContent,
      );
      expect(parsed.formatVersion, 2);
      expect(parsed.groups, hasLength(1));
      expect(parsed.pairs, isEmpty);
    });
  });
}
