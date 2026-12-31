/// 商品档案包确认导入：预检快照、批次幂等与事件账本批量写入。
library;

import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../backup/data/backup_file_service.dart';
import '../../products/data/product_repository.dart';
import '../domain/product_package_models.dart';
import '../domain/product_package_preview.dart';
import '../domain/product_package_spec.dart';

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
    this.formatVersion = 1,
    this.groupCount = 0,
    this.pairCount = 0,
    this.skippedPairCount = 0,
    this.warnings = const <String>[],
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

  /// 导入档案包的格式版本（1 或 2）。
  final int formatVersion;

  /// 本批写入成员关联的同款组数量（成员集合一致复用既有组时不重复计数）。
  final int groupCount;

  /// 本批实际写入 `stock.unit.pair.created` 的拆箱搭配条数。
  final int pairCount;

  /// 因端点未映射、停用或未同组而跳过的拆箱搭配方向条数。
  final int skippedPairCount;

  /// 跳过搭配的逐条原因说明。
  final List<String> warnings;

  /// 面向用户的结果报告文本（v1 保持原 4 段文案，v2 追加关联计数）。
  String get report {
    final String base =
        '新增 $createdCount、更新 $updatedCount、重复跳过 $duplicateSkipCount、错误 $errorCount';
    if (formatVersion < 2) {
      return base;
    }
    return '$base\n关联同款组 $groupCount 组、拆箱搭配 $pairCount 条';
  }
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
    int? formatVersion,
    List<ProductPackageGroup> groups = const <ProductPackageGroup>[],
    List<ProductPackagePair> pairs = const <ProductPackagePair>[],
  }) {
    final List<StockUnitRecord> existingUnits = _repository.listStockUnits();
    return ProductPackagePreview.build(
      rows: rows,
      existingProducts: <ProductPackageExistingProduct>[
        for (final StockUnitRecord unit in existingUnits)
          ProductPackageExistingProduct(
            sku: unit.barcode,
            groupId: unit.groupId,
            active: unit.active,
          ),
      ],
      existingAction: existingAction,
      importedBatchHashes: _importedContentHashes(),
      formatVersion: formatVersion,
      groups: groups,
      pairs: pairs,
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
    final int formatVersion = fresh.formatVersion;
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
        formatVersion: formatVersion,
      );
    }

    final ProductPackageImportWriteResult write = _repository
        .importProductPackageRows(
          creates: fresh.productsToCreate,
          updates: fresh.productsToUpdate,
          operatorId: operatorId,
          relations: ProductPackageRelationImport(
            formatVersion: formatVersion,
            groups: fresh.groups,
            pairs: fresh.pairs,
            rowUnits: <(String sku, String unit)>[
              for (final ProductPackagePreviewRow row in fresh.rows)
                if (!row.isError)
                  (
                    row.product?.sku ??
                        row.row.value(ProductPackageColumn.sku) ??
                        '',
                    row.product?.unit ??
                        row.row.value(ProductPackageColumn.unit) ??
                        '',
                  ),
            ],
          ),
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
      formatVersion: formatVersion,
      groupCount: write.groupCount,
      pairCount: write.pairCount,
      skippedPairCount: write.skippedPairCount,
      warnings: write.warnings,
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
    final List<StockUnitRecord> existingUnits = _repository.listStockUnits();
    return ProductPackagePreview.build(
      rows: preview.rows.map((ProductPackagePreviewRow row) => row.row),
      existingProducts: <ProductPackageExistingProduct>[
        for (final StockUnitRecord unit in existingUnits)
          ProductPackageExistingProduct(
            sku: unit.barcode,
            groupId: unit.groupId,
            active: unit.active,
          ),
      ],
      existingAction: preview.existingAction,
      importedBatchHashes: _importedContentHashes(),
      formatVersion: preview.formatVersion,
      groups: preview.groups,
      pairs: preview.pairs,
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
