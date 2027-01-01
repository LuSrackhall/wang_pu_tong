/// 商品档案包导出：把当前商品资料打包为可往返的 CSV / JSON 信封。
library;

import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';

import '../../../app/app_info.dart';
import 'product_package_csv_codec.dart';
import 'product_package_models.dart';
import 'product_package_spec.dart';

/// 导出前必须向用户展示的提示语。
const String productPackageExportWarning = '档案包含商品名称与售价，请确认分享对象';

/// 导出范围。
enum ProductPackageExportScope {
  /// 全量（默认，含停用商品，状态列标明）。
  all,

  /// 当前商品页筛选结果（由调用方传入 [ProductPackageExporter] 的过滤谓词）。
  currentFilter,

  /// 当前选中商品（按 groupId / stockUnitId 过滤）。
  selected,
}

/// 一次导出的产物：规范化商品、manifest、CSV 文本与 JSON 信封。
class ProductPackageExport {
  const ProductPackageExport({
    required this.products,
    required this.manifest,
    required this.csv,
    required this.json,
    this.groups = const <ProductPackageGroup>[],
    this.pairs = const <ProductPackagePair>[],
  });

  /// 规范化商品行（按 sku 排序）。
  final List<ProductPackageProduct> products;

  /// 导出 manifest（含 exported_at / app_version / count / content_hash）。
  final ProductPackageManifest manifest;

  /// UTF-8 带 BOM 的 CSV 文本（主格式）。
  final String csv;

  /// 同字段 JSON 信封文本。
  final String json;

  /// 导出范围内完整保留的同款组。
  final List<ProductPackageGroup> groups;

  /// 导出范围内完整保留的拆箱搭配方向（双端均在范围内且 active）。
  final List<ProductPackagePair> pairs;

  /// 导出商品数量。
  int get count => products.length;
}

/// 按店铺 ID 生成文件名中的店铺短标识（前 8 位，缺省「店铺」）。
String productPackageStoreLabel(String? storeId) {
  final String trimmed = (storeId ?? '').trim();
  if (trimmed.isEmpty) {
    return '店铺';
  }
  return trimmed.length <= 8 ? trimmed : trimmed.substring(0, 8);
}

/// 构建商品档案包导出。
///
/// [allUnits] 传入 `ProductRepository.listStockUnits()`（含停用商品）。
/// [pairs] 传入全店拆箱搭配（导出侧内部再按 `active` 与范围裁剪）。
/// [scope] 决定范围：全量 / 当前筛选（需 [filter]）/ 选中（需 [selectedProductIds]）。
/// [now] 与 [appVersion] 可注入以便测试；默认取当前 UTC 时间与 [AppInfo.version]。
ProductPackageExport buildProductPackageExport(
  List<StockUnitRecord> allUnits, {
  ProductPackageExportScope scope = ProductPackageExportScope.all,
  bool Function(StockUnitRecord unit)? filter,
  Set<String> selectedStockUnitIds = const <String>{},
  List<StockUnitPairRecord> pairs = const <StockUnitPairRecord>[],
  DateTime? now,
  String appVersion = AppInfo.version,
}) {
  final Iterable<StockUnitRecord> selected = switch (scope) {
    ProductPackageExportScope.all => allUnits,
    ProductPackageExportScope.currentFilter =>
      filter == null ? allUnits : allUnits.where(filter),
    ProductPackageExportScope.selected => allUnits.where(
      (StockUnitRecord unit) => selectedStockUnitIds.contains(unit.stockUnitId),
    ),
  };

  final List<StockUnitRecord> ordered = selected.toList(growable: false)
    ..sort((StockUnitRecord a, StockUnitRecord b) {
      final int byBarcode = a.barcode.compareTo(b.barcode);
      if (byBarcode != 0) {
        return byBarcode;
      }
      final int byName = a.name.compareTo(b.name);
      return byName != 0 ? byName : a.stockUnitId.compareTo(b.stockUnitId);
    });

  final Map<String, StockUnitRecord> stockUnitById = <String, StockUnitRecord>{
    for (final StockUnitRecord unit in allUnits) unit.stockUnitId: unit,
  };
  final Set<String> selectedStockUnits = <String>{
    for (final StockUnitRecord unit in ordered) unit.stockUnitId,
  };

  // 全店组归属：仅当组内全部成员 stockUnitId 都在所选集合内才保留。
  final Map<String, List<StockUnitRecord>> allGroupMembers =
      <String, List<StockUnitRecord>>{};
  for (final StockUnitRecord unit in allUnits) {
    final String? groupId = unit.groupId;
    if (groupId != null && groupId.isNotEmpty) {
      allGroupMembers.putIfAbsent(groupId, () => <StockUnitRecord>[]).add(unit);
    }
  }
  final Map<String, String> retainedGroupKeyByGroupId = <String, String>{};
  final Map<String, Set<String>> skusByRetainedGroupKey =
      <String, Set<String>>{};
  for (final MapEntry<String, List<StockUnitRecord>> entry
      in allGroupMembers.entries) {
    final List<StockUnitRecord> members = entry.value;
    final bool allInScope = members.every(
      (StockUnitRecord member) =>
          selectedStockUnits.contains(member.stockUnitId),
    );
    if (!allInScope) {
      continue;
    }
    final Set<String> memberBarcodes = <String>{
      for (final StockUnitRecord member in members) member.barcode,
    };
    final String groupKey = productPackageGroupKeyFor(memberBarcodes);
    retainedGroupKeyByGroupId[entry.key] = groupKey;
    skusByRetainedGroupKey
        .putIfAbsent(groupKey, () => <String>{})
        .addAll(memberBarcodes);
  }

  // 搭配裁剪：仅 pair.active 且双端均在所选集合内；按源条码聚合排序去重目标条码。
  final Map<String, Set<String>> targetsBySourceSku = <String, Set<String>>{};
  final Set<String> seenPairDirections = <String>{};
  final List<ProductPackagePair> exportedPairs = <ProductPackagePair>[];
  for (final StockUnitPairRecord pair in pairs) {
    if (!pair.active) {
      continue;
    }
    if (!selectedStockUnits.contains(pair.sourceStockUnitId) ||
        !selectedStockUnits.contains(pair.targetStockUnitId)) {
      continue;
    }
    final StockUnitRecord? source = stockUnitById[pair.sourceStockUnitId];
    final StockUnitRecord? target = stockUnitById[pair.targetStockUnitId];
    if (source == null || target == null) {
      continue;
    }
    final String sourceSku = source.barcode;
    final String targetSku = target.barcode;
    if (!seenPairDirections.add('$sourceSku\u0000$targetSku')) {
      continue;
    }
    targetsBySourceSku.putIfAbsent(sourceSku, () => <String>{}).add(targetSku);
    exportedPairs.add(
      ProductPackagePair(sourceSku: sourceSku, targetSku: targetSku),
    );
  }

  final List<ProductPackageGroup> groups =
      <ProductPackageGroup>[
        for (final MapEntry<String, Set<String>> entry
            in skusByRetainedGroupKey.entries)
          ProductPackageGroup(
            groupKey: entry.key,
            skus: entry.value.toList()..sort(),
          ),
      ]..sort(
        (ProductPackageGroup a, ProductPackageGroup b) =>
            a.groupKey.compareTo(b.groupKey),
      );
  exportedPairs.sort((ProductPackagePair a, ProductPackagePair b) {
    final int bySource = a.sourceSku.compareTo(b.sourceSku);
    return bySource != 0 ? bySource : a.targetSku.compareTo(b.targetSku);
  });

  final List<ProductPackageProduct> products = ordered
      .map(
        (StockUnitRecord unit) => _toPackageProduct(
          unit,
          groupKey: unit.groupId == null
              ? null
              : retainedGroupKeyByGroupId[unit.groupId],
          pairTargets: _sortedTargets(targetsBySourceSku[unit.barcode]),
        ),
      )
      .toList(growable: false);
  final String contentHash = computeProductPackageContentHash(products);
  final String exportedAt = (now ?? DateTime.now()).toUtc().toIso8601String();

  final ProductPackageManifest manifest = ProductPackageManifest(
    exportedAt: exportedAt,
    count: products.length,
    contentHash: contentHash,
    appVersion: appVersion,
  );

  final List<ProductPackageGroup> unmodifiableGroups =
      List<ProductPackageGroup>.unmodifiable(groups);
  final List<ProductPackagePair> unmodifiablePairs =
      List<ProductPackagePair>.unmodifiable(exportedPairs);

  return ProductPackageExport(
    products: List<ProductPackageProduct>.unmodifiable(products),
    groups: unmodifiableGroups,
    pairs: unmodifiablePairs,
    manifest: manifest,
    csv: _buildCsv(products),
    json: _buildJson(products, manifest, unmodifiableGroups, unmodifiablePairs),
  );
}

ProductPackageProduct _toPackageProduct(
  StockUnitRecord record, {
  String? groupKey,
  List<String> pairTargets = const <String>[],
}) {
  return ProductPackageProduct(
    sku: record.barcode,
    name: record.name,
    category: normalizeProductPackageCategory(record.category),
    unit: normalizeProductPackageUnit(record.unit),
    initialPrice: _exportPrice(record.price),
    active: record.active,
    formatVersion: productPackageFormatVersion,
    groupKey: groupKey,
    pairTargets: pairTargets,
  );
}

/// 统一价格数值表示：固定两位小数的 double，保证导出/再导出内容哈希稳定。
double _exportPrice(Money value) => double.parse(value.toStringAsFixed(2));

List<String> _sortedTargets(Set<String>? targets) {
  if (targets == null || targets.isEmpty) {
    return const <String>[];
  }
  return targets.toList()..sort();
}

String _buildCsv(List<ProductPackageProduct> products) {
  final List<List<String>> records = <List<String>>[
    <String>[
      for (final ProductPackageColumn column in ProductPackageColumn.values)
        column.header,
    ],
    for (final ProductPackageProduct product in products)
      <String>[
        for (final ProductPackageColumn column in ProductPackageColumn.values)
          _csvCell(product, column),
      ],
  ];
  return '﻿${ProductPackageCsvCodec.encode(records)}\r\n';
}

String _csvCell(ProductPackageProduct product, ProductPackageColumn column) {
  return switch (column) {
    ProductPackageColumn.sku => product.sku,
    ProductPackageColumn.name => product.name,
    ProductPackageColumn.category => product.category,
    ProductPackageColumn.unit => product.unit,
    ProductPackageColumn.initialPrice => product.initialPrice.toStringAsFixed(
      2,
    ),
    ProductPackageColumn.active => productPackageStatusLabel(product.active),
    ProductPackageColumn.groupKey => product.groupKey ?? '',
    ProductPackageColumn.pairTargets => product.pairTargets.join(
      productPackagePairSeparator,
    ),
  };
}

String _buildJson(
  List<ProductPackageProduct> products,
  ProductPackageManifest manifest,
  List<ProductPackageGroup> groups,
  List<ProductPackagePair> pairs,
) {
  final Map<String, Object?> envelope = <String, Object?>{
    'format': productPackageFormat,
    'format_version': productPackageFormatVersion,
    'manifest': <String, Object?>{
      'exported_at': manifest.exportedAt,
      'app_version': manifest.appVersion,
      'count': manifest.count,
      'content_hash': manifest.contentHash,
    },
    'groups': <Object?>[
      for (final ProductPackageGroup group in groups) group.toJson(),
    ],
    'pairs': <Object?>[
      for (final ProductPackagePair pair in pairs) pair.toJson(),
    ],
    'products': <Object?>[
      for (final ProductPackageProduct product in products)
        product.toCanonicalJson(),
    ],
  };
  return const JsonEncoder.withIndent('  ').convert(envelope);
}
