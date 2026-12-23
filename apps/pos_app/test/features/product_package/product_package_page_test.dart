// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/product_package/domain/product_package_exporter.dart';
import 'package:pos_app/features/product_package/product_package_export_page.dart';
import 'package:pos_app/features/product_package/product_package_import_page.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/products_page.dart';

class _FakeBackupFileService implements BackupFileService {
  _FakeBackupFileService({this.importPath, this.importContent = ''});

  String? importPath;
  String importContent;
  final List<String> saved = <String>[];
  final List<String> shared = <String>[];

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    saved.add(suggestedName);
    return '/fake/$suggestedName';
  }

  @override
  Future<String> saveExportToPath(String path, String content) async {
    saved.add(path);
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
    'SKU/条码(sku),商品名称(name),分类(category),'
    '单位(unit),初始售价(initial_price),状态(active)\r\n'
    '00123,可乐,饮料,瓶,3.50,在售\r\n'
    '00124,雪碧,饮料,瓶,3.50,在售\r\n'
    ',无SKU商品,饮料,瓶,1.00,在售\r\n';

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

  Widget app(Widget home, {required BackupFileService fileService}) {
    return ProviderScope(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        productRepositoryProvider.overrideWith((Ref ref) async => repository),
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
    expect(repository.listProducts().length, 2);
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
  });
}
