/// 商品档案包文件级解析：扩展名分派、大小/行数上限、表头与 JSON 信封校验。
library;

import 'dart:convert';

import 'product_package_csv_codec.dart';
import 'product_package_models.dart';
import 'product_package_spec.dart';

/// 文件级校验失败：整包拒绝并给出可读原因。
class ProductPackageFileError implements Exception {
  const ProductPackageFileError(this.message);

  final String message;

  @override
  String toString() => 'ProductPackageFileError: $message';
}

/// 文件级解析警告（如未知列）：只提示、不阻断。
class ProductPackageParseWarning {
  const ProductPackageParseWarning(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 文件级解析结果：数据行 + 非阻断警告 + v2 关联解析结果。
class ProductPackageParseResult {
  const ProductPackageParseResult({
    required this.rows,
    this.warnings = const <ProductPackageParseWarning>[],
    this.formatVersion = 1,
    this.groups = const <ProductPackageGroup>[],
    this.pairs = const <ProductPackagePair>[],
  });

  final List<ProductPackageRow> rows;
  final List<ProductPackageParseWarning> warnings;

  /// 解析判定的格式版本：6 列 CSV / v1 JSON = 1，8 列 CSV / v2 JSON = 2。
  final int formatVersion;

  /// v2 规范化同款组（CSV 由行推导，JSON 校验一致后按同一结构产出）。
  final List<ProductPackageGroup> groups;

  /// v2 规范化拆箱搭配方向。
  final List<ProductPackagePair> pairs;
}

/// 文件大小上限：5 MB。
const int productPackageMaxFileBytes = 5 * 1024 * 1024;

/// 数据行数上限：10,000 行。
const int productPackageMaxDataRows = 10000;

const Set<String> _jsonProductFields = <String>{
  'sku',
  'name',
  'category',
  'unit',
  'initial_price',
  'active',
  'group_key',
  'pair_targets',
};

/// v1 的六个必需列（v2 追加列 group_key / pair_targets 为可选列）。
const List<ProductPackageColumn> _productPackageBaseColumns =
    <ProductPackageColumn>[
      ProductPackageColumn.sku,
      ProductPackageColumn.name,
      ProductPackageColumn.category,
      ProductPackageColumn.unit,
      ProductPackageColumn.initialPrice,
      ProductPackageColumn.active,
    ];

final RegExp _groupKeyPattern = RegExp(r'^g:[0-9a-fA-F]{16}$');

/// 按文件扩展名（.csv / .json）解析商品档案包文件。
///
/// 文件级失败统一抛出 [ProductPackageFileError]。
ProductPackageParseResult parseProductPackageFile({
  required String fileName,
  required List<int> bytes,
}) {
  final String lower = fileName.toLowerCase();
  final bool isCsv = lower.endsWith('.csv');
  final bool isJson = lower.endsWith('.json');
  if (!isCsv && !isJson) {
    throw ProductPackageFileError('不支持的文件类型：$fileName（只支持 .csv / .json）');
  }
  if (bytes.length > productPackageMaxFileBytes) {
    throw ProductPackageFileError(
      '文件超过 5 MB（${bytes.length} 字节，上限 $productPackageMaxFileBytes 字节）',
    );
  }
  final String text = _decodeUtf8(bytes);
  return isCsv ? parseProductPackageCsv(text) : parseProductPackageJson(text);
}

/// 解析 CSV 文本（可带 UTF-8 BOM）。
ProductPackageParseResult parseProductPackageCsv(String source) {
  final String text = _stripBom(source);
  if (text.trim().isEmpty) {
    throw const ProductPackageFileError('缺表头：文件为空');
  }

  final List<List<String>> records;
  try {
    records = ProductPackageCsvCodec.decode(text);
  } on ProductPackageCsvFormatException catch (error) {
    throw ProductPackageFileError(error.message);
  }
  if (records.isEmpty) {
    throw const ProductPackageFileError('缺表头：文件为空');
  }

  final List<String> header = records.first;
  final List<ProductPackageParseWarning> warnings =
      <ProductPackageParseWarning>[];
  final Map<ProductPackageColumn, int> columnIndex =
      <ProductPackageColumn, int>{};
  final Set<String> seenHeaderKeys = <String>{};

  for (int i = 0; i < header.length; i++) {
    final String raw = header[i];
    final String key = _normalizeHeaderKey(raw);
    if (key.isNotEmpty && !seenHeaderKeys.add(key)) {
      throw ProductPackageFileError('表头有重名列：${raw.trim()}');
    }
    final ProductPackageColumn? column = ProductPackageColumn.fromHeader(raw);
    if (column == null) {
      if (raw.trim().isNotEmpty) {
        warnings.add(ProductPackageParseWarning('未知列：${raw.trim()}（已忽略）'));
      }
      continue;
    }
    if (columnIndex.containsKey(column)) {
      throw ProductPackageFileError('表头有重名列：${raw.trim()}');
    }
    columnIndex[column] = i;
  }

  final bool hasGroupKey = columnIndex.containsKey(
    ProductPackageColumn.groupKey,
  );
  final bool hasPairTargets = columnIndex.containsKey(
    ProductPackageColumn.pairTargets,
  );
  if (hasGroupKey != hasPairTargets) {
    throw const ProductPackageFileError(
      '表头不完整：group_key 与 pair_targets 两列必须同时出现（半 v2 表头）',
    );
  }
  final int formatVersion = hasGroupKey ? 2 : 1;

  final List<String> missing = <String>[
    for (final ProductPackageColumn column in _productPackageBaseColumns)
      if (!columnIndex.containsKey(column)) column.header,
  ];
  if (missing.isNotEmpty) {
    throw ProductPackageFileError('缺表头：缺少必需列 ${missing.join('、')}');
  }

  final List<List<String>> dataRecords = records.sublist(1);
  if (dataRecords.length > productPackageMaxDataRows) {
    throw ProductPackageFileError('数据行数超过 10,000 行（${dataRecords.length} 行）');
  }

  final List<ProductPackageRow> rows = <ProductPackageRow>[];
  for (int i = 0; i < dataRecords.length; i++) {
    final List<String> record = dataRecords[i];
    final Map<String, String> values = <String, String>{};
    for (final ProductPackageColumn column in ProductPackageColumn.values) {
      final int? index = columnIndex[column];
      if (index == null) {
        continue;
      }
      values[column.key] = index < record.length ? record[index] : '';
    }
    if (record.length > header.length) {
      warnings.add(ProductPackageParseWarning('第 ${i + 1} 条记录：列数多于表头，多余列已忽略'));
    }
    rows.add(ProductPackageRow(lineNumber: i + 1, values: values));
  }

  final List<ProductPackageGroup> groups = formatVersion == 2
      ? _deriveGroupsFromRows(rows)
      : const <ProductPackageGroup>[];
  final List<ProductPackagePair> pairs = formatVersion == 2
      ? _derivePairsFromRows(rows)
      : const <ProductPackagePair>[];

  return ProductPackageParseResult(
    rows: rows,
    warnings: warnings,
    formatVersion: formatVersion,
    groups: groups,
    pairs: pairs,
  );
}

/// 解析 JSON 信封（可带 UTF-8 BOM）。
ProductPackageParseResult parseProductPackageJson(String source) {
  final String text = _stripBom(source).trim();
  if (text.isEmpty) {
    throw const ProductPackageFileError('缺表头：文件为空');
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException catch (error) {
    throw ProductPackageFileError('JSON 解析失败：${error.message}');
  }
  if (decoded is! Map) {
    throw const ProductPackageFileError('JSON 信封必须是对象');
  }
  final Map<String, Object?> envelope = decoded.cast<String, Object?>();

  final Object? format = envelope['format'];
  if (format != productPackageFormat) {
    throw ProductPackageFileError(
      'format 必须为 $productPackageFormat（实际：$format）',
    );
  }
  final Object? formatVersion = envelope['format_version'];
  if (formatVersion == null) {
    throw const ProductPackageFileError('缺少 format_version');
  }
  final int? normalizedVersion = formatVersion is num
      ? formatVersion.toInt()
      : int.tryParse(formatVersion.toString());
  if (normalizedVersion != 1 && normalizedVersion != 2) {
    throw ProductPackageFileError(
      '不支持的 format_version：$formatVersion（仅支持 1、2）',
    );
  }
  final Object? products = envelope['products'];
  if (products is! List) {
    throw const ProductPackageFileError('JSON 信封缺少 products 数组');
  }
  if (products.length > productPackageMaxDataRows) {
    throw ProductPackageFileError('数据行数超过 10,000 行（${products.length} 行）');
  }

  final List<ProductPackageParseWarning> warnings =
      <ProductPackageParseWarning>[];
  final List<ProductPackageRow> rows = <ProductPackageRow>[];
  for (int i = 0; i < products.length; i++) {
    final Object? item = products[i];
    if (item is! Map) {
      throw ProductPackageFileError('products[$i] 必须是对象');
    }
    final Map<String, Object?> product = item.cast<String, Object?>();
    for (final String key in product.keys) {
      if (!_jsonProductFields.contains(key)) {
        warnings.add(ProductPackageParseWarning('未知列：$key（已忽略）'));
      }
    }
    final String groupKey = normalizedVersion == 2
        ? _jsonGroupKey(product['group_key'], i)
        : '';
    final List<String> pairTargets = normalizedVersion == 2
        ? _jsonPairTargets(product['pair_targets'], i)
        : const <String>[];
    rows.add(
      ProductPackageRow(
        lineNumber: i + 1,
        values: <String, String>{
          'sku': _jsonText(product['sku']),
          'name': _jsonText(product['name']),
          'category': _jsonText(product['category']),
          'unit': _jsonText(product['unit']),
          'initial_price': _jsonText(product['initial_price']),
          'active': _jsonActiveText(product['active']),
          if (normalizedVersion == 2) 'group_key': groupKey,
          if (normalizedVersion == 2)
            'pair_targets': pairTargets.join(productPackagePairSeparator),
        },
      ),
    );
  }

  List<ProductPackageGroup> groups = const <ProductPackageGroup>[];
  List<ProductPackagePair> pairs = const <ProductPackagePair>[];
  if (normalizedVersion == 2) {
    final List<ProductPackageGroup> derivedGroups = _deriveGroupsFromRows(rows);
    final List<ProductPackagePair> derivedPairs = _derivePairsFromRows(rows);
    final List<ProductPackageGroup> topGroups = _parseJsonGroups(
      envelope['groups'],
    );
    final List<ProductPackagePair> topPairs = _parseJsonPairs(
      envelope['pairs'],
    );
    _validateJsonRelationReferences(topGroups, topPairs, rows);
    if (!_sameGroups(topGroups, derivedGroups)) {
      throw const ProductPackageFileError('groups 与 products 的 group_key 不一致');
    }
    if (!_samePairs(topPairs, derivedPairs)) {
      throw const ProductPackageFileError(
        'pairs 与 products 的 pair_targets 不一致',
      );
    }
    groups = derivedGroups;
    pairs = derivedPairs;
  }

  return ProductPackageParseResult(
    rows: rows,
    warnings: warnings,
    formatVersion: normalizedVersion!,
    groups: groups,
    pairs: pairs,
  );
}

String _decodeUtf8(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    throw const ProductPackageFileError('文件不是有效的 UTF-8 编码');
  }
}

String _stripBom(String value) {
  return value.startsWith('\uFEFF') ? value.substring(1) : value;
}

String _normalizeHeaderKey(String raw) {
  return raw
      .replaceFirst('\uFEFF', '')
      .replaceAll('（', '(')
      .replaceAll('）', ')')
      .replaceAll(RegExp(r'\s+'), '')
      .toLowerCase();
}

String _jsonText(Object? value) {
  if (value == null) {
    return '';
  }
  if (value is String) {
    return value;
  }
  return value.toString();
}

String _jsonActiveText(Object? value) {
  if (value == null) {
    return '';
  }
  if (value is bool) {
    return value ? productPackageStatusActive : productPackageStatusInactive;
  }
  return value.toString();
}

String _jsonGroupKey(Object? value, int index) {
  if (value == null) {
    return '';
  }
  if (value is! String) {
    throw ProductPackageFileError('products[$index].group_key 必须是字符串');
  }
  return value.trim();
}

List<String> _jsonPairTargets(Object? value, int index) {
  if (value == null) {
    return const <String>[];
  }
  if (value is! List) {
    throw ProductPackageFileError('products[$index].pair_targets 必须是字符串数组');
  }
  final List<String> targets = <String>[];
  for (int i = 0; i < value.length; i++) {
    final Object? item = value[i];
    if (item is! String) {
      throw ProductPackageFileError('products[$index].pair_targets[$i] 必须是字符串');
    }
    targets.add(item.trim());
  }
  return targets;
}

void _validateGroupKey(String groupKey, int lineNumber) {
  if (!_groupKeyPattern.hasMatch(groupKey)) {
    throw ProductPackageFileError(
      '第 $lineNumber 行：group_key 格式无效：$groupKey（应为 g:<16 位 hex>）',
    );
  }
}

List<ProductPackageGroup> _deriveGroupsFromRows(List<ProductPackageRow> rows) {
  final Map<String, Set<String>> byGroup = <String, Set<String>>{};
  for (final ProductPackageRow row in rows) {
    final String groupKey = (row.values['group_key'] ?? '').trim();
    if (groupKey.isEmpty) {
      continue;
    }
    _validateGroupKey(groupKey, row.lineNumber);
    final String sku = (row.values['sku'] ?? '').trim();
    byGroup.putIfAbsent(groupKey, () => <String>{}).add(sku);
  }
  final List<ProductPackageGroup> groups =
      <ProductPackageGroup>[
        for (final MapEntry<String, Set<String>> entry in byGroup.entries)
          ProductPackageGroup(
            groupKey: entry.key,
            skus: (entry.value.toList()..sort()),
          ),
      ]..sort(
        (ProductPackageGroup a, ProductPackageGroup b) =>
            a.groupKey.compareTo(b.groupKey),
      );
  return groups;
}

List<ProductPackagePair> _derivePairsFromRows(List<ProductPackageRow> rows) {
  final Set<String> knownSkus = <String>{
    for (final ProductPackageRow row in rows) (row.values['sku'] ?? '').trim(),
  }..remove('');
  final List<ProductPackagePair> pairs = <ProductPackagePair>[];
  final Set<String> seenDirections = <String>{};
  for (final ProductPackageRow row in rows) {
    final String raw = row.values['pair_targets'] ?? '';
    if (raw.trim().isEmpty) {
      continue;
    }
    final String sourceSku = (row.values['sku'] ?? '').trim();
    for (final String part in raw.split(productPackagePairSeparator)) {
      final String targetSku = part.trim();
      if (targetSku.isEmpty) {
        throw ProductPackageFileError(
          '第 ${row.lineNumber} 行：pair_targets 存在空段',
        );
      }
      if (!knownSkus.contains(targetSku)) {
        throw ProductPackageFileError(
          '第 ${row.lineNumber} 行：pair_targets 引用了未知条码：$targetSku',
        );
      }
      final String direction = '$sourceSku\u0000$targetSku';
      if (!seenDirections.add(direction)) {
        throw ProductPackageFileError(
          '第 ${row.lineNumber} 行：pair_targets 有重复方向：$sourceSku → $targetSku',
        );
      }
      pairs.add(ProductPackagePair(sourceSku: sourceSku, targetSku: targetSku));
    }
  }
  pairs.sort((ProductPackagePair a, ProductPackagePair b) {
    final int bySource = a.sourceSku.compareTo(b.sourceSku);
    return bySource != 0 ? bySource : a.targetSku.compareTo(b.targetSku);
  });
  return pairs;
}

List<ProductPackageGroup> _parseJsonGroups(Object? raw) {
  if (raw == null) {
    return const <ProductPackageGroup>[];
  }
  if (raw is! List) {
    throw const ProductPackageFileError('groups 必须是数组');
  }
  final List<ProductPackageGroup> groups = <ProductPackageGroup>[];
  final Set<String> seenGroupKeys = <String>{};
  for (int i = 0; i < raw.length; i++) {
    final Object? item = raw[i];
    if (item is! Map) {
      throw ProductPackageFileError('groups[$i] 必须是对象');
    }
    final Map<String, Object?> group = item.cast<String, Object?>();
    final Object? rawGroupKey = group['group_key'];
    if (rawGroupKey is! String || rawGroupKey.trim().isEmpty) {
      throw ProductPackageFileError('groups[$i].group_key 必须是非空字符串');
    }
    final String groupKey = rawGroupKey.trim();
    if (!seenGroupKeys.add(groupKey)) {
      throw ProductPackageFileError('groups 有重复 group_key：$groupKey');
    }
    final Object? rawSkus = group['skus'];
    if (rawSkus is! List) {
      throw ProductPackageFileError('groups[$i].skus 必须是字符串数组');
    }
    final List<String> skus = <String>[];
    for (int j = 0; j < rawSkus.length; j++) {
      final Object? sku = rawSkus[j];
      if (sku is! String) {
        throw ProductPackageFileError('groups[$i].skus[$j] 必须是字符串');
      }
      skus.add(sku.trim());
    }
    groups.add(ProductPackageGroup(groupKey: groupKey, skus: skus..sort()));
  }
  groups.sort(
    (ProductPackageGroup a, ProductPackageGroup b) =>
        a.groupKey.compareTo(b.groupKey),
  );
  return groups;
}

List<ProductPackagePair> _parseJsonPairs(Object? raw) {
  if (raw == null) {
    return const <ProductPackagePair>[];
  }
  if (raw is! List) {
    throw const ProductPackageFileError('pairs 必须是数组');
  }
  final List<ProductPackagePair> pairs = <ProductPackagePair>[];
  final Set<String> seenDirections = <String>{};
  for (int i = 0; i < raw.length; i++) {
    final Object? item = raw[i];
    if (item is! Map) {
      throw ProductPackageFileError('pairs[$i] 必须是对象');
    }
    final Map<String, Object?> pair = item.cast<String, Object?>();
    final Object? source = pair['source_sku'];
    final Object? target = pair['target_sku'];
    if (source is! String || source.trim().isEmpty) {
      throw ProductPackageFileError('pairs[$i].source_sku 必须是非空字符串');
    }
    if (target is! String || target.trim().isEmpty) {
      throw ProductPackageFileError('pairs[$i].target_sku 必须是非空字符串');
    }
    final String sourceSku = source.trim();
    final String targetSku = target.trim();
    if (!seenDirections.add('$sourceSku\u0000$targetSku')) {
      throw ProductPackageFileError('pairs 有重复方向：$sourceSku → $targetSku');
    }
    pairs.add(ProductPackagePair(sourceSku: sourceSku, targetSku: targetSku));
  }
  pairs.sort((ProductPackagePair a, ProductPackagePair b) {
    final int bySource = a.sourceSku.compareTo(b.sourceSku);
    return bySource != 0 ? bySource : a.targetSku.compareTo(b.targetSku);
  });
  return pairs;
}

void _validateJsonRelationReferences(
  List<ProductPackageGroup> groups,
  List<ProductPackagePair> pairs,
  List<ProductPackageRow> rows,
) {
  final Set<String> knownSkus = <String>{
    for (final ProductPackageRow row in rows) (row.values['sku'] ?? '').trim(),
  }..remove('');
  for (final ProductPackageGroup group in groups) {
    for (final String sku in group.skus) {
      if (!knownSkus.contains(sku)) {
        throw ProductPackageFileError('groups 引用了未知条码：$sku');
      }
    }
  }
  for (final ProductPackagePair pair in pairs) {
    if (!knownSkus.contains(pair.sourceSku)) {
      throw ProductPackageFileError('pairs 引用了未知条码：${pair.sourceSku}');
    }
    if (!knownSkus.contains(pair.targetSku)) {
      throw ProductPackageFileError('pairs 引用了未知条码：${pair.targetSku}');
    }
  }
}

bool _sameGroups(List<ProductPackageGroup> a, List<ProductPackageGroup> b) {
  if (a.length != b.length) {
    return false;
  }
  for (int i = 0; i < a.length; i++) {
    if (a[i].groupKey != b[i].groupKey) {
      return false;
    }
    final List<String> left = a[i].skus.toSet().toList()..sort();
    final List<String> right = b[i].skus.toSet().toList()..sort();
    if (left.length != right.length) {
      return false;
    }
    for (int j = 0; j < left.length; j++) {
      if (left[j] != right[j]) {
        return false;
      }
    }
  }
  return true;
}

bool _samePairs(List<ProductPackagePair> a, List<ProductPackagePair> b) {
  if (a.length != b.length) {
    return false;
  }
  for (int i = 0; i < a.length; i++) {
    if (a[i].sourceSku != b[i].sourceSku || a[i].targetSku != b[i].targetSku) {
      return false;
    }
  }
  return true;
}
