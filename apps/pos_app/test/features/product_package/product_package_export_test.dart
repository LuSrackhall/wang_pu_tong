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

/// 与真实 ProductRepository / StockRepository 共享同一内存 SqliteEventStore 的测试宿主。
class _PackageHost {
  _PackageHost()
    : store = SqliteEventStore(openInMemoryLedgerDatabase()),
      clock = (() => DateTime.utc(2026, 1, 2, 3, 4)) {
    final SqliteProjectionStore projectionStore = SqliteProjectionStore(store);
    products = ProductRepository(
      eventStore: store,
      projectionStore: projectionStore,
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: clock,
    );
    stock = StockRepository(
      eventStore: store,
      projectionStore: projectionStore,
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: clock,
    );
  }

  final SqliteEventStore store;
  final DateTime Function() clock;
  late final ProductRepository products;
  late final StockRepository stock;

  StockUnitRecord create(
    String sku, {
    String name = '商品',
    String category = '饮料',
    String unit = '瓶',
    double price = 3.5,
    bool active = true,
  }) {
    final StockUnitRecord unitRecord = products.createProduct(
      sku: sku,
      name: name,
      category: category,
      unit: unit,
      initialPrice: Money.fromYuan(price),
    );
    if (!active) {
      stock.deactivateStockUnit(unitRecord.stockUnitId);
    }
    return products.listStockUnits().firstWhere(
      (StockUnitRecord u) => u.stockUnitId == unitRecord.stockUnitId,
    );
  }

  void group(List<String> skus) {
    stock.createStockUnitGroup([
      for (final String sku in skus)
        products
            .listStockUnits()
            .firstWhere((StockUnitRecord u) => u.barcode == sku)
            .stockUnitId,
    ]);
  }

  void pair(String sourceSku, String targetSku) {
    stock.createStockUnitPair(
      sourceStockUnitId: products
          .listStockUnits()
          .firstWhere((StockUnitRecord u) => u.barcode == sourceSku)
          .stockUnitId,
      targetStockUnitId: products
          .listStockUnits()
          .firstWhere((StockUnitRecord u) => u.barcode == targetSku)
          .stockUnitId,
    );
  }

  ProductPackageExport export({
    ProductPackageExportScope scope = ProductPackageExportScope.all,
    bool Function(StockUnitRecord unit)? filter,
    Set<String> selectedStockUnitIds = const <String>{},
  }) {
    return buildProductPackageExport(
      products.listStockUnits(),
      scope: scope,
      filter: filter,
      selectedStockUnitIds: selectedStockUnitIds,
      pairs: stock.listStockUnitPairs(),
    );
  }
}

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
    test('导出只含 6 公开键 + v2 group_key/pair_targets，不含内部字段或经营数据', () {
      final repository = _repositoryWithProducts();
      final export = buildProductPackageExport(repository.listStockUnits());

      final Map<String, Object?> envelope =
          jsonDecode(export.json) as Map<String, Object?>;
      expect(envelope['format_version'], 2);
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
          'group_key',
          'pair_targets',
        });
      }
      final String serialized = export.json;
      for (final String forbidden in <String>[
        'stock_unit_id',
        'group_id',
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

    test('groupCount/pairCount 反映完整保留的组与 active 搭配', () async {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final stock = _stockRepositoryFor(store);
      final List<String> ids = <String>[
        for (final String sku in <String>['G1-A', 'G1-B', 'G2-A', 'G2-B'])
          repository
              .createProduct(
                sku: sku,
                name: '商品$sku',
                category: '饮料',
                unit: '件',
                initialPrice: Money.fromYuan(1),
              )
              .stockUnitId,
      ];
      stock.createStockUnitGroup(<String>[ids[0], ids[1]]);
      stock.createStockUnitGroup(<String>[ids[2], ids[3]]);
      stock.createStockUnitPair(
        sourceStockUnitId: ids[0],
        targetStockUnitId: ids[1],
      );
      final inactivePair = stock.createStockUnitPair(
        sourceStockUnitId: ids[2],
        targetStockUnitId: ids[3],
      );
      stock.removeStockUnitPair(pairId: inactivePair.pairId);

      final List<StockUnitPairRecord> allPairs = stock.listStockUnitPairs();
      final ProductPackageExport full = buildProductPackageExport(
        repository.listStockUnits(),
        pairs: allPairs,
      );
      expect(full.groups, hasLength(2));
      expect(full.pairs, <ProductPackagePair>[
        const ProductPackagePair(sourceSku: 'G1-A', targetSku: 'G1-B'),
      ]);
      final ProductPackageParseResult jsonParsed = parseProductPackageJson(
        full.json,
      );
      expect(jsonParsed.formatVersion, 2);
      expect(jsonParsed.groups, full.groups);
      expect(jsonParsed.pairs, full.pairs);

      final fileService = _RecordingFileService();
      final service = ProductPackageExportService(
        fileService: fileService,
        clock: () => DateTime(2026, 12, 16, 2, 3, 4),
      );
      final ProductPackageExportResult fullResult = await service.export(
        products: repository.listStockUnits(),
        pairs: allPairs,
        share: false,
      );
      expect(fullResult.count, 4);
      expect(fullResult.groupCount, 2);
      expect(fullResult.pairCount, 1);

      final String g1aId = ids[0];
      final ProductPackageExport halfGroup = buildProductPackageExport(
        repository.listStockUnits(),
        scope: ProductPackageExportScope.selected,
        selectedStockUnitIds: <String>{g1aId},
        pairs: allPairs,
      );
      expect(halfGroup.groups, isEmpty);
      expect(halfGroup.pairs, isEmpty);
      expect(halfGroup.products.single.groupKey, isNull);

      final ProductPackageExportResult halfResult = await service.export(
        products: repository.listStockUnits(),
        scope: ProductPackageExportScope.selected,
        selectedStockUnitIds: <String>{g1aId},
        pairs: allPairs,
        share: false,
      );
      expect(halfResult.groupCount, 0);
      expect(halfResult.pairCount, 0);

      final ProductPackageExport fullGroup = buildProductPackageExport(
        repository.listStockUnits(),
        scope: ProductPackageExportScope.selected,
        selectedStockUnitIds: <String>{ids[0], ids[1]},
        pairs: allPairs,
      );
      expect(fullGroup.groups, hasLength(1));
      expect(
        fullGroup.groups.single.groupKey,
        productPackageGroupKeyFor(<String>['G1-A', 'G1-B']),
      );
      expect(fullGroup.pairs, hasLength(1));
    });
  });

  group('v2 关联导出与范围裁剪', () {
    _PackageHost fourProductsTwoGroupsOnePair() {
      final _PackageHost host = _PackageHost();
      host.create('A-01', name: '大瓶可乐', category: '饮料', unit: '瓶', price: 3.5);
      host.create('A-02', name: '小瓶可乐', category: '饮料', unit: '瓶', price: 2.0);
      host.create('B-01', name: '大瓶雪碧', category: '饮料', unit: '瓶', price: 3.5);
      host.create('B-02', name: '小瓶雪碧', category: '饮料', unit: '瓶', price: 2.0);
      host.group(<String>['A-01', 'A-02']);
      host.group(<String>['B-01', 'B-02']);
      host.pair('A-01', 'A-02');
      return host;
    }

    String expectedGroupKey(Iterable<String> skus) =>
        productPackageGroupKeyFor(skus);

    test('四商品、两条同款组与一条拆箱搭配的 CSV/JSON v2 导出计数与内容', () {
      for (final bool asJson in <bool>[false, true]) {
        final _PackageHost host = fourProductsTwoGroupsOnePair();
        final ProductPackageExport export = host.export();
        final String groupA = expectedGroupKey(<String>['A-01', 'A-02']);
        final String groupB = expectedGroupKey(<String>['B-01', 'B-02']);

        expect(export.groups, hasLength(2));
        expect(export.pairs, <ProductPackagePair>[
          const ProductPackagePair(sourceSku: 'A-01', targetSku: 'A-02'),
        ]);

        final List<ProductPackageRow> rows;
        if (asJson) {
          final ProductPackageParseResult parsed = parseProductPackageJson(
            export.json,
          );
          rows = parsed.rows;
          expect(parsed.formatVersion, 2);
          expect(parsed.groups, export.groups);
          expect(parsed.pairs, export.pairs);
          expect(
            (jsonDecode(export.json) as Map<String, Object?>)['format_version'],
            productPackageFormatVersion,
          );
        } else {
          final ProductPackageParseResult parsed = parseProductPackageCsv(
            export.csv,
          );
          rows = parsed.rows;
          expect(parsed.formatVersion, 2);
          expect(parsed.groups, export.groups);
          expect(parsed.pairs, export.pairs);
        }

        final ProductPackageParseResult parsedRows = ProductPackageParseResult(
          rows: rows,
        );
        expect(_rowBySku(parsedRows, 'A-01')['group_key'], groupA);
        expect(_rowBySku(parsedRows, 'A-02')['group_key'], groupA);
        expect(_rowBySku(parsedRows, 'A-01')['pair_targets'], 'A-02');
        expect(_rowBySku(parsedRows, 'A-02')['pair_targets'], '');
        expect(_rowBySku(parsedRows, 'B-01')['group_key'], groupB);
      }
    });

    test('CSV 与 JSON 筛选范围全成员组保留、半组裁剪、双端搭配保留、单端裁剪', () {
      for (final bool asJson in <bool>[false, true]) {
        final _PackageHost host = fourProductsTwoGroupsOnePair();
        final String groupA = expectedGroupKey(<String>['A-01', 'A-02']);

        // 筛选仅保留 A-01/A-02（完整组 + 双端搭配）与 B-01（半组 + 单端搭配）。
        final ProductPackageExport clipped = host.export(
          scope: ProductPackageExportScope.currentFilter,
          filter: (StockUnitRecord unit) =>
              unit.barcode == 'A-01' ||
              unit.barcode == 'A-02' ||
              unit.barcode == 'B-01',
        );
        expect(clipped.count, 3);
        expect(clipped.groups, hasLength(1));
        expect(clipped.groups.single.groupKey, groupA);
        expect(clipped.groups.single.skus, <String>['A-01', 'A-02']);
        expect(clipped.pairs, <ProductPackagePair>[
          const ProductPackagePair(sourceSku: 'A-01', targetSku: 'A-02'),
        ]);

        final ProductPackageParseResult parsed = asJson
            ? parseProductPackageJson(clipped.json)
            : parseProductPackageCsv(clipped.csv);
        expect(parsed.formatVersion, 2);
        expect(parsed.groups, clipped.groups);
        expect(parsed.pairs, clipped.pairs);
        expect(_rowBySku(parsed, 'B-01')['group_key'], '');
        expect(_rowBySku(parsed, 'A-01')['pair_targets'], 'A-02');
        expect(_rowBySku(parsed, 'B-01')['pair_targets'], '');

        // 选中只含 A-01：半组裁剪、单端搭配裁剪。
        final String a01Id = host.products
            .listStockUnits()
            .firstWhere((StockUnitRecord u) => u.barcode == 'A-01')
            .stockUnitId;
        final ProductPackageExport selected = host.export(
          scope: ProductPackageExportScope.selected,
          selectedStockUnitIds: <String>{a01Id},
        );
        expect(selected.count, 1);
        expect(selected.groups, isEmpty);
        expect(selected.pairs, isEmpty);
        final ProductPackageParseResult selectedParsed = asJson
            ? parseProductPackageJson(selected.json)
            : parseProductPackageCsv(selected.csv);
        expect(_rowBySku(selectedParsed, 'A-01')['group_key'], '');
        expect(_rowBySku(selectedParsed, 'A-01')['pair_targets'], '');
      }
    });

    test('导出服务 groupCount/pairCount 与 CSV/JSON 双格式一致', () async {
      final _PackageHost host = fourProductsTwoGroupsOnePair();
      final _RecordingFileService csvFiles = _RecordingFileService();
      final csvResult = await ProductPackageExportService(fileService: csvFiles)
          .export(
            products: host.products.listStockUnits(),
            pairs: host.stock.listStockUnitPairs(),
            storeId: 'abcdef1234567890',
            share: false,
          );
      expect(csvResult.groupCount, 2);
      expect(csvResult.pairCount, 1);

      final ProductPackageExport jsonExport = host.export();
      final Map<String, Object?> envelope =
          jsonDecode(jsonExport.json) as Map<String, Object?>;
      expect(
        (envelope['groups'] as List<Object?>).length,
        csvResult.groupCount,
      );
      expect((envelope['pairs'] as List<Object?>).length, csvResult.pairCount);
    });

    test('停用搭配与单端停用规格不进入 v2 导出 groups/pairs', () {
      final _PackageHost host = _PackageHost();
      host.create('C-01', name: '甲', active: true);
      host.create('C-02', name: '乙');
      host.group(<String>['C-01', 'C-02']);
      final String sourceId = host.products
          .listStockUnits()
          .firstWhere((StockUnitRecord u) => u.barcode == 'C-01')
          .stockUnitId;
      final String targetId = host.products
          .listStockUnits()
          .firstWhere((StockUnitRecord u) => u.barcode == 'C-02')
          .stockUnitId;
      host.stock.createStockUnitPair(
        sourceStockUnitId: sourceId,
        targetStockUnitId: targetId,
      );
      host.stock.deactivateStockUnit(targetId);
      host.stock.removeStockUnitPair(
        pairId: host.stock.listStockUnitPairs().single.pairId,
      );

      final ProductPackageExport export = host.export();
      // 组仍完整导出，停用搭配 active=false 被裁剪。
      expect(export.groups, hasLength(1));
      expect(export.pairs, isEmpty);
      final ProductPackageParseResult csv = parseProductPackageCsv(export.csv);
      final ProductPackageParseResult json = parseProductPackageJson(
        export.json,
      );
      for (final ProductPackageParseResult parsed
          in <ProductPackageParseResult>[csv, json]) {
        expect(parsed.groups, export.groups);
        expect(parsed.pairs, isEmpty);
        expect(_rowBySku(parsed, 'C-01')['pair_targets'], '');
        expect(
          _rowBySku(parsed, 'C-02')['active'],
          productPackageStatusInactive,
        );
      }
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
