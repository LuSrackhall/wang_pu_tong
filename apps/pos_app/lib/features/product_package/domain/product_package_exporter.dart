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
  });

  /// 规范化商品行（按 sku 排序）。
  final List<ProductPackageProduct> products;

  /// 导出 manifest（含 exported_at / app_version / count / content_hash）。
  final ProductPackageManifest manifest;

  /// UTF-8 带 BOM 的 CSV 文本（主格式）。
  final String csv;

  /// 同字段 JSON 信封文本。
  final String json;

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
/// [scope] 决定范围：全量 / 当前筛选（需 [filter]）/ 选中（需 [selectedProductIds]）。
/// [now] 与 [appVersion] 可注入以便测试；默认取当前 UTC 时间与 [AppInfo.version]。
ProductPackageExport buildProductPackageExport(
  List<StockUnitRecord> allUnits, {
  ProductPackageExportScope scope = ProductPackageExportScope.all,
  bool Function(StockUnitRecord unit)? filter,
  Set<String> selectedStockUnitIds = const <String>{},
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

  final List<ProductPackageProduct> products = ordered
      .map(_toPackageProduct)
      .toList(growable: false);
  final String contentHash = computeProductPackageContentHash(products);
  final String exportedAt = (now ?? DateTime.now()).toUtc().toIso8601String();

  final ProductPackageManifest manifest = ProductPackageManifest(
    exportedAt: exportedAt,
    count: products.length,
    contentHash: contentHash,
    appVersion: appVersion,
  );

  return ProductPackageExport(
    products: List<ProductPackageProduct>.unmodifiable(products),
    manifest: manifest,
    csv: _buildCsv(products),
    json: _buildJson(products, manifest),
  );
}

ProductPackageProduct _toPackageProduct(StockUnitRecord record) {
  return ProductPackageProduct(
    sku: record.barcode,
    name: record.name,
    category: normalizeProductPackageCategory(record.category),
    unit: normalizeProductPackageUnit(record.unit),
    initialPrice: _exportPrice(record.price),
    active: record.active,
  );
}

/// 统一价格数值表示：固定两位小数的 double，保证导出/再导出内容哈希稳定。
double _exportPrice(Money value) => double.parse(value.toStringAsFixed(2));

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
  };
}

String _buildJson(
  List<ProductPackageProduct> products,
  ProductPackageManifest manifest,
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
    'products': <Object?>[
      for (final ProductPackageProduct product in products)
        product.toCanonicalJson(),
    ],
  };
  return const JsonEncoder.withIndent('  ').convert(envelope);
}
