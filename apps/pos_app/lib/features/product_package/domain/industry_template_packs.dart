import 'product_package_models.dart';

/// 行业模板包 manifest 的 type 值。
const String industryTemplatePackType = 'template';

/// 内置行业模板包样例的版本。
const String industryTemplatePackVersion = '1.0.0';

/// 内置行业模板包样例的来源。
const String industryTemplatePackSource = '内置样例';

/// 行业模板包样例的免责说明。
const String industryTemplatePackDisclaimer = '内置样例：只提供品名/分类/单位建议，不承诺条码。';

/// 一个内置只读的行业模板包样例。
class IndustryTemplatePack {
  const IndustryTemplatePack({
    required this.id,
    required this.manifest,
    required this.products,
  });

  final String id;
  final ProductPackageManifest manifest;
  final List<ProductPackageProduct> products;
}

/// 3 个内置只读行业模板包样例：便利店、母婴店、烟酒店/超市基础包。
final List<IndustryTemplatePack> industryTemplatePacks =
    List<IndustryTemplatePack>.unmodifiable(<IndustryTemplatePack>[
      _buildIndustryTemplatePack(
        id: 'convenience-store',
        name: '便利店行业模板包',
        industry: '便利店',
        products: _convenienceStoreProducts,
      ),
      _buildIndustryTemplatePack(
        id: 'mother-baby',
        name: '母婴店行业模板包',
        industry: '母婴店',
        products: _motherBabyProducts,
      ),
      _buildIndustryTemplatePack(
        id: 'tobacco-supermarket',
        name: '烟酒店/超市基础包',
        industry: '烟酒店/超市',
        products: _tobaccoSupermarketProducts,
      ),
    ]);

/// 按行业名找内置模板包；找不到返回 null。
IndustryTemplatePack? industryTemplatePackByIndustry(String industry) {
  for (final IndustryTemplatePack pack in industryTemplatePacks) {
    if (pack.manifest.industry == industry) {
      return pack;
    }
  }
  return null;
}

IndustryTemplatePack _buildIndustryTemplatePack({
  required String id,
  required String name,
  required String industry,
  required List<ProductPackageProduct> products,
}) {
  final List<ProductPackageProduct> readOnlyProducts =
      List<ProductPackageProduct>.unmodifiable(products);
  return IndustryTemplatePack(
    id: id,
    manifest: ProductPackageManifest(
      name: name,
      industry: industry,
      version: industryTemplatePackVersion,
      source: industryTemplatePackSource,
      count: readOnlyProducts.length,
      contentHash: computeProductPackageContentHash(readOnlyProducts),
      type: industryTemplatePackType,
    ),
    products: readOnlyProducts,
  );
}

/// 生成行业模板包无 SKU 行的内部码：`TPL-<行业>-<序号>`。
String industryTemplatePackInternalSku(String industry, int sequence) {
  if (sequence < 1) {
    throw ArgumentError.value(sequence, 'sequence', '序号从 1 开始');
  }
  return 'TPL-$industry-${sequence.toString().padLeft(3, '0')}';
}

/// 为模板包的无 SKU 行生成内部码；生成前查重，冲突顺延。
///
/// [existingSkus] 为店内已有 SKU（查重范围），已用的内部码会被跳过并顺延。
/// 有 SKU 的行原样保留，其 SKU 也参与查重。
List<ProductPackageProduct> assignIndustryTemplatePackInternalSkus(
  IndustryTemplatePack pack, {
  Set<String> existingSkus = const <String>{},
}) {
  final Set<String> taken = <String>{...existingSkus};
  for (final ProductPackageProduct product in pack.products) {
    if (product.sku.trim().isNotEmpty) {
      taken.add(product.sku.trim());
    }
  }

  int sequence = 1;
  final List<ProductPackageProduct> assigned = <ProductPackageProduct>[];
  for (final ProductPackageProduct product in pack.products) {
    if (product.sku.trim().isNotEmpty) {
      assigned.add(product);
      continue;
    }
    String candidate = industryTemplatePackInternalSku(
      pack.manifest.industry,
      sequence,
    );
    while (taken.contains(candidate)) {
      sequence += 1;
      candidate = industryTemplatePackInternalSku(
        pack.manifest.industry,
        sequence,
      );
    }
    taken.add(candidate);
    sequence += 1;
    assigned.add(
      ProductPackageProduct(
        sku: candidate,
        name: product.name,
        category: product.category,
        unit: product.unit,
        initialPrice: product.initialPrice,
        active: product.active,
      ),
    );
  }
  return assigned;
}

/// 模板包导入前的可编辑预览清单：可逐项删行、改 name/category/unit。
class IndustryTemplatePackPreview {
  IndustryTemplatePackPreview(IndustryTemplatePack pack)
    : _products = List<ProductPackageProduct>.of(pack.products);

  final List<ProductPackageProduct> _products;

  List<ProductPackageProduct> get products =>
      List<ProductPackageProduct>.unmodifiable(_products);

  int get length => _products.length;

  /// 删除第 [index] 行。
  void removeAt(int index) {
    _products.removeAt(index);
  }

  /// 修改第 [index] 行的 name/category/unit（未传的字段保持不变）。
  void editAt(int index, {String? name, String? category, String? unit}) {
    final ProductPackageProduct old = _products[index];
    _products[index] = ProductPackageProduct(
      sku: old.sku,
      name: name ?? old.name,
      category: category ?? old.category,
      unit: unit ?? old.unit,
      initialPrice: old.initialPrice,
      active: old.active,
    );
  }
}

const List<ProductPackageProduct> _convenienceStoreProducts =
    <ProductPackageProduct>[
      ProductPackageProduct(sku: '', name: '可乐', category: '饮料', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '雪碧', category: '饮料', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '矿泉水', category: '饮料', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '纯净水', category: '饮料', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '冰红茶', category: '饮料', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '绿茶', category: '饮料', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '橙汁', category: '饮料', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '咖啡', category: '饮料', unit: '罐'),
      ProductPackageProduct(sku: '', name: '牛奶', category: '饮料', unit: '盒'),
      ProductPackageProduct(sku: '', name: '酸奶', category: '饮料', unit: '杯'),
      ProductPackageProduct(sku: '', name: '面包', category: '烘焙', unit: '个'),
      ProductPackageProduct(sku: '', name: '三明治', category: '烘焙', unit: '个'),
      ProductPackageProduct(sku: '', name: '饭团', category: '烘焙', unit: '个'),
      ProductPackageProduct(sku: '', name: '方便面', category: '速食', unit: '袋'),
      ProductPackageProduct(sku: '', name: '火腿肠', category: '速食', unit: '根'),
      ProductPackageProduct(sku: '', name: '卤蛋', category: '速食', unit: '个'),
      ProductPackageProduct(sku: '', name: '薯片', category: '零食', unit: '包'),
      ProductPackageProduct(sku: '', name: '饼干', category: '零食', unit: '包'),
      ProductPackageProduct(sku: '', name: '巧克力', category: '零食', unit: '块'),
      ProductPackageProduct(sku: '', name: '口香糖', category: '零食', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '瓜子', category: '零食', unit: '包'),
      ProductPackageProduct(sku: '', name: '纸巾', category: '日用品', unit: '包'),
      ProductPackageProduct(sku: '', name: '湿巾', category: '日用品', unit: '包'),
      ProductPackageProduct(sku: '', name: '洗手液', category: '日用品', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '牙膏', category: '日用品', unit: '支'),
      ProductPackageProduct(sku: '', name: '牙刷', category: '日用品', unit: '支'),
      ProductPackageProduct(sku: '', name: '洗发水', category: '日用品', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '电池', category: '日用品', unit: '对'),
      ProductPackageProduct(sku: '', name: '打火机', category: '日用品', unit: '个'),
      ProductPackageProduct(sku: '', name: '雨伞', category: '日用品', unit: '把'),
    ];

const List<ProductPackageProduct> _motherBabyProducts = <ProductPackageProduct>[
  ProductPackageProduct(sku: '', name: '婴儿纸尿裤', category: '纸尿裤', unit: '包'),
  ProductPackageProduct(sku: '', name: '婴儿湿巾', category: '洗护用品', unit: '包'),
  ProductPackageProduct(sku: '', name: '奶瓶', category: '喂养用品', unit: '个'),
  ProductPackageProduct(sku: '', name: '奶嘴', category: '喂养用品', unit: '个'),
  ProductPackageProduct(sku: '', name: '婴儿奶粉', category: '奶粉', unit: '罐'),
  ProductPackageProduct(sku: '', name: '婴幼儿米粉', category: '辅食', unit: '盒'),
  ProductPackageProduct(sku: '', name: '婴儿沐浴露', category: '洗护用品', unit: '瓶'),
  ProductPackageProduct(sku: '', name: '婴儿润肤露', category: '洗护用品', unit: '瓶'),
  ProductPackageProduct(sku: '', name: '婴儿洗衣液', category: '洗护用品', unit: '瓶'),
  ProductPackageProduct(sku: '', name: '安抚奶嘴', category: '喂养用品', unit: '个'),
  ProductPackageProduct(sku: '', name: '婴儿爬行垫', category: '寝居用品', unit: '张'),
  ProductPackageProduct(sku: '', name: '婴儿连体衣', category: '服装', unit: '件'),
  ProductPackageProduct(sku: '', name: '婴儿袜子', category: '服装', unit: '双'),
  ProductPackageProduct(sku: '', name: '婴儿抱被', category: '寝居用品', unit: '条'),
  ProductPackageProduct(sku: '', name: '婴儿口水巾', category: '寝居用品', unit: '条'),
  ProductPackageProduct(sku: '', name: '电子体温计', category: '用品', unit: '支'),
  ProductPackageProduct(sku: '', name: '婴儿吸奶器', category: '喂养用品', unit: '台'),
  ProductPackageProduct(sku: '', name: '辅食勺', category: '辅食', unit: '把'),
  ProductPackageProduct(sku: '', name: '儿童水杯', category: '喂养用品', unit: '个'),
  ProductPackageProduct(sku: '', name: '婴儿推车', category: '出行用品', unit: '辆'),
  ProductPackageProduct(sku: '', name: '婴儿安全座椅', category: '出行用品', unit: '个'),
  ProductPackageProduct(sku: '', name: '爽身粉', category: '洗护用品', unit: '盒'),
  ProductPackageProduct(sku: '', name: '护臀膏', category: '洗护用品', unit: '支'),
  ProductPackageProduct(sku: '', name: '婴儿浴巾', category: '寝居用品', unit: '条'),
  ProductPackageProduct(sku: '', name: '婴儿手套', category: '服装', unit: '双'),
  ProductPackageProduct(sku: '', name: '儿童牙刷', category: '洗护用品', unit: '支'),
  ProductPackageProduct(sku: '', name: '婴儿指甲剪', category: '用品', unit: '个'),
  ProductPackageProduct(sku: '', name: '母乳储存袋', category: '喂养用品', unit: '袋'),
  ProductPackageProduct(sku: '', name: '婴儿背带', category: '出行用品', unit: '条'),
  ProductPackageProduct(sku: '', name: '儿童故事书', category: '玩具', unit: '本'),
];

const List<ProductPackageProduct> _tobaccoSupermarketProducts =
    <ProductPackageProduct>[
      ProductPackageProduct(sku: '', name: '白酒', category: '酒类', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '红酒', category: '酒类', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '啤酒', category: '酒类', unit: '罐'),
      ProductPackageProduct(sku: '', name: '黄酒', category: '酒类', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '香烟', category: '烟草', unit: '包'),
      ProductPackageProduct(sku: '', name: '矿泉水', category: '饮料', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '可乐', category: '饮料', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '雪碧', category: '饮料', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '冰红茶', category: '饮料', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '牛奶', category: '饮料', unit: '盒'),
      ProductPackageProduct(sku: '', name: '大米', category: '粮油', unit: '袋'),
      ProductPackageProduct(sku: '', name: '食用油', category: '粮油', unit: '桶'),
      ProductPackageProduct(sku: '', name: '食盐', category: '调味', unit: '袋'),
      ProductPackageProduct(sku: '', name: '酱油', category: '调味', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '食醋', category: '调味', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '味精', category: '调味', unit: '袋'),
      ProductPackageProduct(sku: '', name: '白糖', category: '调味', unit: '袋'),
      ProductPackageProduct(sku: '', name: '方便面', category: '速食', unit: '袋'),
      ProductPackageProduct(sku: '', name: '火腿肠', category: '速食', unit: '根'),
      ProductPackageProduct(sku: '', name: '薯片', category: '零食', unit: '包'),
      ProductPackageProduct(sku: '', name: '饼干', category: '零食', unit: '包'),
      ProductPackageProduct(sku: '', name: '糖果', category: '零食', unit: '袋'),
      ProductPackageProduct(sku: '', name: '瓜子', category: '零食', unit: '包'),
      ProductPackageProduct(sku: '', name: '纸巾', category: '日用品', unit: '包'),
      ProductPackageProduct(sku: '', name: '洗衣液', category: '日用品', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '洗洁精', category: '日用品', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '牙膏', category: '日用品', unit: '支'),
      ProductPackageProduct(sku: '', name: '洗发水', category: '日用品', unit: '瓶'),
      ProductPackageProduct(sku: '', name: '电池', category: '日用品', unit: '对'),
      ProductPackageProduct(sku: '', name: '打火机', category: '日用品', unit: '个'),
    ];
