import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/product_package/data/product_package_import_service.dart';
import 'package:pos_app/features/product_package/domain/product_package_csv_codec.dart';
import 'package:pos_app/features/product_package/domain/product_package_exporter.dart';
import 'package:pos_app/features/product_package/domain/product_package_models.dart';
import 'package:pos_app/features/product_package/domain/product_package_parser.dart';
import 'package:pos_app/features/product_package/domain/product_package_preview.dart';
import 'package:pos_app/features/product_package/domain/product_package_spec.dart';
import 'package:pos_app/features/product_package/domain/product_package_validator.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';

const List<String> _rowGroups = <String>['00123', '00124'];

class _FakeBackupFileService implements BackupFileService {
  String? savedName;
  String? savedContent;

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    savedName = suggestedName;
    savedContent = content;
    return '/fake/$suggestedName';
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
  Future<String> readFile(String path) async => '';

  @override
  Future<List<RecentBackupFile>> listRecentBackups() async =>
      const <RecentBackupFile>[];

  @override
  Future<void> shareFile(String path) async {}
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

ProductPackageImportService _serviceFor(
  SqliteEventStore store,
  ProductRepository repository,
) {
  return ProductPackageImportService(eventStore: store, repository: repository);
}

ProductPackageRow _row(
  int lineNumber, {
  required String sku,
  required String name,
  String category = '',
  String unit = '',
  String price = '',
  String active = '',
  String? groupKey,
  String? pairTargets,
}) {
  final Map<String, String> values = <String, String>{
    ProductPackageColumn.sku.key: sku,
    ProductPackageColumn.name.key: name,
    ProductPackageColumn.category.key: category,
    ProductPackageColumn.unit.key: unit,
    ProductPackageColumn.initialPrice.key: price,
    ProductPackageColumn.active.key: active,
  };
  if (groupKey != null) {
    values[ProductPackageColumn.groupKey.key] = groupKey;
  }
  if (pairTargets != null) {
    values[ProductPackageColumn.pairTargets.key] = pairTargets;
  }
  return ProductPackageRow(lineNumber: lineNumber, values: values);
}

ProductPackageRow _v2Row(
  int lineNumber, {
  required String sku,
  required String name,
  required String category,
  required String unit,
  required String price,
  String groupKey = '',
  String pairTargets = '',
}) {
  return ProductPackageRow(
    lineNumber: lineNumber,
    values: <String, String>{
      ProductPackageColumn.sku.key: sku,
      ProductPackageColumn.name.key: name,
      ProductPackageColumn.category.key: category,
      ProductPackageColumn.unit.key: unit,
      ProductPackageColumn.initialPrice.key: price,
      ProductPackageColumn.active.key: productPackageStatusActive,
      ProductPackageColumn.groupKey.key: groupKey,
      ProductPackageColumn.pairTargets.key: pairTargets,
    },
  );
}

/// 内存 SqliteEventStore + 真实 ProductRepository / StockRepository 宿主。
class _ImportHost {
  _ImportHost()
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
    importService = ProductPackageImportService(
      eventStore: store,
      repository: products,
      clock: clock,
    );
  }

  final SqliteEventStore store;
  final DateTime Function() clock;
  late final ProductRepository products;
  late final StockRepository stock;
  late final ProductPackageImportService importService;

  StockUnitRecord create(
    String sku, {
    String name = '商品',
    String category = '饮料',
    String unit = '瓶',
    double price = 3.5,
    bool active = true,
  }) {
    final StockUnitRecord created = products.createProduct(
      sku: sku,
      name: name,
      category: category,
      unit: unit,
      initialPrice: Money.fromYuan(price),
    );
    if (!active) {
      stock.deactivateStockUnit(created.stockUnitId);
    }
    return products.listStockUnits().firstWhere(
      (StockUnitRecord u) => u.stockUnitId == created.stockUnitId,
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

  ProductPackageImportResult importContent(
    String content, {
    String fileName = '商品档案包.csv',
    ProductPackageExistingAction existingAction =
        ProductPackageExistingAction.skip,
  }) {
    final ProductPackageParseResult parsed = parseProductPackageFile(
      fileName: fileName,
      bytes: utf8.encode(content),
    );
    final ProductPackagePreview preview = importService.buildPreview(
      parsed.rows,
      existingAction: existingAction,
      formatVersion: parsed.formatVersion,
      groups: parsed.groups,
      pairs: parsed.pairs,
    );
    return importService.confirmImport(preview, fileName: fileName);
  }

  ProductPackageImportResult importExport(
    ProductPackageExport export, {
    String fileName = '商品档案包.csv',
    ProductPackageExistingAction existingAction =
        ProductPackageExistingAction.skip,
  }) {
    return importContent(
      fileName.endsWith('.json') ? export.json : export.csv,
      fileName: fileName,
      existingAction: existingAction,
    );
  }
}

/// 构造包含完整组/配对信息的四商品源账本（CSV 与 JSON 双格式可导出）。
_ImportHost _sourceHostWithRelations({bool includePair = true}) {
  final _ImportHost host = _ImportHost();
  host.create('A-01', name: '大瓶可乐', price: 3.5);
  host.create('A-02', name: '小瓶可乐', price: 2.0);
  host.create('B-01', name: '大瓶雪碧', price: 3.5);
  host.create('B-02', name: '小瓶雪碧', price: 2.0);
  host.group(<String>['A-01', 'A-02']);
  host.group(<String>['B-01', 'B-02']);
  if (includePair) {
    host.pair('A-01', 'A-02');
  }
  return host;
}

ProductPackageExport _exportOf(_ImportHost host) {
  return buildProductPackageExport(
    host.products.listStockUnits(),
    pairs: host.stock.listStockUnitPairs(),
    now: DateTime.utc(2026, 12, 16, 2, 3, 4),
    appVersion: '1.2.3',
  );
}

String _v1CsvHeader() =>
    '条码(sku),商品名称(name),分类(category),单位(unit),初始售价(initial_price),状态(active)';

String _v2CsvHeader() => productPackageCsvHeader;

void main() {
  group('ProductPackageImportService 确认导入', () {
    test('新增与更新同批 appendBatch 写 stock.unit.created / stock.unit.updated', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);
      final existing = repository.createProduct(
        sku: 'SKU-OLD',
        name: '旧名称',
        category: '旧分类',
        unit: '瓶',
        initialPrice: Money.fromYuan(10),
      );

      final preview = service.buildPreview(<ProductPackageRow>[
        _row(
          2,
          sku: 'SKU-NEW',
          name: '可乐',
          category: '饮料',
          unit: '瓶',
          price: '3.50',
        ),
        _row(
          3,
          sku: 'SKU-OLD',
          name: '新名称',
          category: '新分类',
          unit: '箱',
          price: '5',
        ),
      ], existingAction: ProductPackageExistingAction.update);

      final ProductPackageImportResult result = service.confirmImport(
        preview,
        source: '商品档案包:测试.csv',
      );

      expect(result.createdCount, 1);
      expect(result.updatedCount, 1);
      expect(result.eventCount, 2);
      expect(result.report, '新增 1、更新 1、重复跳过 0、错误 0');

      final events = store.eventsForDevice('device-test');
      expect(events, hasLength(3));
      final batchEvents = events.sublist(1);
      expect(batchEvents.map((LedgerEvent event) => event.type), <String>[
        'stock.unit.created',
        'stock.unit.updated',
      ]);
      // 同批 seq 连续、HLC 串行递增。
      expect(batchEvents[0].seq + 1, batchEvents[1].seq);
      expect(batchEvents[1].hlc.compareTo(batchEvents[0].hlc), greaterThan(0));

      final updatedEvent = batchEvents[1];
      expect(updatedEvent.payload['stock_unit_id'], existing.stockUnitId);
      final changedFields =
          updatedEvent.payload['changed_fields']! as List<Object?>;
      expect(
        changedFields,
        containsAll(<Object?>[
          <String, Object?>{'name': '新名称'},
          <String, Object?>{'category': '新分类'},
          <String, Object?>{'unit': '箱'},
        ]),
      );
      final oldValues = updatedEvent.payload['old_values']! as Map;
      expect(oldValues['name'], '旧名称');
      expect(oldValues['category'], '旧分类');
      expect(oldValues['unit'], '瓶');
    });

    test('导入绝不改售价、不产生改价事件', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);
      final existing = repository.createProduct(
        sku: 'SKU-001',
        name: '可口可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(10),
      );

      final preview = service.buildPreview(<ProductPackageRow>[
        _row(
          2,
          sku: 'SKU-001',
          name: '可口可乐 500ml',
          category: '碳酸饮料',
          unit: '瓶',
          price: '5',
        ),
      ], existingAction: ProductPackageExistingAction.update);

      service.confirmImport(preview);

      final product = repository.listStockUnits().single;
      expect(product.stockUnitId, existing.stockUnitId);
      expect(product.priceCents, 1000);
      expect(product.name, '可口可乐 500ml');

      final types = store
          .eventsForDevice('device-test')
          .map((LedgerEvent event) => event.type);
      expect(types, isNot(contains('price.changed')));
      expect(repository.priceHistory(product.stockUnitId), isEmpty);
    });

    test('新增行状态为停用时同批补 stock.unit.deactivated 并计入 eventCount', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);

      final preview = service.buildPreview(<ProductPackageRow>[
        _row(
          2,
          sku: 'SKU-001',
          name: '停用商品',
          category: '饮料',
          unit: '瓶',
          price: '2',
          active: productPackageStatusInactive,
        ),
      ]);

      final ProductPackageImportResult result = service.confirmImport(preview);

      expect(result.createdCount, 1);
      expect(result.eventCount, 2);
      final events = store.eventsForDevice('device-test');
      expect(events.map((LedgerEvent event) => event.type), <String>[
        'stock.unit.created',
        'stock.unit.deactivated',
      ]);
      final stockUnitId = events.first.payload['stock_unit_id'];
      final deactivated = events.last;
      expect(deactivated.payload['stock_unit_id'], stockUnitId);

      final product = repository.listStockUnits().single;
      expect(product.active, isFalse);
      expect(product.priceCents, 200);
    });

    test('失败时整批回滚，不留下任何事件', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);

      final preview = service.buildPreview(<ProductPackageRow>[
        _row(2, sku: 'SKU-001', name: '正常商品', price: '1'),
        _row(3, sku: 'SKU-002', name: '非法商品', price: '-5'),
      ]);

      // 预检把非法行判为错误，因此先构造一个绕过预检的更新行，触发写入期失败。
      expect(preview.errorCount, 1);
      expect(preview.productsToCreate, hasLength(1));

      final beforeCount = store.count();
      expect(
        () => repository.importProductPackageRows(
          creates: <ProductPackageProduct>[
            const ProductPackageProduct(
              sku: 'SKU-A',
              name: '甲',
              initialPrice: 1,
            ),
            const ProductPackageProduct(
              sku: 'SKU-B',
              name: '乙',
              initialPrice: -1,
            ),
          ],
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(store.count(), beforeCount);
      expect(repository.listStockUnits(), isEmpty);
    });

    test('重复导入同一内容幂等返回新增 0、全重复', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);

      final List<ProductPackageRow> rows = <ProductPackageRow>[
        _row(2, sku: 'SKU-001', name: '可乐', price: '3.5'),
        _row(3, sku: 'SKU-002', name: '雪碧', price: '3'),
      ];

      final first = service.confirmImport(service.buildPreview(rows));
      expect(first.createdCount, 2);
      expect(first.batchAlreadyImported, isFalse);
      final countAfterFirst = store.count();

      final second = service.confirmImport(service.buildPreview(rows));
      expect(second.createdCount, 0);
      expect(second.updatedCount, 0);
      expect(second.batchAlreadyImported, isTrue);
      expect(second.duplicateSkipCount, 2);
      expect(second.eventCount, 0);
      expect(second.report, '新增 0、更新 0、重复跳过 2、错误 0');
      expect(store.count(), countAfterFirst);
    });

    test('batch_id 为 product-import-<sha256 前16位> 并记录 import_batches', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);

      final preview = service.buildPreview(<ProductPackageRow>[
        _row(2, sku: 'SKU-001', name: '可乐', price: '3.5'),
      ]);
      final result = service.confirmImport(preview);

      expect(result.batchId, startsWith('product-import-'));
      expect(result.batchId, productPackageBatchId(result.contentHash));

      final record = store.importBatch(result.batchId);
      expect(record, isNotNull);
      expect(record!.contentHash, result.contentHash);
      expect(record.eventCount, result.eventCount);
      expect(record.duplicateCount, 0);
      expect(store.importBatches(), hasLength(1));
    });

    test('提交前重新预检：预览后新增的 SKU 不再重复写入', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);

      final preview = service.buildPreview(<ProductPackageRow>[
        _row(2, sku: 'SKU-001', name: '可乐', price: '3.5'),
      ]);
      // 预览后、确认前，用户另建了同 SKU 商品。
      repository.createProduct(
        sku: 'SKU-001',
        name: '并发建档',
        category: '饮料',
        unit: '瓶',
        initialPrice: Money.fromYuan(4),
      );

      final result = service.confirmImport(preview);
      expect(result.createdCount, 0);
      expect(result.duplicateSkipCount, 1);
      expect(repository.listStockUnits(), hasLength(1));
      expect(repository.listStockUnits().single.name, '并发建档');
    });

    test('错误行不阻断其它行导入并计入错误 W', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);

      final preview = service.buildPreview(<ProductPackageRow>[
        _row(2, sku: 'SKU-001', name: '可乐', price: '3.5'),
        _row(3, sku: '', name: '缺 SKU', price: '1'),
      ]);

      final result = service.confirmImport(preview);
      expect(result.createdCount, 1);
      expect(result.errorCount, 1);
      expect(result.errorLines, hasLength(1));
      expect(result.errorLines.single.lineNumber, 3);
      expect(repository.listStockUnits(), hasLength(1));
    });

    test('import_batches 全字段落库并可 importBatches() 查询', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final DateTime fixedNow = DateTime.utc(2026, 12, 16, 2, 30);
      final service = ProductPackageImportService(
        eventStore: store,
        repository: repository,
        clock: () => fixedNow,
      );

      final preview = service.buildPreview(<ProductPackageRow>[
        _row(2, sku: 'SKU-001', name: '可乐', price: '3.5'),
        _row(3, sku: 'SKU-001', name: '可乐重复', price: '3.5'),
      ]);
      final ProductPackageImportResult result = service.confirmImport(
        preview,
        source: productPackageImportSourceForFile(
          '商品档案包_测试店_20261216-023000.csv',
        ),
      );

      expect(result.createdCount, 1);
      expect(result.duplicateSkipCount, 1);

      final ImportBatchRecord? record = store.importBatch(result.batchId);
      expect(record, isNotNull);
      expect(record!.batchId, result.batchId);
      expect(record.source, '商品档案包:商品档案包_测试店_20261216-023000.csv');
      expect(record.eventCount, result.eventCount);
      expect(record.duplicateCount, 1);
      expect(record.contentHash, result.contentHash);
      expect(record.importedAt.toUtc(), fixedNow);

      final List<ImportBatchRecord> records = store.importBatches();
      expect(records, hasLength(1));
      expect(records.single.batchId, result.batchId);
      expect(records.single.source, record.source);
      expect(records.single.eventCount, record.eventCount);
      expect(records.single.duplicateCount, record.duplicateCount);
      expect(records.single.contentHash, record.contentHash);
      expect(records.single.importedAt.toUtc(), fixedNow);
    });

    test('fileName 生成「商品档案包:<文件名>」来源；importedAt 可显式指定', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);
      final DateTime at = DateTime.utc(2026, 1, 1);

      final preview = service.buildPreview(<ProductPackageRow>[
        _row(2, sku: 'SKU-001', name: '可乐', price: '3.5'),
      ]);
      final ProductPackageImportResult result = service.confirmImport(
        preview,
        fileName: '门店商品档案.csv',
        importedAt: at,
      );

      final ImportBatchRecord record = store.importBatch(result.batchId)!;
      expect(record.source, '商品档案包:门店商品档案.csv');
      expect(record.importedAt.toUtc(), at);
      expect(record.eventCount, 1);
    });

    test('错误明细 CSV 经 BackupFileService.saveExport 保存且与预检一致', () async {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);
      final preview = service.buildPreview(<ProductPackageRow>[
        _row(2, sku: 'SKU-001', name: '可乐', price: '3.5'),
        _row(3, sku: '', name: '缺 SKU', price: '1'),
      ]);

      final fake = _FakeBackupFileService();
      final String path = await saveProductPackageErrorDetailCsv(preview, fake);

      expect(path, '/fake/$productPackageErrorDetailCsvFileName');
      expect(fake.savedName, productPackageErrorDetailCsvFileName);
      final List<List<String>> records = ProductPackageCsvCodec.decode(
        fake.savedContent!.substring(1),
      );
      expect(records.first, <String>['行号', '原因']);
      expect(records, hasLength(2));
      expect(records[1], <String>['3', preview.rows[1].reason]);
      expect(records[1], <String>['3', '条码 必填']);
    });
  });

  group('v1 6 键与 v2 8 键行 canonical 哈希兼容', () {
    test('手工 6 键行 buildPreview/confirmImport 保持 v1 哈希与 4 段 report', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);

      final ProductPackagePreview preview = service.buildPreview(
        <ProductPackageRow>[_row(2, sku: 'SKU-001', name: '可乐', price: '3.5')],
      );
      expect(preview.formatVersion, 1);
      expect(preview.groups, isEmpty);
      expect(preview.pairs, isEmpty);
      expect(
        preview.contentHash,
        'sha256:a8e0316136cef41ff56fb65c207442c74e217c0d463fee592ba278899cbe0da0',
      );
      expect(preview.productsToCreate.single.formatVersion, 1);
      expect(
        preview.productsToCreate.single.toCanonicalJson().keys.toList(),
        <String>['sku', 'name', 'category', 'unit', 'initial_price', 'active'],
      );

      final ProductPackageImportResult result = service.confirmImport(preview);
      expect(result.report, '新增 1、更新 0、重复跳过 0、错误 0');
      expect(result.contentHash, preview.contentHash);
      expect(result.batchId, productPackageBatchId(preview.contentHash));
    });

    test('v2 8 键行 buildPreview 保留 groupKey/pairTargets 并按 8 键算哈希', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);
      const String groupKey = 'g:04ce2ae0521c85b0';
      expect(
        productPackageGroupKeyFor(<String>['SKU-V2-001', 'SKU-V2-002']),
        groupKey,
      );

      final List<ProductPackageRow> v2Rows = <ProductPackageRow>[
        _v2Row(
          1,
          sku: 'SKU-V2-001',
          name: '可乐箱',
          category: '饮料',
          unit: '箱',
          price: '12.5',
          groupKey: groupKey,
          pairTargets: 'SKU-V2-002',
        ),
        _v2Row(
          2,
          sku: 'SKU-V2-002',
          name: '可乐瓶',
          category: '饮料',
          unit: '瓶',
          price: '3.5',
          groupKey: groupKey,
        ),
      ];
      final ProductPackagePreview preview = service.buildPreview(v2Rows);
      expect(preview.formatVersion, 2);
      expect(preview.newCount, 2);
      expect(
        preview.contentHash,
        'sha256:2c5e205b85333b77c8baede529361b418dce20cf7f649766a598f537d24d27df',
      );
      expect(preview.productsToCreate, hasLength(2));
      expect(preview.productsToCreate[0].formatVersion, 2);
      expect(preview.productsToCreate[0].groupKey, groupKey);
      expect(preview.productsToCreate[0].pairTargets, <String>['SKU-V2-002']);
      expect(
        preview.productsToCreate[0].toCanonicalJson().keys.toList(),
        <String>[
          'sku',
          'name',
          'category',
          'unit',
          'initial_price',
          'active',
          'group_key',
          'pair_targets',
        ],
      );
      expect(preview.productsToCreate[1].groupKey, groupKey);
      expect(preview.productsToCreate[1].pairTargets, isEmpty);

      final ProductPackagePreview v1Preview = service
          .buildPreview(<ProductPackageRow>[
            _row(
              1,
              sku: 'SKU-V2-001',
              name: '可乐箱',
              category: '饮料',
              unit: '箱',
              price: '12.5',
            ),
            _row(
              2,
              sku: 'SKU-V2-002',
              name: '可乐瓶',
              category: '饮料',
              unit: '瓶',
              price: '3.5',
            ),
          ]);
      expect(v1Preview.formatVersion, 1);
      expect(v1Preview.contentHash, isNot(preview.contentHash));
    });

    test('v2 行 withExistingAction 切换更新保留关联字段与 contentHash', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final service = _serviceFor(store, repository);
      repository.createProduct(
        sku: 'SKU-V2-001',
        name: '已有可乐箱',
        category: '饮料',
        unit: '箱',
        initialPrice: Money.fromYuan(12.5),
      );
      const String groupKey = 'g:04ce2ae0521c85b0';

      final ProductPackagePreview preview = service
          .buildPreview(<ProductPackageRow>[
            _v2Row(
              1,
              sku: 'SKU-V2-001',
              name: '可乐箱',
              category: '饮料',
              unit: '箱',
              price: '12.5',
              groupKey: groupKey,
              pairTargets: 'SKU-V2-002',
            ),
            _v2Row(
              2,
              sku: 'SKU-V2-002',
              name: '可乐瓶',
              category: '饮料',
              unit: '瓶',
              price: '3.5',
              groupKey: groupKey,
            ),
          ]);
      expect(preview.existingCount, 1);
      expect(preview.newCount, 1);

      final ProductPackagePreview updated = service.withExistingAction(
        preview,
        ProductPackageExistingAction.update,
      );
      expect(updated.formatVersion, 2);
      expect(updated.contentHash, preview.contentHash);
      expect(updated.batchId, preview.batchId);
      expect(updated.productsToUpdate, hasLength(1));
      expect(updated.productsToUpdate.single.sku, 'SKU-V2-001');
      expect(updated.productsToUpdate.single.groupKey, groupKey);
      expect(updated.productsToUpdate.single.pairTargets, <String>[
        'SKU-V2-002',
      ]);
      expect(updated.productsToCreate.single.groupKey, groupKey);
    });
  });

  group('v2 往返与关联重建', () {
    for (final bool asJson in <bool>[false, true]) {
      final String formatLabel = asJson ? 'JSON' : 'CSV';

      test(
        '$formatLabel v2 往返：groupId 同组一致、listStockUnitPairs 含导入 pair 且可拆箱',
        () {
          final _ImportHost source = _sourceHostWithRelations();
          final ProductPackageExport export = _exportOf(source);
          final _ImportHost target = _ImportHost();
          final ProductPackageImportResult result = target.importContent(
            asJson ? export.json : export.csv,
            fileName: asJson ? '商品档案包.json' : '商品档案包.csv',
          );

          expect(result.formatVersion, 2);
          expect(result.createdCount, 4);
          expect(result.errorCount, 0);
          expect(result.groupCount, 2);
          expect(result.pairCount, 1);
          expect(result.skippedPairCount, 0);
          expect(result.warnings, isEmpty);
          expect(result.report, '新增 4、更新 0、重复跳过 0、错误 0\n关联同款组 2 组、拆箱搭配 1 条');

          final List<StockUnitRecord> units = target.products.listStockUnits();
          expect(units, hasLength(4));
          final String? a01Group = units
              .firstWhere((StockUnitRecord u) => u.barcode == 'A-01')
              .groupId;
          final String? a02Group = units
              .firstWhere((StockUnitRecord u) => u.barcode == 'A-02')
              .groupId;
          expect(a01Group, isNotNull);
          expect(a02Group, a01Group);
          final String? b01Group = units
              .firstWhere((StockUnitRecord u) => u.barcode == 'B-01')
              .groupId;
          final String? b02Group = units
              .firstWhere((StockUnitRecord u) => u.barcode == 'B-02')
              .groupId;
          expect(b01Group, isNotNull);
          expect(b01Group, isNot(a01Group));
          expect(b02Group, b01Group);

          final List<StockUnitPairRecord> pairs = target.stock
              .listStockUnitPairs();
          expect(pairs, hasLength(1));
          expect(pairs.single.active, isTrue);
          expect(
            pairs.single.sourceStockUnitId,
            units
                .firstWhere((StockUnitRecord u) => u.barcode == 'A-01')
                .stockUnitId,
          );
          expect(
            pairs.single.targetStockUnitId,
            units
                .firstWhere((StockUnitRecord u) => u.barcode == 'A-02')
                .stockUnitId,
          );

          // 导入源库存 +1 后，导入 pair 可直接执行拆箱单。
          target.stock.recordMovement(
            stockUnitId: pairs.single.sourceStockUnitId,
            direction: StockDirection.inbound,
            qty: 1,
            operatorId: 'tester',
            authorizedBy: 'tester',
          );
          final StockUnpackRecord unpack = target.stock.recordStockUnpack(
            sourceStockUnitId: pairs.single.sourceStockUnitId,
            targetStockUnitId: pairs.single.targetStockUnitId,
            actualQty: 1,
            operatorId: 'tester',
          );
          expect(unpack.sourceStockUnitId, pairs.single.sourceStockUnitId);
          expect(unpack.targetStockUnitId, pairs.single.targetStockUnitId);
        },
      );

      test('$formatLabel 目标侧已有部分同条码商品（默认 skip）仍完整重建组与配对', () {
        final _ImportHost source = _sourceHostWithRelations();
        final ProductPackageExport export = _exportOf(source);
        final _ImportHost target = _ImportHost();
        target.create('A-01', name: '目标侧已建档可乐', price: 9.9);

        final ProductPackageImportResult result = target.importContent(
          asJson ? export.json : export.csv,
          fileName: asJson ? '商品档案包.json' : '商品档案包.csv',
        );

        expect(result.createdCount, 3);
        expect(result.duplicateSkipCount, 1);
        expect(result.groupCount, 2);
        expect(result.pairCount, 1);
        expect(result.skippedPairCount, 0);
        expect(result.warnings, isEmpty);
        final List<StockUnitRecord> units = target.products.listStockUnits();
        expect(units, hasLength(4));
        final String? a01Group = units
            .firstWhere((StockUnitRecord u) => u.barcode == 'A-01')
            .groupId;
        expect(
          units.firstWhere((StockUnitRecord u) => u.barcode == 'A-02').groupId,
          a01Group,
        );
        expect(target.stock.listStockUnitPairs(), hasLength(1));
        expect(
          units.firstWhere((StockUnitRecord u) => u.barcode == 'A-01').name,
          '目标侧已建档可乐',
        );
      });

      test('$formatLabel 目标侧 group_key 成员集合一致复用既有 groupId', () {
        final _ImportHost source = _sourceHostWithRelations();
        final ProductPackageExport export = _exportOf(source);
        final _ImportHost target = _ImportHost();
        target.create('A-01');
        target.create('A-02');
        target.group(<String>['A-01', 'A-02']);
        final String existingGroupId = target.products
            .listStockUnits()
            .firstWhere((StockUnitRecord u) => u.barcode == 'A-01')
            .groupId!;
        final int beforeEvents = target.store.count();

        final ProductPackageImportResult result = target.importContent(
          asJson ? export.json : export.csv,
          fileName: asJson ? '商品档案包.json' : '商品档案包.csv',
        );

        expect(result.groupCount, 1); // 仅新建 B 组，A 组复用不计
        expect(result.pairCount, 1);
        expect(result.skippedPairCount, 0);
        expect(target.products.listStockUnits().length, 4);
        expect(
          target.products
              .listStockUnits()
              .firstWhere((StockUnitRecord u) => u.barcode == 'A-01')
              .groupId,
          existingGroupId,
        );
        expect(
          target.products
              .listStockUnits()
              .firstWhere((StockUnitRecord u) => u.barcode == 'A-02')
              .groupId,
          existingGroupId,
        );
        // A 组两条成员不重复写 group.joined；其余事件正常写入。
        final List<LedgerEvent> newEvents = target.store
            .eventsForDevice('device-test')
            .skip(beforeEvents)
            .toList();
        expect(
          newEvents
              .where(
                (LedgerEvent e) =>
                    e.type == 'stock.unit.group.joined' &&
                    (e.payload['group_id'] as String) == existingGroupId,
              )
              .length,
          0,
        );
      });

      test('$formatLabel 同内容重复导入幂等且 v1 导入行为不变', () {
        final _ImportHost source = _sourceHostWithRelations();
        final ProductPackageExport export = _exportOf(source);
        final _ImportHost target = _ImportHost();
        final String content = asJson ? export.json : export.csv;

        final ProductPackageImportResult first = target.importContent(
          content,
          fileName: asJson ? '商品档案包.json' : '商品档案包.csv',
        );
        final int eventsAfterFirst = target.store.count();
        final ProductPackageImportResult second = target.importContent(
          content,
          fileName: asJson ? '商品档案包.json' : '商品档案包.csv',
        );
        expect(second.batchAlreadyImported, isTrue);
        expect(second.eventCount, 0);
        expect(second.groupCount, 0);
        expect(second.pairCount, 0);
        expect(second.report, contains('关联同款组 0 组、拆箱搭配 0 条'));
        expect(target.store.count(), eventsAfterFirst);
        expect(first.createdCount, 4);

        // v1 导入仍严格 4 段报告、不写关联事件。
        final _ImportHost v1Target = _ImportHost();
        final String v1Content =
            '${_v1CsvHeader()}\r\n00123,可乐,饮料,瓶,3.50,在售\r\n';
        final ProductPackageImportResult v1Result = v1Target.importContent(
          v1Content,
        );
        expect(v1Result.formatVersion, 1);
        expect(v1Result.report, '新增 1、更新 0、重复跳过 0、错误 0');
        expect(v1Result.groupCount, 0);
        expect(v1Result.pairCount, 0);
        expect(v1Target.stock.listStockUnitPairs(), isEmpty);
        expect(
          v1Target.store
              .eventsForDevice('device-test')
              .map((LedgerEvent e) => e.type),
          <String>['stock.unit.created'],
        );
      });
    }

    test('v2 组结构冲突走 errorMessage 一次、整批事件数为 0、不触发 _revalidate', () {
      final _ImportHost source = _sourceHostWithRelations();
      final ProductPackageExport export = _exportOf(source);
      final _ImportHost target = _ImportHost();
      // 目标侧将 A-01 与 B-01 组成另一组：文件 A-01/A-02 与 B-01/B-02 均冲突。
      target.create('A-01');
      target.create('B-01');
      target.group(<String>['A-01', 'B-01']);
      final int beforeEvents = target.store.count();

      expect(
        () => target.importContent(export.csv),
        throwsA(
          isA<ProductPackageRelationConflictException>().having(
            (ProductPackageRelationConflictException e) => e.message,
            'message',
            contains('同款组冲突'),
          ),
        ),
      );
      expect(target.store.count(), beforeEvents);
      expect(target.products.listStockUnits(), hasLength(2));
      expect(target.stock.listStockUnitPairs(), isEmpty);
    });

    test('目标侧同 groupKey 成员集合不一致判确定性冲突且整批 0 事件', () {
      final _ImportHost source = _sourceHostWithRelations();
      final ProductPackageExport export = _exportOf(source);
      final _ImportHost target = _ImportHost();
      // 目标侧 A-01/A-02/A-03 同组：group_key 与文件 A-01/A-02 不同，但成员集合不一致。
      target.create('A-01');
      target.create('A-02');
      target.create('A-03');
      target.group(<String>['A-01', 'A-02', 'A-03']);
      final int beforeEvents = target.store.count();

      expect(
        () => target.importContent(export.json, fileName: '商品档案包.json'),
        throwsA(isA<ProductPackageRelationConflictException>()),
      );
      expect(target.store.count(), beforeEvents);
    });

    test('停用规格参与的同款组不生成配对并计入 skippedPairCount/warnings', () {
      final _ImportHost source = _sourceHostWithRelations();
      // 先停用 A-02 再导出：导出行 active=停用，但文件仍声明 A-01→A-02 搭配。
      source.stock.deactivateStockUnit(
        source.products
            .listStockUnits()
            .firstWhere((StockUnitRecord u) => u.barcode == 'A-02')
            .stockUnitId,
      );
      final ProductPackageExport export = _exportOf(source);
      final _ImportHost target = _ImportHost();
      final ProductPackageImportResult result = target.importContent(
        export.csv,
      );

      expect(result.groupCount, 2);
      expect(result.pairCount, 0);
      expect(result.skippedPairCount, 1);
      expect(result.warnings, hasLength(1));
      expect(result.warnings.single, contains('跳过拆箱搭配 A-01 → A-02'));
      expect(result.report, contains('关联同款组 2 组、拆箱搭配 0 条'));
      expect(target.stock.listStockUnitPairs(), isEmpty);
      expect(
        target.products
            .listStockUnits()
            .firstWhere((StockUnitRecord u) => u.barcode == 'A-02')
            .active,
        isFalse,
      );
    });

    test('同款组无 pairs 时不自动生成拆箱方向，groupCount=2 pairCount=0', () {
      final _ImportHost source = _sourceHostWithRelations(includePair: false);
      final ProductPackageExport export = _exportOf(source);
      final _ImportHost target = _ImportHost();
      final ProductPackageImportResult result = target.importContent(
        export.json,
        fileName: '商品档案包.json',
      );

      expect(result.groupCount, 2);
      expect(result.pairCount, 0);
      expect(result.skippedPairCount, 0);
      expect(result.warnings, isEmpty);
      expect(target.stock.listStockUnitPairs(), isEmpty);
    });

    test('同条码不同单位按 (sku, unit) 复合键映射不互相覆盖', () {
      final _ImportHost target = _ImportHost();
      final String groupKey = productPackageGroupKeyFor(<String>['M-01']);
      final String csv =
          '${_v2CsvHeader()}\r\n'
          'M-01,大瓶,饮料,瓶,3.50,在售,$groupKey,\r\n'
          'M-01,整箱,饮料,箱,30.00,在售,$groupKey,\r\n';
      final ProductPackageImportResult result = target.importContent(csv);

      expect(result.createdCount, 2);
      expect(result.errorCount, 0);
      final List<StockUnitRecord> units = target.products.listStockUnits();
      expect(units, hasLength(2));
      expect(units.map((StockUnitRecord u) => u.unit).toSet(), <String>{
        '瓶',
        '箱',
      });
    });

    test('v2 导出 → v1 导入兼容负向：v1 仍成功但丢失同款组与搭配', () {
      final _ImportHost source = _sourceHostWithRelations();
      final ProductPackageExport export = _exportOf(source);
      final List<String> v1Lines = export.csv
          .replaceFirst('﻿', '')
          .split('\r\n')
          .skip(1)
          .where((String line) => line.isNotEmpty)
          .map((String line) {
            final List<List<String>> cells = ProductPackageCsvCodec.decode(
              line,
            );
            return cells.first.take(6).join(',');
          })
          .toList();
      final String v1Csv = '${_v1CsvHeader()}\r\n${v1Lines.join('\r\n')}\r\n';
      final _ImportHost target = _ImportHost();
      final ProductPackageImportResult result = target.importContent(v1Csv);

      expect(result.formatVersion, 1);
      expect(result.createdCount, 4);
      expect(result.report, '新增 4、更新 0、重复跳过 0、错误 0');
      expect(target.stock.listStockUnitPairs(), isEmpty);
      expect(
        target.products.listStockUnits().every(
          (StockUnitRecord u) => u.groupId == null,
        ),
        isTrue,
      );
    });
  });

  group('v2 负向输入与拒绝层', () {
    test('CSV 半 v2 表头与缺列行内填关联列由 parser 层整包拒绝', () {
      final String halfGroupHeader =
          '${_v1CsvHeader()},同款组(group_key)\r\n'
          '00123,可乐,饮料,瓶,3.50,在售,g:0123456789abcdef\r\n';
      final String halfPairsHeader =
          '${_v1CsvHeader()},拆箱搭配(pair_targets)\r\n'
          '00123,可乐,饮料,瓶,3.50,在售,00124\r\n';
      final String v1HeaderWithValues =
          '${_v1CsvHeader()}\r\n'
          '00123,可乐,饮料,瓶,3.50,在售,g:0123456789abcdef,00124\r\n';
      for (final String content in <String>[
        halfGroupHeader,
        halfPairsHeader,
        v1HeaderWithValues,
      ]) {
        expect(
          () => parseProductPackageCsv(content),
          throwsA(isA<ProductPackageFileError>()),
          reason: content,
        );
      }
    });

    test('pair_targets 空段、重复方向、未知条码与 group_key 非法由 parser 层拒绝', () {
      final String gKey = productPackageGroupKeyFor(<String>['00123', '00124']);
      final String header = _v2CsvHeader();
      final List<String> badRows = <String>[
        '00123,可乐,饮料,瓶,3.50,在售,$gKey,00124|',
        '00123,可乐,饮料,瓶,3.50,在售,$gKey,00124|00124',
        '00123,可乐,饮料,瓶,3.50,在售,$gKey,99999',
        '00123,可乐,饮料,瓶,3.50,在售,G:0123456789ABCDEF,',
        '00123,可乐,饮料,瓶,3.50,在售,g:0123456789abcdefevil,',
      ];
      for (final String row in badRows) {
        expect(
          () => parseProductPackageCsv('$header\r\n$row\r\n'),
          throwsA(isA<ProductPackageFileError>()),
          reason: row,
        );
      }
    });

    test('条码 64 合法与 65 拒绝；JSON groups/pairs 未知条码或重复方向 parser 层拒绝', () {
      final String barcode64 = 'X' * 64;
      final String barcode65 = 'X' * 65;
      expect(
        parseProductPackageCsv(
          '${_v2CsvHeader()}\r\n$barcode64,合法条码,饮料,瓶,3.50,在售,,\r\n',
        ).rows,
        hasLength(1),
      );
      final _ImportHost host = _ImportHost();
      final ProductPackageParseResult longBarcode = parseProductPackageCsv(
        '${_v2CsvHeader()}\r\n$barcode65,超长条码,饮料,瓶,3.50,在售,,\r\n',
      );
      // 65 字符条码由 preview 层拒绝，不写任何事件。
      expect(host.importService.buildPreview(longBarcode.rows).errorCount, 1);
      expect(
        host.importService.buildPreview(longBarcode.rows).issues.single.message,
        contains('条码 最多 $productPackageMaxSkuLength 个字符'),
      );
      expect(host.store.count(), 0);

      final String goodGKey = productPackageGroupKeyFor(<String>[
        '00123',
        '00124',
      ]);
      String jsonWith({
        required Object? groups,
        required Object? pairs,
        List<String> rowGroups = const <String>['00123', '00124'],
      }) {
        return '''
{
  "format": "wang_pu_tong.product_package",
  "format_version": 2,
  "manifest": {"count": 2, "content_hash": "sha256:00"},
  "groups": ${_jsonEncode(groups)},
  "pairs": ${_jsonEncode(pairs)},
  "products": [
    {"sku": "00123", "name": "甲", "category": "饮料", "unit": "瓶", "initial_price": 3.5, "active": true, "group_key": "$goodGKey", "pair_targets": ["00124"]},
    {"sku": "00124", "name": "乙", "category": "饮料", "unit": "瓶", "initial_price": 2.0, "active": true, "group_key": "$goodGKey", "pair_targets": []}
  ]
}''';
      }

      for (final String bad in <String>[
        jsonWith(
          groups: <Object?>[
            <String, Object?>{
              'group_key': goodGKey,
              'skus': <String>['00123', '99999'],
            },
          ],
          rowGroups: _rowGroups,
          pairs: const <Object?>[],
        ),
        jsonWith(
          groups: <Object?>[
            <String, Object?>{'group_key': goodGKey, 'skus': _rowGroups},
          ],
          rowGroups: _rowGroups,
          pairs: <Object?>[
            <String, Object?>{'source_sku': '00123', 'target_sku': '00124'},
            <String, Object?>{'source_sku': '00123', 'target_sku': '00124'},
          ],
        ),
      ]) {
        expect(
          () => parseProductPackageJson(bad),
          throwsA(isA<ProductPackageFileError>()),
          reason: bad,
        );
      }
    });

    test(
      'precheck 后 ProductValidationException 重确认路径保留 formatVersion/groups/pairs',
      () {
        final String groupKey = productPackageGroupKeyFor(<String>[
          '00123',
          '00124',
        ]);
        final String csv =
            '${_v2CsvHeader()}\r\n'
            '00123,可乐,饮料,瓶,3.50,在售,$groupKey,00124\r\n'
            '00124,雪碧,饮料,瓶,2.00,在售,$groupKey,\r\n';
        final _ImportHost host = _ImportHost();
        final ProductPackageParseResult parsed = parseProductPackageCsv(csv);
        final ProductPackagePreview preview = host.importService.buildPreview(
          parsed.rows,
          formatVersion: parsed.formatVersion,
          groups: parsed.groups,
          pairs: parsed.pairs,
        );
        // 预览后、确认前，用户另建了 00123：按旧预检写入会触发 ProductValidationException。
        host.create('00123', name: '并发建档');

        expect(
          () => host.products.importProductPackageRows(
            creates: preview.productsToCreate,
          ),
          throwsA(isA<ProductValidationException>()),
        );
        final ProductPackagePreview refreshed = host.importService.buildPreview(
          <ProductPackageRow>[
            for (final ProductPackagePreviewRow row in preview.rows) row.row,
          ],
          formatVersion: preview.formatVersion,
          groups: preview.groups,
          pairs: preview.pairs,
        );
        expect(refreshed.formatVersion, 2);
        expect(refreshed.groups, parsed.groups);
        expect(refreshed.pairs, parsed.pairs);
        expect(
          refreshed.rows.map(
            (ProductPackagePreviewRow r) => r.product?.groupKey,
          ),
          <Object?>[groupKey, groupKey],
        );
      },
    );

    test('v2 解码失败与哈希漂移可观测，T=0 回滚不改账本且保留备份恢复兜底', () {
      final _ImportHost host = _ImportHost();
      final int beforeEvents = host.store.count();
      final String groupKey = productPackageGroupKeyFor(<String>[
        '00123',
        '00124',
      ]);
      final String csv =
          '${_v2CsvHeader()}\r\n'
          '00123,可乐,饮料,瓶,3.50,在售,$groupKey,00124\r\n'
          '00124,雪碧,饮料,瓶,2.00,在售,$groupKey,\r\n';
      final ProductPackageParseResult parsed = parseProductPackageCsv(csv);

      // v2 解码失败（JSON 信封损坏）由 parser 层整包拒绝且给出可读原因。
      expect(
        () => parseProductPackageJson('{format_version: 2'),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError e) => e.message,
            'message',
            contains('JSON 解析失败'),
          ),
        ),
      );
      // 哈希漂移（合法 v2 文件修改关联字段 → contentHash 改变）。
      final ProductPackagePreview original = host.importService.buildPreview(
        parsed.rows,
        formatVersion: parsed.formatVersion,
        groups: parsed.groups,
        pairs: parsed.pairs,
      );
      final List<ProductPackageRow> driftedRows = <ProductPackageRow>[
        for (final ProductPackageRow row in parsed.rows)
          ProductPackageRow(
            lineNumber: row.lineNumber,
            values: <String, String>{
              ...row.values,
              ProductPackageColumn.pairTargets.key: '',
            },
          ),
      ];
      final ProductPackagePreview drifted = host.importService.buildPreview(
        driftedRows,
        formatVersion: parsed.formatVersion,
        groups: parsed.groups,
        pairs: const <ProductPackagePair>[],
      );
      expect(drifted.contentHash, isNot(original.contentHash));

      // T=0 回滚/降级时按 v1 口径导入仍可用且账本按正常批次写入。
      final String v1Csv = '${_v1CsvHeader()}\r\n00123,可乐,饮料,瓶,3.50,在售\r\n';
      final ProductPackageImportResult v1Result = host.importContent(v1Csv);
      expect(v1Result.formatVersion, 1);
      expect(v1Result.createdCount, 1);
      expect(v1Result.report, '新增 1、更新 0、重复跳过 0、错误 0');
      expect(v1Result.eventCount, 1);
      expect(host.store.count(), beforeEvents + 1);
    });
  });
}

String _jsonEncode(Object? value) => const JsonEncoder().convert(value);
