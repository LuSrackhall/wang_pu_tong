import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/product_package/data/product_package_import_service.dart';
import 'package:pos_app/features/product_package/domain/product_package_csv_codec.dart';
import 'package:pos_app/features/product_package/domain/product_package_models.dart';
import 'package:pos_app/features/product_package/domain/product_package_preview.dart';
import 'package:pos_app/features/product_package/domain/product_package_spec.dart';
import 'package:pos_app/features/products/data/product_repository.dart';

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
}) {
  return ProductPackageRow(
    lineNumber: lineNumber,
    values: <String, String>{
      ProductPackageColumn.sku.key: sku,
      ProductPackageColumn.name.key: name,
      ProductPackageColumn.category.key: category,
      ProductPackageColumn.unit.key: unit,
      ProductPackageColumn.initialPrice.key: price,
      ProductPackageColumn.active.key: active,
    },
  );
}

void main() {
  group('ProductPackageImportService 确认导入', () {
    test('新增与更新同批 appendBatch 写 product.created / product.updated', () {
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
      expect(events, hasLength(4));
      final batchEvents = events.sublist(2);
      expect(batchEvents.map((LedgerEvent event) => event.type), <String>[
        'product.created',
        'product.updated',
      ]);
      // 同批 seq 连续、HLC 串行递增。
      expect(batchEvents[0].seq + 1, batchEvents[1].seq);
      expect(batchEvents[1].hlc.compareTo(batchEvents[0].hlc), greaterThan(0));

      final updatedEvent = batchEvents[1];
      expect(updatedEvent.payload['product_id'], existing.productId);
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

    test('导入绝不改 current_price、不产生 price.changed', () {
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

      final product = repository.listProducts().single;
      expect(product.productId, existing.productId);
      expect(product.currentPrice, Money.fromYuan(10));
      expect(product.name, '可口可乐 500ml');

      final types = store
          .eventsForDevice('device-test')
          .map((LedgerEvent event) => event.type);
      expect(types, isNot(contains('price.changed')));
      expect(repository.priceHistory(product.productId), isEmpty);
    });

    test('新增行状态为停用时同批补 product.updated 并计入 eventCount', () {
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
        'product.created',
        'product.updated',
      ]);
      final productId = events.first.payload['product_id'];
      final updated = events.last;
      expect(updated.payload['product_id'], productId);
      final changedFields = updated.payload['changed_fields']! as List<Object?>;
      expect(
        changedFields.any(
          (Object? entry) =>
              entry is Map && entry['active'] == false && entry.length == 1,
        ),
        isTrue,
      );

      final product = repository.listProducts().single;
      expect(product.active, isFalse);
      expect(product.currentPrice, Money.fromYuan(2));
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
      expect(repository.listProducts(), isEmpty);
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
      expect(repository.listProducts(), hasLength(1));
      expect(repository.listProducts().single.name, '并发建档');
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
      expect(repository.listProducts(), hasLength(1));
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
      expect(records[1], <String>['3', 'SKU/条码 必填']);
    });
  });
}
