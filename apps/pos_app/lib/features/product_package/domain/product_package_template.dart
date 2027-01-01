import '../../backup/data/backup_file_service.dart';
import 'product_package_spec.dart';

/// 商品档案包空白模板的下载文件名。
const String productPackageTemplateFileName = '商品档案包模板.csv';

/// 空白模板的 2–3 行示例（列序与固定表头一致）。
const List<List<String>> productPackageTemplateExampleRows = <List<String>>[
  <String>['00123', '可乐', '饮料', '瓶', '3.50', '在售', '', ''],
  <String>['00124', '雪碧', '饮料', '瓶', '3.50', '在售', '', ''],
  <String>['00125', '矿泉水', '饮料', '瓶', '2.00', '在售', '', ''],
];

/// 模板「填写说明」中一列的说明：含义、是否必填、长度/格式与示例。
class ProductPackageTemplateColumnGuide {
  const ProductPackageTemplateColumnGuide({
    required this.column,
    required this.meaning,
    required this.requiredRule,
    required this.formatRule,
    required this.example,
  });

  final ProductPackageColumn column;
  final String meaning;
  final String requiredRule;
  final String formatRule;
  final String example;
}

/// 模板「填写说明」的逐列说明。
const List<ProductPackageTemplateColumnGuide>
productPackageTemplateColumnGuides = <ProductPackageTemplateColumnGuide>[
  ProductPackageTemplateColumnGuide(
    column: ProductPackageColumn.sku,
    meaning: '商品唯一编码（条码），全店唯一，保留前导 0',
    requiredRule: '必填',
    formatRule: '1-64 个字符',
    example: '00123',
  ),
  ProductPackageTemplateColumnGuide(
    column: ProductPackageColumn.name,
    meaning: '商品名称',
    requiredRule: '必填',
    formatRule: '1-100 个字符',
    example: '可乐',
  ),
  ProductPackageTemplateColumnGuide(
    column: ProductPackageColumn.category,
    meaning: '商品分类，自由文本',
    requiredRule: '选填',
    formatRule: '空=未分类',
    example: '饮料',
  ),
  ProductPackageTemplateColumnGuide(
    column: ProductPackageColumn.unit,
    meaning: '计量单位',
    requiredRule: '选填',
    formatRule: '空=件',
    example: '瓶',
  ),
  ProductPackageTemplateColumnGuide(
    column: ProductPackageColumn.initialPrice,
    meaning: '新增行商品的初始售价',
    requiredRule: '新增行必填',
    formatRule: '≥0 且最多两位小数',
    example: '3.50',
  ),
  ProductPackageTemplateColumnGuide(
    column: ProductPackageColumn.active,
    meaning: '商品状态',
    requiredRule: '选填',
    formatRule: '在售/停用，空=在售',
    example: '在售',
  ),
  ProductPackageTemplateColumnGuide(
    column: ProductPackageColumn.groupKey,
    meaning: '同款组标识（同组各行填相同 group_key）',
    requiredRule: '选填',
    formatRule: 'g:<16 位 hex>，同组各行一致',
    example: 'g:0123456789abcdef',
  ),
  ProductPackageTemplateColumnGuide(
    column: ProductPackageColumn.pairTargets,
    meaning: '拆箱搭配目标条码（本行为源条码）',
    requiredRule: '选填',
    formatRule: '目标条码列表，多个用 | 分隔，按条码升序去重',
    example: '00124|00125',
  ),
];

/// 生成可下载的商品档案包空白模板（UTF-8 带 BOM）。
///
/// 第一行为固定表头（中文列名 + 英文 key 并列），随后 2–3 行示例，并附
/// 「填写说明」：每列含义、是否必填、长度/格式与示例。
String buildProductPackageTemplate() {
  final StringBuffer buffer = StringBuffer('\uFEFF');
  buffer.writeln(productPackageCsvHeader);
  for (final List<String> row in productPackageTemplateExampleRows) {
    buffer.writeln(_csvRow(row));
  }
  buffer.writeln();
  buffer.writeln('【填写说明】');
  buffer.writeln('列名 | 含义 | 是否必填 | 长度/格式 | 示例');
  for (final ProductPackageTemplateColumnGuide guide
      in productPackageTemplateColumnGuides) {
    buffer.writeln(
      '${guide.column.header} | ${guide.meaning} | ${guide.requiredRule} | '
      '${guide.formatRule} | ${guide.example}',
    );
  }
  buffer.writeln();
  buffer.writeln('1. 第一行为固定表头，请勿修改；数据从第二行开始，一行一个商品。');
  buffer.writeln('2. 条码 与 商品名称 为必填；分类留空默认「未分类」，单位留空默认「件」，状态留空默认「在售」。');
  buffer.writeln('3. 初始售价为新增行必填，须 ≥0 且最多两位小数（如 3.50）。');
  buffer.writeln(
    '4. 同款组(group_key) 与 拆箱搭配(pair_targets) 为选填；同组各行填相同 group_key，多个目标条码用 | 分隔。',
  );
  buffer.writeln('5. 请按示例行格式填写后，删除示例行与「填写说明」再导入。');
  return buffer.toString();
}

/// 通过 BackupFileService 保存商品档案包空白模板，返回保存后的路径。
Future<String> saveProductPackageTemplate(BackupFileService fileService) {
  return fileService.saveExport(
    productPackageTemplateFileName,
    buildProductPackageTemplate(),
  );
}

String _csvRow(List<String> cells) => cells.map(_csvCell).join(',');

String _csvCell(String value) {
  final bool needsQuotes =
      value.contains(',') ||
      value.contains('"') ||
      value.contains('\n') ||
      value.contains('\r');
  if (!needsQuotes) {
    return value;
  }
  return '"${value.replaceAll('"', '""')}"';
}
