/// 商品档案包纯内存预检：新增/已存在/重复/错误四类计数 + 逐行原因。
///
/// 预检只读解析结果与现有商品快照，不写库、不读文件。
library;

import 'product_package_csv_codec.dart';
import 'product_package_models.dart';
import 'product_package_spec.dart';
import 'product_package_validator.dart';

/// 错误明细 CSV 的表头列（列至少「行号」「原因」）。
const List<String> productPackageErrorDetailCsvColumns = <String>['行号', '原因'];

/// 与现有商品重复时的处理方式。
enum ProductPackageExistingAction {
  /// 默认：已存在，跳过。
  skip,

  /// 更新已有资料（只更新 name/category/unit）。
  update,
}

/// 预检对单行的判类。
enum ProductPackagePreviewOutcome { added, existing, duplicate, error }

/// 现有商品的只读快照，供预检判断「已存在」。
///
/// 与账本 `ProductRecord` 解耦：导入服务负责把投影记录映射成该快照。
class ProductPackageExistingProduct {
  const ProductPackageExistingProduct({
    required this.sku,
    this.groupId,
    this.active = true,
  });

  final String sku;
  final String? groupId;
  final bool active;

  /// 去重键：sku.trim，区分大小写。
  String get dedupeKey => sku.trim();
}

/// 预检中的一行：原始行 + 判类 + 可读原因。
class ProductPackagePreviewRow {
  const ProductPackagePreviewRow({
    required this.row,
    required this.outcome,
    this.product,
    this.reason = '',
    this.duplicateOfLine,
  });

  final ProductPackageRow row;
  final ProductPackagePreviewOutcome outcome;

  /// 规范化商品；仅 [outcome] 为新增/已存在/重复时非空。
  final ProductPackageProduct? product;

  /// 可读原因（不含「第 N 行：」前缀）。
  final String reason;

  /// 同文件重复时指向的首次有效行号。
  final int? duplicateOfLine;

  bool get isAdded => outcome == ProductPackagePreviewOutcome.added;
  bool get isExisting => outcome == ProductPackagePreviewOutcome.existing;
  bool get isDuplicate => outcome == ProductPackagePreviewOutcome.duplicate;
  bool get isError => outcome == ProductPackagePreviewOutcome.error;
}

/// 纯内存预检结果。
class ProductPackagePreview {
  const ProductPackagePreview._({
    required this.rows,
    required this.existingAction,
    required this.contentHash,
    required this.batchId,
    required this.newCount,
    required this.existingCount,
    required this.duplicateCount,
    required this.errorCount,
    required this.formatVersion,
    required this.groups,
    required this.pairs,
    required bool batchAlreadyImported,
    required List<ProductPackageProduct> productsToCreate,
    required List<ProductPackageProduct> productsToUpdate,
    required List<ProductPackageIssue> issues,
    required Map<String, ProductPackageExistingProduct> existingBySku,
  }) : _batchAlreadyImported = batchAlreadyImported,
       _productsToCreate = productsToCreate,
       _productsToUpdate = productsToUpdate,
       _issues = issues,
       _existingBySku = existingBySku;

  /// 对解析结果做预检。
  ///
  /// [existingProducts] 为当前店铺商品快照；[existingAction] 决定已存在行的处理；
  /// [importedBatchHashes] 为已导入批次的内容哈希集合，命中则整批判为重复
  /// （content_hash 批次去重，与条码业务去重双保险）。
  /// [formatVersion] / [groups] / [pairs] 来自解析结果；未显式传 [formatVersion] 时
  /// 按行是否携带 v2 列推断，v1 六键行的哈希保持原口径不变。
  factory ProductPackagePreview.build({
    required Iterable<ProductPackageRow> rows,
    Iterable<ProductPackageExistingProduct> existingProducts =
        const <ProductPackageExistingProduct>[],
    ProductPackageExistingAction existingAction =
        ProductPackageExistingAction.skip,
    Iterable<String> importedBatchHashes = const <String>[],
    int? formatVersion,
    List<ProductPackageGroup>? groups,
    List<ProductPackagePair>? pairs,
  }) {
    final List<ProductPackageRow> rowList = rows.toList(growable: false);
    final Map<String, ProductPackageExistingProduct> existingBySku =
        <String, ProductPackageExistingProduct>{
          for (final ProductPackageExistingProduct product in existingProducts)
            product.dedupeKey: product,
        };
    final int resolvedFormatVersion =
        formatVersion ?? _inferFormatVersion(rowList);
    final List<ProductPackageGroup> resolvedGroups =
        List<ProductPackageGroup>.unmodifiable(
          groups ?? const <ProductPackageGroup>[],
        );
    final List<ProductPackagePair> resolvedPairs =
        List<ProductPackagePair>.unmodifiable(
          pairs ?? const <ProductPackagePair>[],
        );

    // 内容哈希只取决于文件内容：所有字段合法的规范化商品行，按文件行序。
    final List<ProductPackageProduct> canonicalRows = <ProductPackageProduct>[
      for (final ProductPackageRow row in rowList)
        if (validateProductPackageRow(row).product != null)
          _canonicalProduct(
            validateProductPackageRow(row),
            resolvedFormatVersion,
          ),
    ];
    final String contentHash = computeProductPackageContentHash(canonicalRows);
    final String batchId = productPackageBatchId(contentHash);
    final bool batchAlreadyImported = importedBatchHashes.contains(contentHash);

    return _classify(
      rows: rowList,
      existingBySku: existingBySku,
      existingAction: existingAction,
      contentHash: contentHash,
      batchId: batchId,
      batchAlreadyImported: batchAlreadyImported,
      formatVersion: resolvedFormatVersion,
      groups: resolvedGroups,
      pairs: resolvedPairs,
    );
  }

  final List<ProductPackagePreviewRow> rows;
  final ProductPackageExistingAction existingAction;

  /// 文件级内容哈希（规范化商品行的 canonical JSON sha256）。
  final String contentHash;

  /// 由内容哈希派生的批次 ID：`product-import-<sha256 前 16 位>`。
  final String batchId;

  final int newCount;
  final int existingCount;
  final int duplicateCount;
  final int errorCount;

  /// 预检对应档案包的格式版本（1 或 2）。
  final int formatVersion;

  /// v2 规范化同款组（由 parser 产出后透传）。
  final List<ProductPackageGroup> groups;

  /// v2 规范化拆箱搭配方向（由 parser 产出后透传）。
  final List<ProductPackagePair> pairs;

  final bool _batchAlreadyImported;
  final List<ProductPackageProduct> _productsToCreate;
  final List<ProductPackageProduct> _productsToUpdate;
  final List<ProductPackageIssue> _issues;
  final Map<String, ProductPackageExistingProduct> _existingBySku;

  /// 现有商品快照（key 为 sku），含 groupId/active 供预检提示使用。
  Map<String, ProductPackageExistingProduct> get existingBySku =>
      Map<String, ProductPackageExistingProduct>.unmodifiable(_existingBySku);

  /// 该文件内容是否已作为某个批次导入过。
  bool get batchAlreadyImported => _batchAlreadyImported;

  /// 将新建的商品行。
  List<ProductPackageProduct> get productsToCreate => _productsToCreate;

  /// 将更新的商品行（仅 [existingAction] 为 update 时非空）。
  List<ProductPackageProduct> get productsToUpdate => _productsToUpdate;

  /// 逐行错误（供错误明细 CSV）。
  List<ProductPackageIssue> get issues => _issues;

  /// 结果报告中的「更新」数。
  int get updateCount =>
      existingAction == ProductPackageExistingAction.update ? existingCount : 0;

  /// 结果报告中的「重复跳过」数：同文件重复 + 已存在跳过。
  int get duplicateSkipCount =>
      duplicateCount +
      (existingAction == ProductPackageExistingAction.skip ? existingCount : 0);

  /// 是否有可导入行。
  bool get hasImportableRows =>
      _productsToCreate.isNotEmpty || _productsToUpdate.isNotEmpty;

  /// 切换已存在行的处理方式；只重算分类与计数，不重新解析/读文件。
  ProductPackagePreview withExistingAction(
    ProductPackageExistingAction action,
  ) {
    if (action == existingAction) {
      return this;
    }
    return _classify(
      rows: rows.map((ProductPackagePreviewRow previewRow) => previewRow.row),
      existingBySku: _existingBySku,
      existingAction: action,
      contentHash: contentHash,
      batchId: batchId,
      batchAlreadyImported: _batchAlreadyImported,
      formatVersion: formatVersion,
      groups: groups,
      pairs: pairs,
    );
  }

  static ProductPackagePreview _classify({
    required Iterable<ProductPackageRow> rows,
    required Map<String, ProductPackageExistingProduct> existingBySku,
    required ProductPackageExistingAction existingAction,
    required String contentHash,
    required String batchId,
    required bool batchAlreadyImported,
    required int formatVersion,
    required List<ProductPackageGroup> groups,
    required List<ProductPackagePair> pairs,
  }) {
    final List<ProductPackagePreviewRow> previewRows =
        <ProductPackagePreviewRow>[];
    final Map<String, int> firstValidLineBySkuUnit = <String, int>{};
    final List<ProductPackageProduct> productsToCreate =
        <ProductPackageProduct>[];
    final List<ProductPackageProduct> productsToUpdate =
        <ProductPackageProduct>[];
    final List<ProductPackageIssue> issues = <ProductPackageIssue>[];
    int newCount = 0;
    int existingCount = 0;
    int duplicateCount = 0;
    int errorCount = 0;

    for (final ProductPackageRow row in rows) {
      final ProductPackageRowValidation validation = validateProductPackageRow(
        row,
      );
      if (!validation.isValid) {
        errorCount++;
        issues.addAll(validation.issues);
        previewRows.add(
          ProductPackagePreviewRow(
            row: row,
            outcome: ProductPackagePreviewOutcome.error,
            reason: validation.reason,
          ),
        );
        continue;
      }

      final ProductPackageProduct product = _canonicalProduct(
        validation,
        formatVersion,
      );
      final String duplicateKey = '${product.sku}\u0000${product.unit}';
      final int? firstLine = firstValidLineBySkuUnit[duplicateKey];
      if (firstLine != null) {
        duplicateCount++;
        previewRows.add(
          ProductPackagePreviewRow(
            row: row,
            outcome: ProductPackagePreviewOutcome.duplicate,
            product: product,
            reason: '重复（文件内第 $firstLine 行）',
            duplicateOfLine: firstLine,
          ),
        );
        continue;
      }

      final bool isExisting = existingBySku.containsKey(product.sku);
      if (!isExisting && !validation.initialPriceProvided) {
        errorCount++;
        final ProductPackageIssue issue = ProductPackageIssue(
          lineNumber: row.lineNumber,
          message: '初始售价 必填（新增行）',
        );
        issues.add(issue);
        previewRows.add(
          ProductPackagePreviewRow(
            row: row,
            outcome: ProductPackagePreviewOutcome.error,
            product: product,
            reason: issue.message,
          ),
        );
        continue;
      }

      firstValidLineBySkuUnit[duplicateKey] = row.lineNumber;

      if (batchAlreadyImported) {
        duplicateCount++;
        previewRows.add(
          ProductPackagePreviewRow(
            row: row,
            outcome: ProductPackagePreviewOutcome.duplicate,
            product: product,
            reason: '重复（该文件已导入）',
            duplicateOfLine: row.lineNumber,
          ),
        );
        continue;
      }

      if (isExisting) {
        existingCount++;
        final bool willUpdate =
            existingAction == ProductPackageExistingAction.update;
        if (willUpdate) {
          productsToUpdate.add(product);
        }
        previewRows.add(
          ProductPackagePreviewRow(
            row: row,
            outcome: ProductPackagePreviewOutcome.existing,
            product: product,
            reason: willUpdate ? '已存在，将更新已有资料' : '已存在，跳过',
          ),
        );
        continue;
      }

      newCount++;
      productsToCreate.add(product);
      previewRows.add(
        ProductPackagePreviewRow(
          row: row,
          outcome: ProductPackagePreviewOutcome.added,
          product: product,
          reason: '新增',
        ),
      );
    }

    return ProductPackagePreview._(
      rows: List<ProductPackagePreviewRow>.unmodifiable(previewRows),
      existingAction: existingAction,
      contentHash: contentHash,
      batchId: batchId,
      newCount: newCount,
      existingCount: existingCount,
      duplicateCount: duplicateCount,
      errorCount: errorCount,
      batchAlreadyImported: batchAlreadyImported,
      productsToCreate: List<ProductPackageProduct>.unmodifiable(
        productsToCreate,
      ),
      productsToUpdate: List<ProductPackageProduct>.unmodifiable(
        productsToUpdate,
      ),
      issues: List<ProductPackageIssue>.unmodifiable(issues),
      formatVersion: formatVersion,
      groups: groups,
      pairs: pairs,
      existingBySku: Map<String, ProductPackageExistingProduct>.unmodifiable(
        existingBySku,
      ),
    );
  }

  static int _inferFormatVersion(List<ProductPackageRow> rows) {
    for (final ProductPackageRow row in rows) {
      if (row.values.containsKey(ProductPackageColumn.groupKey.key) ||
          row.values.containsKey(ProductPackageColumn.pairTargets.key)) {
        return 2;
      }
    }
    return 1;
  }

  static ProductPackageProduct _canonicalProduct(
    ProductPackageRowValidation validation,
    int formatVersion,
  ) {
    final ProductPackageProduct base = validation.product!;
    final bool isV2 = formatVersion == 2;
    return ProductPackageProduct(
      sku: base.sku,
      name: base.name,
      category: base.category,
      unit: base.unit,
      initialPrice: base.initialPrice,
      active: base.active,
      formatVersion: formatVersion,
      groupKey: isV2 ? validation.groupKey : null,
      pairTargets: isV2 ? validation.pairTargets : const <String>[],
    );
  }

  /// 预检有错误行时「下载错误明细 CSV」的文本：列「行号」「原因」。
  ///
  /// 逐行取预检判为错误的行，原因与预检的逐行原因一致，可外部核对。
  String buildErrorDetailCsv() {
    return '﻿${ProductPackageCsvCodec.encode(<List<String>>[
      productPackageErrorDetailCsvColumns,
      for (final ProductPackagePreviewRow row in rows)
        if (row.isError) <String>[row.row.lineNumber.toString(), row.reason],
    ])}';
  }
}
