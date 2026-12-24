/// 商品档案包确认导入：预检快照、批次幂等与事件账本批量写入。
library;

import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../backup/data/backup_file_service.dart';
import '../../products/data/product_repository.dart';
import '../domain/product_package_models.dart';
import '../domain/product_package_preview.dart';

/// 导入批次来源前缀（`商品档案包:<文件名>`）。
const String productPackageImportSourcePrefix = '商品档案包';

/// 错误明细 CSV 的默认文件名。
const String productPackageErrorDetailCsvFileName = '商品档案包_错误明细.csv';

/// 构造导入批次来源文本：`商品档案包:<文件名>`。
String productPackageImportSourceForFile(String fileName) =>
    '$productPackageImportSourcePrefix:$fileName';

/// 一次确认导入的结果报告：「新增 X、更新 Y、重复跳过 Z、错误 W」。
class ProductPackageImportResult {
  const ProductPackageImportResult({
    required this.createdCount,
    required this.updatedCount,
    required this.duplicateSkipCount,
    required this.errorCount,
    required this.eventCount,
    required this.batchId,
    required this.contentHash,
    required this.batchAlreadyImported,
    this.errorLines = const <ProductPackageIssue>[],
  });

  /// 新增商品数。
  final int createdCount;

  /// 更新商品数（切换「更新已有资料」时非空）。
  final int updatedCount;

  /// 重复跳过数（同文件重复 + 已存在跳过）。
  final int duplicateSkipCount;

  /// 错误行数。
  final int errorCount;

  /// 实际写入的事件数。
  final int eventCount;

  /// 批次 ID（`product-import-<sha256 前16位>`）。
  final String batchId;

  /// 文件内容哈希。
  final String contentHash;

  /// 该文件是否因已导入过而整批跳过。
  final bool batchAlreadyImported;

  /// 错误明细（供错误明细 CSV）。
  final List<ProductPackageIssue> errorLines;

  /// 面向用户的结果报告文本。
  String get report =>
      '新增 $createdCount、更新 $updatedCount、重复跳过 $duplicateSkipCount、错误 $errorCount';
}

/// 商品档案包确认导入服务。
///
/// 负责把预检结果落到事件账本：新增行走 `stock.unit.created`、更新行走
/// `stock.unit.updated`，同批 `appendBatch` 单事务；按 `content_hash` 幂等，
/// 同内容文件重复导入直接返回「新增 0、全重复」，不写任何事件。
class ProductPackageImportService {
  ProductPackageImportService({
    required SqliteEventStore eventStore,
    required ProductRepository repository,
    DateTime Function()? clock,
  }) : _eventStore = eventStore,
       _repository = repository,
       _clock = clock ?? DateTime.now;

  final SqliteEventStore _eventStore;
  final ProductRepository _repository;
  final DateTime Function() _clock;

  /// 构造预检所需的现有商品快照与已导入批次哈希。
  ProductPackagePreview buildPreview(
    Iterable<ProductPackageRow> rows, {
    ProductPackageExistingAction existingAction =
        ProductPackageExistingAction.skip,
  }) {
    return ProductPackagePreview.build(
      rows: rows,
      existingProducts: <ProductPackageExistingProduct>[
        for (final StockUnitRecord unit in _repository.listStockUnits())
          ProductPackageExistingProduct(sku: unit.barcode),
      ],
      existingAction: existingAction,
      importedBatchHashes: _importedContentHashes(),
    );
  }

  /// 切换已存在行处理方式，只重算分类与计数（不重新解析/读文件）。
  ProductPackagePreview withExistingAction(
    ProductPackagePreview preview,
    ProductPackageExistingAction existingAction,
  ) {
    return preview.withExistingAction(existingAction);
  }

  /// 确认导入：提交前重新预检，再同批写入事件并记录导入批次。
  ///
  /// [source] 为导入来源（如 `商品档案包:<文件名>`）；[fileName] 可替代它
  /// 生成 `商品档案包:<文件名>` 来源。[importedAt] 不传时取服务时钟。批次
  /// ID 与内容哈希来自 [preview]。重复导入同一内容时返回「新增 0、全重复」
  /// 且不写任何事件。
  ProductPackageImportResult confirmImport(
    ProductPackagePreview preview, {
    String? source,
    String? fileName,
    String? operatorId,
    DateTime? importedAt,
  }) {
    final ProductPackagePreview fresh = _revalidate(preview);
    if (fresh.batchAlreadyImported) {
      return ProductPackageImportResult(
        createdCount: 0,
        updatedCount: 0,
        duplicateSkipCount: fresh.newCount + fresh.duplicateSkipCount,
        errorCount: fresh.errorCount,
        eventCount: 0,
        batchId: fresh.batchId,
        contentHash: fresh.contentHash,
        batchAlreadyImported: true,
        errorLines: fresh.issues,
      );
    }

    final ProductPackageImportWriteResult write = _repository
        .importProductPackageRows(
          creates: fresh.productsToCreate,
          updates: fresh.productsToUpdate,
          operatorId: operatorId,
        );

    _eventStore.recordImportBatch(
      batchId: fresh.batchId,
      source:
          source ??
          (fileName == null || fileName.isEmpty
              ? productPackageImportSourcePrefix
              : productPackageImportSourceForFile(fileName)),
      eventCount: write.eventCount,
      duplicateCount: fresh.duplicateSkipCount,
      contentHash: fresh.contentHash,
      importedAt: importedAt ?? _clock(),
    );

    return ProductPackageImportResult(
      createdCount: write.createdCount,
      updatedCount: write.updatedCount,
      duplicateSkipCount: fresh.duplicateSkipCount,
      errorCount: fresh.errorCount,
      eventCount: write.eventCount,
      batchId: fresh.batchId,
      contentHash: fresh.contentHash,
      batchAlreadyImported: false,
      errorLines: fresh.issues,
    );
  }

  /// 已导入批次的内容哈希集合，供 content_hash 批次去重。
  Set<String> _importedContentHashes() {
    return <String>{
      for (final ImportBatchRecord record in _eventStore.importBatches(
        limit: 10000,
      ))
        if (record.contentHash != null && record.contentHash!.isNotEmpty)
          record.contentHash!,
    };
  }

  /// 用最新投影与已导入批次重新预检，防止预览后数据变化。
  ProductPackagePreview _revalidate(ProductPackagePreview preview) {
    return ProductPackagePreview.build(
      rows: preview.rows.map((ProductPackagePreviewRow row) => row.row),
      existingProducts: <ProductPackageExistingProduct>[
        for (final StockUnitRecord unit in _repository.listStockUnits())
          ProductPackageExistingProduct(sku: unit.barcode),
      ],
      existingAction: preview.existingAction,
      importedBatchHashes: _importedContentHashes(),
    );
  }
}

/// 预检有错误行时「下载错误明细 CSV」：经 BackupFileService.saveExport 保存。
///
/// 列「行号」「原因」与预检逐行原因一致；返回保存后的文件路径。
Future<String> saveProductPackageErrorDetailCsv(
  ProductPackagePreview preview,
  BackupFileService fileService, {
  String fileName = productPackageErrorDetailCsvFileName,
}) {
  return fileService.saveExport(fileName, preview.buildErrorDetailCsv());
}
