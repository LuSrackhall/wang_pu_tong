/// 商品档案包 v2：带包装形态列的 CSV 导出 / 导入（每形态一行）。
///
/// v1 的 6 列模板（sku/name/category/unit/initial_price/active）继续兼容，
/// 按「单形态旧商品」处理。v2 模板每一行是一个包装形态：
/// `form_path` 是根→该形态的路径（如 `条/盒/支`），`form_qty` 是相对上级
/// 形态的含量（根形态留空）。
library;

import 'package:ledger_core/ledger_core.dart';

import '../../products/data/product_repository.dart';
import 'product_package_csv_codec.dart';
import 'product_package_spec.dart';

/// 商品档案包 v2 的固定表头（8 列）。
const String productPackageV2CsvHeader =
    '商品名称(name),分类(category),状态(active),形态路径(form_path),形态名称(form_name),'
    '形态条码(form_barcode),形态售价(form_price),相对上级含量(form_qty)';

const List<String> _v2Columns = <String>[
  'name',
  'category',
  'active',
  'form_path',
  'form_name',
  'form_barcode',
  'form_price',
  'form_qty',
];

const Map<String, String> _v2ColumnLabels = <String, String>{
  'name': '商品名称',
  'category': '分类',
  'active': '状态',
  'form_path': '形态路径',
  'form_name': '形态名称',
  'form_barcode': '形态条码',
  'form_price': '形态售价',
  'form_qty': '相对上级含量',
};

/// v2 商品档案包 CSV 的格式错误。
class ProductPackageV2FormatException implements Exception {
  const ProductPackageV2FormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// v2 导出结果。
class ProductPackageV2Export {
  const ProductPackageV2Export({
    required this.csv,
    required this.productCount,
    required this.formCount,
  });

  final String csv;
  final int productCount;
  final int formCount;
}

/// 把商品详情（含包装形态树）导出为 v2 CSV：每形态一行。
ProductPackageV2Export buildProductPackageV2Export(
  List<ProductDetail> details,
) {
  final List<List<String>> records = <List<String>>[
    productPackageV2CsvHeader.split(','),
  ];
  var formCount = 0;
  final List<ProductDetail> ordered = details.toList()
    ..sort((a, b) => a.product.name.compareTo(b.product.name));
  for (final detail in ordered) {
    for (final form in _orderedForms(detail.forms, detail.edges)) {
      formCount++;
      records.add(<String>[
        detail.product.name,
        detail.product.category,
        detail.product.active
            ? productPackageStatusActive
            : productPackageStatusInactive,
        _formPath(detail.forms, detail.edges, form.formId),
        form.name,
        detail.bindings
            .where((b) => !b.removed && b.formId == form.formId)
            .map((b) => b.barcode)
            .join('|'),
        form.price.toStringAsFixed(2),
        _formQty(detail.edges, form.formId),
      ]);
    }
  }
  return ProductPackageV2Export(
    csv: '\uFEFF${ProductPackageCsvCodec.encode(records)}\r\n',
    productCount: ordered.length,
    formCount: formCount,
  );
}

/// v2 导入结果。
class ProductPackageV2ImportResult {
  const ProductPackageV2ImportResult({
    required this.createdCount,
    required this.formCount,
    required this.edgeCount,
    required this.bindingCount,
  });

  final int createdCount;
  final int formCount;
  final int edgeCount;
  final int bindingCount;
}

/// 解析 v2 商品档案包 CSV 并写入商品仓储（新建货品 + 完整包装形态树）。
ProductPackageV2ImportResult importProductPackageV2Csv({
  required String csv,
  required ProductRepository repository,
}) {
  final String text = csv.startsWith('\uFEFF') ? csv.substring(1) : csv;
  final List<List<String>> records = ProductPackageCsvCodec.decode(text);
  if (records.isEmpty) {
    throw const ProductPackageV2FormatException('缺表头：文件为空');
  }
  final List<String> header = records.first.map(_normalize).toList();
  final Map<String, int> indexByKey = <String, int>{};
  for (var index = 0; index < header.length; index++) {
    final key = _matchColumn(header[index]);
    if (key != null) {
      indexByKey[key] = index;
    }
  }
  for (final column in _v2Columns) {
    if (!indexByKey.containsKey(column)) {
      throw ProductPackageV2FormatException(
        '缺表头：缺少必需列 ${_v2ColumnLabels[column]}($column)',
      );
    }
  }

  final Map<String, List<Map<String, String>>> groups =
      <String, List<Map<String, String>>>{};
  for (var rowIndex = 1; rowIndex < records.length; rowIndex++) {
    final record = records[rowIndex];
    if (record.every((cell) => cell.trim().isEmpty)) {
      continue;
    }
    final row = <String, String>{
      for (final column in _v2Columns)
        column: indexByKey[column]! < record.length
            ? record[indexByKey[column]!].trim()
            : '',
    };
    final name = row['name']!;
    if (name.isEmpty) {
      throw ProductPackageV2FormatException('第 ${rowIndex + 1} 行：商品名称 必填');
    }
    groups.putIfAbsent(name, () => <Map<String, String>>[]).add(row);
  }

  var createdCount = 0;
  var formCount = 0;
  var edgeCount = 0;
  var bindingCount = 0;
  for (final entry in groups.entries) {
    final rows = entry.value;
    final category = rows.first['category'] ?? '';
    final active = parseProductPackageActive(rows.first['active']) ?? true;
    final pathToIndex = <String, int>{};
    final drafts = <PackagingFormDraft>[];
    for (var i = 0; i < rows.length; i++) {
      final path = rows[i]['form_path']!;
      final formName = rows[i]['form_name']!;
      if (path.isEmpty || formName.isEmpty) {
        throw ProductPackageV2FormatException('第 ${i + 1} 行：形态路径 / 形态名称 必填');
      }
      pathToIndex[path] = i;
      drafts.add(
        PackagingFormDraft(
          name: formName,
          initialPrice:
              Money.tryParseYuan(rows[i]['form_price']!) ?? Money.zero,
          barcodes: (rows[i]['form_barcode'] ?? '')
              .split('|')
              .map((value) => value.trim())
              .where((value) => value.isNotEmpty)
              .toList(growable: false),
        ),
      );
    }
    for (var i = 0; i < rows.length; i++) {
      final path = rows[i]['form_path']!;
      final segments = path.split('/');
      if (segments.length <= 1) {
        continue;
      }
      final parentPath = segments.sublist(0, segments.length - 1).join('/');
      final parentIndex = pathToIndex[parentPath];
      if (parentIndex == null) {
        throw ProductPackageV2FormatException(
          '第 ${i + 1} 行：形态路径 $path 的上级形态不存在',
        );
      }
      final qty = int.tryParse(rows[i]['form_qty'] ?? '');
      if (qty == null || qty < 2) {
        throw ProductPackageV2FormatException('第 ${i + 1} 行：相对上级含量 须为 ≥2 的整数');
      }
      drafts[i] = PackagingFormDraft(
        name: drafts[i].name,
        initialPrice: drafts[i].initialPrice,
        barcodes: drafts[i].barcodes,
        parentIndex: parentIndex,
        qty: qty,
      );
      edgeCount++;
    }
    final product = repository.createProductWithPackaging(
      name: entry.key,
      category: category,
      forms: drafts,
    );
    if (!active) {
      repository.setActive(product.productId, false);
    }
    createdCount++;
    formCount += drafts.length;
    for (final draft in drafts) {
      bindingCount += draft.barcodes.length;
    }
  }
  return ProductPackageV2ImportResult(
    createdCount: createdCount,
    formCount: formCount,
    edgeCount: edgeCount,
    bindingCount: bindingCount,
  );
}

String _normalize(String raw) {
  return raw
      .replaceFirst('\uFEFF', '')
      .replaceAll('（', '(')
      .replaceAll('）', ')')
      .replaceAll(RegExp(r'\s+'), '')
      .toLowerCase();
}

String? _matchColumn(String normalized) {
  for (final column in _v2Columns) {
    if (normalized == _normalize(_v2ColumnLabels[column]!) ||
        normalized == column) {
      return column;
    }
    if (normalized == _normalize('${_v2ColumnLabels[column]}($column)')) {
      return column;
    }
  }
  return null;
}

List<PackagingFormRecord> _orderedForms(
  List<PackagingFormRecord> forms,
  List<PackagingEdgeRecord> edges,
) {
  final byId = <String, PackagingFormRecord>{
    for (final form in forms) form.formId: form,
  };
  final incoming = <String>{
    for (final edge in edges)
      if (!edge.removed) edge.childFormId,
  };
  final ordered = <PackagingFormRecord>[];
  final seen = <String>{};
  void visit(PackagingFormRecord form) {
    if (!seen.add(form.formId)) return;
    ordered.add(form);
    final children =
        edges
            .where((edge) => !edge.removed && edge.parentFormId == form.formId)
            .map((edge) => byId[edge.childFormId])
            .whereType<PackagingFormRecord>()
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    for (final child in children) {
      visit(child);
    }
  }

  for (final form in forms.where((f) => !incoming.contains(f.formId))) {
    visit(form);
  }
  for (final form in forms) {
    visit(form);
  }
  return ordered;
}

String _formPath(
  List<PackagingFormRecord> forms,
  List<PackagingEdgeRecord> edges,
  String formId,
) {
  final names = <String>[];
  var current = formId;
  final seen = <String>{};
  while (seen.add(current)) {
    final form = forms.where((f) => f.formId == current).firstOrNull;
    if (form == null) break;
    names.insert(0, form.name);
    final incoming = edges
        .where((edge) => !edge.removed && edge.childFormId == current)
        .toList();
    if (incoming.isEmpty) break;
    current = incoming.first.parentFormId;
  }
  return names.join('/');
}

String _formQty(List<PackagingEdgeRecord> edges, String formId) {
  final incoming = edges
      .where((edge) => !edge.removed && edge.childFormId == formId)
      .toList();
  return incoming.isEmpty ? '' : '${incoming.first.qty}';
}

/// 商品档案包 v2 空白模板文件名。
const String productPackageV2TemplateFileName = '商品档案包模板_v2.csv';

/// 生成 v2 商品档案包空白模板（UTF-8 带 BOM，每形态一行示例）。
String buildProductPackageV2Template() {
  final StringBuffer buffer = StringBuffer('\uFEFF');
  buffer.writeln(productPackageV2CsvHeader);
  buffer.writeln('中华（烟）,烟,在售,条,条,690001,700,');
  buffer.writeln('中华（烟）,烟,在售,条/盒,盒,690002,70,10');
  buffer.writeln('中华（烟）,烟,在售,条/盒/支,支,690003,3.5,20');
  buffer.writeln();
  buffer.writeln('【填写说明】');
  buffer.writeln('1. 每行一个包装形态；同一商品的多行用相同「商品名称」归组。');
  buffer.writeln('2. form_path 是根→该形态的路径（如 条/盒/支）；form_qty 是相对上级的含量（根形态留空）。');
  buffer.writeln('3. form_barcode 多个条码用 | 分隔；form_price 是该形态的独立售价。');
  return buffer.toString();
}
