/// 商品档案包格式常量与固定列定义。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 商品档案包 JSON 信封的 `format` 标识。
const String productPackageFormat = 'wang_pu_tong.product_package';

/// 商品档案包当前支持的 `format_version`。
const int productPackageFormatVersion = 2;

/// 内容哈希的算法前缀。
const String productPackageContentHashPrefix = 'sha256:';

/// 导入批次 ID 的前缀。
const String productPackageBatchIdPrefix = 'product-import-';

/// 状态列的两个合法取值。
const String productPackageStatusActive = '在售';
const String productPackageStatusInactive = '停用';

/// 选填列留空时的默认值。
const String productPackageDefaultCategory = '未分类';
const String productPackageDefaultUnit = '件';
const bool productPackageDefaultActive = true;

/// 同款组标识的前缀。
const String productPackageGroupKeyPrefix = 'g:';

/// 拆箱搭配目标条码列表的分隔符。
const String productPackagePairSeparator = '|';

/// CSV 主格式的固定表头（8 列固定列序，中文列名 + 英文 key 并列）。
const String productPackageCsvHeader =
    '条码(sku),商品名称(name),分类(category),单位(unit),初始售价(initial_price),状态(active),同款组(group_key),拆箱搭配(pair_targets)';

/// 商品档案包固定 8 列；枚举声明顺序即列序。
enum ProductPackageColumn {
  sku(label: '条码', key: 'sku'),
  name(label: '商品名称', key: 'name'),
  category(label: '分类', key: 'category'),
  unit(label: '单位', key: 'unit'),
  initialPrice(label: '初始售价', key: 'initial_price'),
  active(label: '状态', key: 'active'),
  groupKey(label: '同款组', key: 'group_key'),
  pairTargets(label: '拆箱搭配', key: 'pair_targets');

  const ProductPackageColumn({required this.label, required this.key});

  /// 中文列名。
  final String label;

  /// 英文列 key。
  final String key;

  /// 模板/导出使用的并列列名：`<中文名>(<英文 key>)`。
  String get header => '$label($key)';

  /// 列名归一：接受 `中文名(英文key)`、纯中文名、纯英文 key。
  ///
  /// 忽略大小写、首尾及内部空白，并兼容全角括号；未知列返回 null。
  static ProductPackageColumn? fromHeader(String raw) {
    final String normalized = _normalizeColumnHeader(raw);
    if (normalized.isEmpty) {
      return null;
    }
    for (final ProductPackageColumn column in values) {
      if (normalized == _normalizeColumnHeader(column.header) ||
          normalized == _normalizeColumnHeader(column.label) ||
          normalized == _normalizeColumnHeader(column.key)) {
        return column;
      }
    }
    return null;
  }
}

String _normalizeColumnHeader(String raw) {
  return raw
      .replaceFirst('\uFEFF', '')
      .replaceAll('（', '(')
      .replaceAll('）', ')')
      .replaceAll(RegExp(r'\s+'), '')
      .toLowerCase();
}

/// 由同款组成员条码集合派生稳定的跨设备 group_key：`g:<16hex>`。
///
/// 条码按字典序排序后以 U+001F 连接，取 UTF-8 SHA-256 十六进制摘要前 16 位。
String productPackageGroupKeyFor(Iterable<String> skus) {
  final List<String> sorted = skus.toSet().toList()..sort();
  final Digest digest = sha256.convert(utf8.encode(sorted.join('\u001F')));
  return '$productPackageGroupKeyPrefix${digest.toString().substring(0, 16)}';
}

/// 商品档案包文件名：`商品档案包_<店铺>_<yyyyMMdd-HHmmss>.csv`。
String productPackageFileName(String storeLabel, DateTime now) {
  String pad2(int value) => value.toString().padLeft(2, '0');
  final String stamp =
      '${now.year.toString().padLeft(4, '0')}${pad2(now.month)}${pad2(now.day)}'
      '-${pad2(now.hour)}${pad2(now.minute)}${pad2(now.second)}';
  return '商品档案包_${storeLabel.trim()}_$stamp.csv';
}

/// 由内容哈希生成批次 ID：`product-import-<sha256 前 16 位>`。
String productPackageBatchId(String contentHash) {
  final String hex = contentHash.startsWith(productPackageContentHashPrefix)
      ? contentHash.substring(productPackageContentHashPrefix.length)
      : contentHash;
  if (hex.length < 16) {
    throw ArgumentError.value(contentHash, 'contentHash', '内容哈希不足 16 位');
  }
  return '$productPackageBatchIdPrefix${hex.substring(0, 16)}';
}

/// 归一分类：空值归为「未分类」。
String normalizeProductPackageCategory(String? raw) {
  final String value = (raw ?? '').trim();
  return value.isEmpty ? productPackageDefaultCategory : value;
}

/// 归一单位：空值归为「件」。
String normalizeProductPackageUnit(String? raw) {
  final String value = (raw ?? '').trim();
  return value.isEmpty ? productPackageDefaultUnit : value;
}

/// 解析状态列：空值默认「在售」；只认「在售」/「停用」，其它返回 null。
bool? parseProductPackageActive(String? raw) {
  final String value = (raw ?? '').trim();
  if (value.isEmpty || value == productPackageStatusActive) {
    return true;
  }
  if (value == productPackageStatusInactive) {
    return false;
  }
  return null;
}

/// 状态列的展示文本。
String productPackageStatusLabel(bool active) {
  return active ? productPackageStatusActive : productPackageStatusInactive;
}
