import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/product_package/data/product_package_export_service.dart';
import 'package:pos_app/features/product_package/domain/product_package_exporter.dart';
import 'package:pos_app/features/product_package/domain/product_package_models.dart';
import 'package:pos_app/features/product_package/domain/product_package_parser.dart';
import 'package:pos_app/features/product_package/domain/product_package_spec.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';

ProductRepository _repositoryFor(SqliteEventStore store) {
  return ProductRepository(
    eventStore: store,
    projectionStore: SqliteProjectionStore(store),
    storeId: 'store-test',
    deviceId: 'device-test',
    clock: () => DateTime.utc(2026, 1, 2, 3, 4),
  );
}

StockRepository _stockRepositoryFor(SqliteEventStore store) {
  return StockRepository(
    eventStore: store,
    projectionStore: SqliteProjectionStore(store),
    storeId: 'store-test',
    deviceId: 'device-test',
    clock: () => DateTime.utc(2026, 1, 2, 3, 4),
  );
}

ProductRepository _repositoryWithProducts() {
  final store = SqliteEventStore(openInMemoryLedgerDatabase());
  final repository = _repositoryFor(store);
  repository.createProduct(
    sku: '00123',
    name: '可乐',
    category: '饮料',
    unit: '瓶',
    initialPrice: Money.fromYuan(3.5),
  );
  repository.createProduct(
    sku: '00124',
    name: '雪碧',
    category: '饮料',
    unit: '瓶',
    initialPrice: Money.fromYuan(3.5),
  );
  final archived = repository.createProduct(
    sku: '00999',
    name: '旧款矿泉水',
    category: '饮料',
    unit: '瓶',
    initialPrice: Money.fromYuan(2),
  );
  _stockRepositoryFor(store).deactivateStockUnit(archived.stockUnitId);
  repository.createProduct(
    sku: 'A-01',
    name: '面包',
    category: '烘焙',
    unit: '个',
    initialPrice: Money.fromYuan(6.5),
  );
  repository.createProduct(
    sku: 'A-02',
    name: '牛奶',
    category: '乳品',
    unit: '盒',
    initialPrice: Money.fromYuan(12.25),
  );
  return repository;
}

Map<String, String> _rowBySku(ProductPackageParseResult result, String sku) {
  return result.rows
      .firstWhere((ProductPackageRow row) => row.values['sku'] == sku)
      .values;
}

void main() {
  group('buildProductPackageExport 默认全量', () {
    test('默认导出全部商品且包含停用商品（状态列标明）', () {
      final repository = _repositoryWithProducts();
      final export = buildProductPackageExport(
        repository.listStockUnits(),
        now: DateTime.utc(2026, 12, 16, 2, 3, 4),
        appVersion: '9.9.9',
      );

      expect(export.count, 5);
      final result = parseProductPackageCsv(export.csv);
      expect(result.rows, hasLength(5));
      expect(
        _rowBySku(result, '00999')['active'],
        productPackageStatusInactive,
      );
      expect(_rowBySku(result, '00123')['active'], productPackageStatusActive);
    });

    test('CSV 以 UTF-8 BOM 开头且首行为固定表头', () {
      final repository = _repositoryWithProducts();
      final export = buildProductPackageExport(repository.listStockUnits());

      expect(export.csv.startsWith('﻿'), isTrue);
      final String firstLine = export.csv
          .replaceFirst('﻿', '')
          .split('\r\n')
          .first;
      expect(firstLine, productPackageCsvHeader);
    });

    test(
      'manifest 含 format/format_version/exported_at/app_version/count/content_hash',
      () {
        final repository = _repositoryWithProducts();
        final export = buildProductPackageExport(
          repository.listStockUnits(),
          now: DateTime.utc(2026, 12, 16, 2, 3, 4),
          appVersion: '1.2.3',
        );

        final Map<String, Object?> envelope =
            jsonDecode(export.json) as Map<String, Object?>;
        expect(envelope['format'], productPackageFormat);
        expect(envelope['format_version'], productPackageFormatVersion);

        final manifest = envelope['manifest'] as Map<String, Object?>;
        expect(manifest['exported_at'], '2026-12-16T02:03:04.000Z');
        expect(manifest['app_version'], '1.2.3');
        expect(manifest['count'], export.count);
        expect(
          manifest['content_hash'],
          matches(RegExp(r'^sha256:[0-9a-f]{64}$')),
        );
        expect(
          manifest['content_hash'],
          computeProductPackageContentHash(export.products),
        );
      },
    );
  });

  group('导出范围', () {
    test('当前筛选只导出筛选命中的商品', () {
      final repository = _repositoryWithProducts();
      final export = buildProductPackageExport(
        repository.listStockUnits(),
        scope: ProductPackageExportScope.currentFilter,
        filter: (StockUnitRecord unit) => unit.category == '饮料',
      );

      expect(export.count, 3);
      final result = parseProductPackageCsv(export.csv);
      expect(
        result.rows.map((ProductPackageRow row) => row.values['sku']).toSet(),
        <String>{'00123', '00124', '00999'},
      );
    });

    test('选中只导出选中的 stockUnitId', () {
      final repository = _repositoryWithProducts();
      final List<StockUnitRecord> all = repository.listStockUnits();
      final String selectedId = all
          .firstWhere((StockUnitRecord unit) => unit.barcode == 'A-01')
          .stockUnitId;

      final export = buildProductPackageExport(
        all,
        scope: ProductPackageExportScope.selected,
        selectedStockUnitIds: <String>{selectedId},
      );

      expect(export.count, 1);
      expect(export.products.single.sku, 'A-01');
    });
  });

  group('导出内容边界', () {
    test('导出只含公开字段，不含内部字段或经营数据', () {
      final repository = _repositoryWithProducts();
      final export = buildProductPackageExport(repository.listStockUnits());

      final Map<String, Object?> envelope =
          jsonDecode(export.json) as Map<String, Object?>;
      final List<Object?> products = envelope['products'] as List<Object?>;
      for (final Object? item in products) {
        final Map<String, Object?> product = item as Map<String, Object?>;
        expect(product.keys.toSet(), <String>{
          'sku',
          'name',
          'category',
          'unit',
          'initial_price',
          'active',
        });
      }
      final String serialized = export.json;
      for (final String forbidden in <String>[
        'stock_unit_id',
        'event_id',
        'hlc',
        'created_at',
        'price_history',
        'old_price',
        'new_price',
      ]) {
        expect(serialized.contains(forbidden), isFalse, reason: forbidden);
      }
    });

    test('初始售价列取 currentPrice 并固定两位小数', () {
      final repository = _repositoryWithProducts();
      final export = buildProductPackageExport(repository.listStockUnits());
      final result = parseProductPackageCsv(export.csv);

      expect(_rowBySku(result, 'A-02')['initial_price'], '12.25');
      expect(_rowBySku(result, '00123')['initial_price'], '3.50');
    });
  });

  group('往返一致', () {
    test('导出 CSV 再解析得到相同商品资料', () {
      final repository = _repositoryWithProducts();
      final export = buildProductPackageExport(repository.listStockUnits());
      final result = parseProductPackageCsv(export.csv);

      final Map<String, Map<String, String>> exported =
          <String, Map<String, String>>{
            for (final ProductPackageProduct product in export.products)
              product.sku: <String, String>{
                'name': product.name,
                'category': product.category,
                'unit': product.unit,
                'initial_price': product.initialPrice.toStringAsFixed(2),
                'active': productPackageStatusLabel(product.active),
              },
          };
      expect(result.rows, hasLength(exported.length));
      for (final MapEntry<String, Map<String, String>> entry
          in exported.entries) {
        final Map<String, String> row = _rowBySku(result, entry.key);
        expect(row['name'], entry.value['name']);
        expect(row['category'], entry.value['category']);
        expect(row['unit'], entry.value['unit']);
        expect(row['initial_price'], entry.value['initial_price']);
        expect(row['active'], entry.value['active']);
      }
    });

    test('同一商品集合重复导出内容哈希稳定', () {
      final repository = _repositoryWithProducts();
      final first = buildProductPackageExport(repository.listStockUnits());
      final second = buildProductPackageExport(repository.listStockUnits());
      expect(first.manifest.contentHash, second.manifest.contentHash);
    });
  });

  group('ProductPackageExportService', () {
    test('保存文件并按店铺生成文件名，默认调用分享', () async {
      final repository = _repositoryWithProducts();
      final fileService = _RecordingFileService();
      final service = ProductPackageExportService(
        fileService: fileService,
        clock: () => DateTime(2026, 12, 16, 2, 3, 4),
      );

      final result = await service.export(
        products: repository.listStockUnits(),
        storeId: 'abcdef1234567890',
      );

      expect(result.count, 5);
      expect(result.fileName, '商品档案包_abcdef12_20261216-020304.csv');
      expect(fileService.savedName, result.fileName);
      expect(fileService.savedContent.startsWith('﻿'), isTrue);
      expect(fileService.sharedPath, result.path);
    });

    test('share=false 时只保存不分享', () async {
      final repository = _repositoryWithProducts();
      final fileService = _RecordingFileService();
      final service = ProductPackageExportService(
        fileService: fileService,
        clock: () => DateTime(2026, 12, 16, 2, 3, 4),
      );

      await service.export(
        products: repository.listStockUnits(),
        storeId: '',
        share: false,
      );

      expect(fileService.savedName, startsWith('商品档案包_店铺_'));
      expect(fileService.sharedPath, isNull);
    });
  });
}

class _RecordingFileService implements BackupFileService {
  String? savedName;
  String savedContent = '';
  String? sharedPath;

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    savedName = suggestedName;
    savedContent = content;
    return '/tmp/$suggestedName';
  }

  @override
  Future<String> saveExportToPath(String path, String content) async {
    savedName = path;
    savedContent = content;
    return path;
  }

  @override
  Future<String?> pickImportFile() async => null;

  @override
  Future<String> readFile(String path) async => savedContent;

  @override
  Future<List<RecentBackupFile>> listRecentBackups() async =>
      const <RecentBackupFile>[];

  @override
  Future<void> shareFile(String path) async {
    sharedPath = path;
  }
}
