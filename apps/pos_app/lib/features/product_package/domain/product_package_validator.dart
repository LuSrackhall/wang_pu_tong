/// 商品档案包行级校验：逐行字段校验，错误行不阻断其它行。
library;

import 'product_package_models.dart';
import 'product_package_spec.dart';

/// SKU/条码 trim 后的最大字符数。
const int productPackageMaxSkuLength = 64;

/// 商品名称 trim 后的最大字符数。
const int productPackageMaxNameLength = 100;

/// 初始售价允许的写法：非负整数或最多两位小数。
final RegExp _initialPricePattern = RegExp(r'^\d+(\.\d{1,2})?$');

/// 单行校验结果。
///
/// [product] 仅在字段全部通过时非空；[initialPriceProvided] 记录原始售价列
/// 是否填写，供预检判断「新增行」是否缺必填售价。
class ProductPackageRowValidation {
  const ProductPackageRowValidation({
    required this.row,
    this.product,
    this.initialPriceProvided = false,
    this.issues = const <ProductPackageIssue>[],
  });

  final ProductPackageRow row;
  final ProductPackageProduct? product;
  final bool initialPriceProvided;
  final List<ProductPackageIssue> issues;

  /// 字段是否全部通过校验。
  bool get isValid => issues.isEmpty;

  /// 合并后的可读原因（不含「第 N 行：」前缀）。
  String get reason =>
      issues.map((ProductPackageIssue issue) => issue.message).join('；');
}

/// 校验一行商品档案包数据，返回规范化商品或逐项原因。
///
/// 规则（TS-006 / BR-005~BR-007）：
/// - SKU/条码：必填，trim 后 1–64 字符，保留前导 0（按文本处理，不转数字）。
/// - 商品名称：必填，trim 后 1–100 字符。
/// - 初始售价：填了就必须是 ≥0 且最多两位小数；留空本身不在此报错，
///   由预检按「新增行必填」判定。
/// - 状态：留空默认在售，只认「在售」/「停用」。
/// - 分类留空=未分类，单位留空=件。
ProductPackageRowValidation validateProductPackageRow(ProductPackageRow row) {
  final List<ProductPackageIssue> issues = <ProductPackageIssue>[];

  void addIssue(String message) {
    issues.add(
      ProductPackageIssue(lineNumber: row.lineNumber, message: message),
    );
  }

  final String sku = (row.value(ProductPackageColumn.sku) ?? '').trim();
  if (sku.isEmpty) {
    addIssue('SKU/条码 必填');
  } else if (sku.runes.length > productPackageMaxSkuLength) {
    addIssue(
      'SKU/条码 最多 $productPackageMaxSkuLength 个字符（当前 ${sku.runes.length}）',
    );
  }

  final String name = (row.value(ProductPackageColumn.name) ?? '').trim();
  if (name.isEmpty) {
    addIssue('商品名称 必填');
  } else if (name.runes.length > productPackageMaxNameLength) {
    addIssue(
      '商品名称 最多 $productPackageMaxNameLength 个字符（当前 ${name.runes.length}）',
    );
  }

  final String priceText = (row.value(ProductPackageColumn.initialPrice) ?? '')
      .trim();
  final bool initialPriceProvided = priceText.isNotEmpty;
  num initialPrice = 0;
  if (initialPriceProvided) {
    if (_initialPricePattern.hasMatch(priceText)) {
      initialPrice = num.parse(priceText);
    } else {
      addIssue('初始售价 须 ≥0 且最多两位小数');
    }
  }

  final String statusText = (row.value(ProductPackageColumn.active) ?? '')
      .trim();
  final bool? active = parseProductPackageActive(statusText);
  if (active == null) {
    addIssue('状态 须为「在售」或「停用」');
  }

  final String category = normalizeProductPackageCategory(
    row.value(ProductPackageColumn.category),
  );
  final String unit = normalizeProductPackageUnit(
    row.value(ProductPackageColumn.unit),
  );

  final ProductPackageProduct? product = issues.isEmpty
      ? ProductPackageProduct(
          sku: sku,
          name: name,
          category: category,
          unit: unit,
          initialPrice: initialPrice,
          active: active ?? productPackageDefaultActive,
        )
      : null;

  return ProductPackageRowValidation(
    row: row,
    product: product,
    initialPriceProvided: initialPriceProvided,
    issues: List<ProductPackageIssue>.unmodifiable(issues),
  );
}
