import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'product_package_spec.dart';

/// 商品档案包 JSON 信封的 manifest。
class ProductPackageManifest {
  const ProductPackageManifest({
    this.name = '',
    this.industry = '',
    this.version = '',
    this.source = '',
    this.exportedAt = '',
    this.count = 0,
    this.contentHash = '',
    this.type = '',
    this.appVersion = '',
  });

  factory ProductPackageManifest.fromJson(Map<String, Object?> json) {
    final Object? count = json['count'];
    return ProductPackageManifest(
      name: _stringValue(json['name']),
      industry: _stringValue(json['industry']),
      version: _stringValue(json['version']),
      source: _stringValue(json['source']),
      exportedAt: _stringValue(json['exported_at']),
      count: count is int ? count : int.tryParse(_stringValue(count)) ?? 0,
      contentHash: _stringValue(json['content_hash']),
      type: _stringValue(json['type']),
      appVersion: _stringValue(json['app_version']),
    );
  }

  final String name;
  final String industry;
  final String version;
  final String source;
  final String exportedAt;
  final int count;
  final String contentHash;
  final String type;
  final String appVersion;

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'industry': industry,
    'version': version,
    'source': source,
    'exported_at': exportedAt,
    'count': count,
    'content_hash': contentHash,
    if (type.isNotEmpty) 'type': type,
    if (appVersion.isNotEmpty) 'app_version': appVersion,
  };
}

/// 商品档案包中一个规范化商品行。
class ProductPackageProduct {
  const ProductPackageProduct({
    required this.sku,
    required this.name,
    this.category = productPackageDefaultCategory,
    this.unit = productPackageDefaultUnit,
    this.initialPrice = 0,
    this.active = productPackageDefaultActive,
    this.formatVersion = 1,
    this.groupKey,
    this.pairTargets = const <String>[],
  });

  factory ProductPackageProduct.fromJson(
    Map<String, Object?> json, {
    int formatVersion = 1,
  }) {
    final Object? price = json['initial_price'];
    final Object? active = json['active'];
    return ProductPackageProduct(
      sku: _stringValue(json['sku']).trim(),
      name: _stringValue(json['name']).trim(),
      category: normalizeProductPackageCategory(_stringValue(json['category'])),
      unit: normalizeProductPackageUnit(_stringValue(json['unit'])),
      initialPrice: price is num
          ? price
          : num.tryParse(_stringValue(price)) ?? 0,
      active: active is bool
          ? active
          : parseProductPackageActive(active?.toString()) ?? true,
      formatVersion: formatVersion,
      groupKey: formatVersion == 2 ? _nullableString(json['group_key']) : null,
      pairTargets: formatVersion == 2
          ? _stringList(json['pair_targets'])
          : const <String>[],
    );
  }

  final String sku;
  final String name;
  final String category;
  final String unit;
  final num initialPrice;
  final bool active;

  /// 该商品行的格式版本：1 为 v1 六键 canonical JSON，2 为 v2 八键 canonical JSON。
  final int formatVersion;

  /// v2 同款组标识（`g:<16hex>`）；v1 或未成组时为 null。
  final String? groupKey;

  /// v2 拆箱搭配目标条码列表；v1 或未声明时为空列表。
  final List<String> pairTargets;

  /// 规范化商品行的 canonical JSON：v1 严格保持 6 键
  /// sku → name → category → unit → initial_price → active；
  /// v2 在 6 键之后追加 group_key → pair_targets。
  Map<String, Object?> toCanonicalJson() {
    final Map<String, Object?> json = <String, Object?>{
      'sku': sku,
      'name': name,
      'category': category,
      'unit': unit,
      'initial_price': initialPrice,
      'active': active,
    };
    if (formatVersion == 2) {
      json['group_key'] = groupKey;
      json['pair_targets'] = pairTargets;
    }
    return json;
  }

  Map<String, Object?> toJson() => toCanonicalJson();
}

/// v2 同款组：`group_key` 及其成员条码集合。
class ProductPackageGroup {
  const ProductPackageGroup({required this.groupKey, required this.skus});

  factory ProductPackageGroup.fromJson(Map<String, Object?> json) {
    return ProductPackageGroup(
      groupKey: _stringValue(json['group_key']).trim(),
      skus: _stringList(json['skus']),
    );
  }

  final String groupKey;
  final List<String> skus;

  Map<String, Object?> toJson() => <String, Object?>{
    'group_key': groupKey,
    'skus': skus,
  };

  @override
  bool operator ==(Object other) =>
      other is ProductPackageGroup &&
      other.groupKey == groupKey &&
      _sameStringList(other.skus, skus);

  @override
  int get hashCode => Object.hash(groupKey, Object.hashAll(skus));
}

/// v2 拆箱搭配方向：源条码 → 目标条码。
class ProductPackagePair {
  const ProductPackagePair({required this.sourceSku, required this.targetSku});

  factory ProductPackagePair.fromJson(Map<String, Object?> json) {
    return ProductPackagePair(
      sourceSku: _stringValue(json['source_sku']).trim(),
      targetSku: _stringValue(json['target_sku']).trim(),
    );
  }

  final String sourceSku;
  final String targetSku;

  Map<String, Object?> toJson() => <String, Object?>{
    'source_sku': sourceSku,
    'target_sku': targetSku,
  };

  @override
  bool operator ==(Object other) =>
      other is ProductPackagePair &&
      other.sourceSku == sourceSku &&
      other.targetSku == targetSku;

  @override
  int get hashCode => Object.hash(sourceSku, targetSku);
}

/// CSV 中的一条原始数据行：文件行号 + 按列 key 索引的原始文本。
class ProductPackageRow {
  const ProductPackageRow({required this.lineNumber, required this.values});

  /// 数据行号（1-based）。
  final int lineNumber;

  /// 列 key（[ProductPackageColumn.key]）到原始文本的映射。
  final Map<String, String> values;

  String? value(ProductPackageColumn column) => values[column.key];

  String? operator [](ProductPackageColumn column) => values[column.key];
}

/// 逐行校验中的一条问题：行号 + 原因。
class ProductPackageIssue {
  const ProductPackageIssue({required this.lineNumber, required this.message});

  /// 数据行号（1-based）。
  final int lineNumber;

  /// 可读的原因文本（不含「第 N 行：」前缀）。
  final String message;

  /// 面向用户的「第 N 行：原因」文本。
  String get text => '第 $lineNumber 行：$message';

  String get reason => message;

  @override
  String toString() => text;
}

/// 计算规范化商品行的内容哈希：canonical JSON 的 UTF-8 sha256。
String computeProductPackageContentHash(
  Iterable<ProductPackageProduct> products,
) {
  final List<Map<String, Object?>> rows = products
      .map((ProductPackageProduct product) => product.toCanonicalJson())
      .toList(growable: false);
  final Digest digest = sha256.convert(utf8.encode(jsonEncode(rows)));
  return '$productPackageContentHashPrefix$digest';
}

String _stringValue(Object? value) {
  if (value == null) {
    return '';
  }
  return value is String ? value : value.toString();
}

String? _nullableString(Object? value) {
  if (value == null) {
    return null;
  }
  final String text = value is String ? value.trim() : value.toString().trim();
  return text.isEmpty ? null : text;
}

List<String> _stringList(Object? value) {
  if (value is! List) {
    return const <String>[];
  }
  return value
      .map(
        (Object? item) => item is String ? item.trim() : item.toString().trim(),
      )
      .where((String item) => item.isNotEmpty)
      .toList(growable: false);
}

bool _sameStringList(List<String> a, List<String> b) {
  if (a.length != b.length) {
    return false;
  }
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
