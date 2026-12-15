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

/// 文件级解析结果：数据行 + 非阻断警告。
class ProductPackageParseResult {
  const ProductPackageParseResult({
    required this.rows,
    this.warnings = const <ProductPackageParseWarning>[],
  });

  final List<ProductPackageRow> rows;
  final List<ProductPackageParseWarning> warnings;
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
};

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

  final List<String> missing = <String>[
    for (final ProductPackageColumn column in ProductPackageColumn.values)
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
      final int index = columnIndex[column]!;
      values[column.key] = index < record.length ? record[index] : '';
    }
    if (record.length > header.length) {
      warnings.add(ProductPackageParseWarning('第 ${i + 1} 条记录：列数多于表头，多余列已忽略'));
    }
    rows.add(ProductPackageRow(lineNumber: i + 1, values: values));
  }

  return ProductPackageParseResult(rows: rows, warnings: warnings);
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
  if (normalizedVersion != productPackageFormatVersion) {
    throw ProductPackageFileError(
      '不支持的 format_version：$formatVersion（仅支持 $productPackageFormatVersion）',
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
        },
      ),
    );
  }

  return ProductPackageParseResult(rows: rows, warnings: warnings);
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
