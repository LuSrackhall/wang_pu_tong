import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/product_package/domain/product_package_models.dart';
import 'package:pos_app/features/product_package/domain/product_package_spec.dart';

void main() {
  group('ProductPackageColumn 固定列序', () {
    test('6 列固定列序与表头', () {
      expect(ProductPackageColumn.values, <ProductPackageColumn>[
        ProductPackageColumn.sku,
        ProductPackageColumn.name,
        ProductPackageColumn.category,
        ProductPackageColumn.unit,
        ProductPackageColumn.initialPrice,
        ProductPackageColumn.active,
      ]);
      expect(
        ProductPackageColumn.values
            .map((ProductPackageColumn column) => column.header)
            .toList(),
        <String>[
          'SKU/条码(sku)',
          '商品名称(name)',
          '分类(category)',
          '单位(unit)',
          '初始售价(initial_price)',
          '状态(active)',
        ],
      );
      expect(
        ProductPackageColumn.values
            .map((ProductPackageColumn column) => column.header)
            .join(','),
        productPackageCsvHeader,
      );
    });

    test('列名归一接受 中文名(英文key)、纯中文名、纯 key', () {
      for (final ProductPackageColumn column in ProductPackageColumn.values) {
        expect(ProductPackageColumn.fromHeader(column.header), column);
        expect(ProductPackageColumn.fromHeader(column.label), column);
        expect(ProductPackageColumn.fromHeader(column.key), column);
      }
      expect(
        ProductPackageColumn.fromHeader(' 商品名称 (name) '),
        ProductPackageColumn.name,
      );
      expect(
        ProductPackageColumn.fromHeader('初始售价（initial_price）'),
        ProductPackageColumn.initialPrice,
      );
      expect(
        ProductPackageColumn.fromHeader('SKU/条码'),
        ProductPackageColumn.sku,
      );
      expect(ProductPackageColumn.fromHeader('unknown'), isNull);
      expect(ProductPackageColumn.fromHeader(''), isNull);
    });
  });

  group('productPackageFileName', () {
    test('商品档案包_<店铺>_<yyyyMMdd-HHmmss>.csv', () {
      expect(
        productPackageFileName('总店', DateTime(2026, 2, 3, 4, 5, 6)),
        '商品档案包_总店_20260203-040506.csv',
      );
    });
  });

  group('默认值', () {
    test('分类空=未分类，单位空=件，状态空默认在售', () {
      expect(normalizeProductPackageCategory(''), '未分类');
      expect(normalizeProductPackageCategory('   '), '未分类');
      expect(normalizeProductPackageCategory('饮料'), '饮料');
      expect(normalizeProductPackageUnit(null), '件');
      expect(normalizeProductPackageUnit('  '), '件');
      expect(parseProductPackageActive(''), isTrue);
      expect(parseProductPackageActive('在售'), isTrue);
      expect(parseProductPackageActive('停用'), isFalse);
      expect(parseProductPackageActive('其它'), isNull);
    });

    test('ProductPackageProduct 默认字段', () {
      const ProductPackageProduct product = ProductPackageProduct(
        sku: '00123',
        name: '可乐',
      );
      expect(product.category, '未分类');
      expect(product.unit, '件');
      expect(product.active, isTrue);
      expect(product.initialPrice, 0);
    });
  });

  group('内容哈希与 batch_id', () {
    test('规范化商品行 canonical JSON 的 UTF-8 sha256', () {
      const ProductPackageProduct product = ProductPackageProduct(
        sku: '00123',
        name: '可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: 3.5,
        active: true,
      );
      expect(
        computeProductPackageContentHash(<ProductPackageProduct>[product]),
        'sha256:00fa220d5118eaf303949e812477474f66a25eb3fbd77644055d155e97e70e96',
      );
    });

    test('哈希按文件行序，字段序 sku→name→category→unit→initial_price→active', () {
      const ProductPackageProduct first = ProductPackageProduct(
        sku: 'A-1',
        name: '红茶',
        category: '未分类',
        unit: '件',
        initialPrice: 0,
        active: false,
      );
      final Map<String, Object?> canonical = first.toCanonicalJson();
      expect(canonical.keys.toList(), <String>[
        'sku',
        'name',
        'category',
        'unit',
        'initial_price',
        'active',
      ]);
      expect(
        computeProductPackageContentHash(<ProductPackageProduct>[first]),
        'sha256:3ecddbc2d721a33444008feba0324abfb31c073cd5a2af6a8f016c0798162b50',
      );
    });

    test('batch_id = product-import-<sha256 前16位>', () {
      const String contentHash =
          'sha256:00fa220d5118eaf303949e812477474f66a25eb3fbd77644055d155e97e70e96';
      expect(
        productPackageBatchId(contentHash),
        'product-import-00fa220d5118eaf3',
      );
      expect(productPackageBatchId(contentHash).length, 31);
    });
  });

  group('共享模型', () {
    test('ProductPackageManifest fromJson/toJson 往返', () {
      final ProductPackageManifest manifest =
          ProductPackageManifest.fromJson(<String, Object?>{
            'name': '商品档案包',
            'industry': '便利店',
            'version': '1',
            'source': 'local',
            'exported_at': '2026-12-16T00:00:00Z',
            'count': 3,
            'content_hash': 'sha256:abc',
          });
      expect(manifest.name, '商品档案包');
      expect(manifest.count, 3);
      expect(manifest.contentHash, 'sha256:abc');
      expect(manifest.toJson()['name'], '商品档案包');
    });

    test('ProductPackageIssue 输出「第 N 行：原因」', () {
      const ProductPackageIssue issue = ProductPackageIssue(
        lineNumber: 3,
        message: 'SKU/条码 必填',
      );
      expect(issue.text, '第 3 行：SKU/条码 必填');
    });
  });
}
