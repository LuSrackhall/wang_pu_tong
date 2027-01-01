import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/product_package/domain/product_package_models.dart';
import 'package:pos_app/features/product_package/domain/product_package_spec.dart';

void main() {
  group('ProductPackageColumn 固定列序', () {
    test('8 列固定列序与表头', () {
      expect(productPackageFormatVersion, 2);
      expect(ProductPackageColumn.values, <ProductPackageColumn>[
        ProductPackageColumn.sku,
        ProductPackageColumn.name,
        ProductPackageColumn.category,
        ProductPackageColumn.unit,
        ProductPackageColumn.initialPrice,
        ProductPackageColumn.active,
        ProductPackageColumn.groupKey,
        ProductPackageColumn.pairTargets,
      ]);
      expect(
        ProductPackageColumn.values
            .map((ProductPackageColumn column) => column.header)
            .toList(),
        <String>[
          '条码(sku)',
          '商品名称(name)',
          '分类(category)',
          '单位(unit)',
          '初始售价(initial_price)',
          '状态(active)',
          '同款组(group_key)',
          '拆箱搭配(pair_targets)',
        ],
      );
      expect(
        ProductPackageColumn.values
            .map((ProductPackageColumn column) => column.header)
            .join(','),
        productPackageCsvHeader,
      );
      expect(
        productPackageCsvHeader,
        '条码(sku),商品名称(name),分类(category),单位(unit),初始售价(initial_price),状态(active),同款组(group_key),拆箱搭配(pair_targets)',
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
      expect(ProductPackageColumn.fromHeader('条码'), ProductPackageColumn.sku);
      expect(
        ProductPackageColumn.fromHeader('同款组(group_key)'),
        ProductPackageColumn.groupKey,
      );
      expect(
        ProductPackageColumn.fromHeader('同款组'),
        ProductPackageColumn.groupKey,
      );
      expect(
        ProductPackageColumn.fromHeader(' group_key '),
        ProductPackageColumn.groupKey,
      );
      expect(
        ProductPackageColumn.fromHeader('拆箱搭配（pair_targets）'),
        ProductPackageColumn.pairTargets,
      );
      expect(
        ProductPackageColumn.fromHeader('pair_targets'),
        ProductPackageColumn.pairTargets,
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
      expect(product.formatVersion, 1);
      expect(product.groupKey, isNull);
      expect(product.pairTargets, isEmpty);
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

    test('v1 即使填了关联字段 canonical JSON 仍严格 6 键且哈希不变', () {
      const ProductPackageProduct v1 = ProductPackageProduct(
        sku: '00123',
        name: '可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: 3.5,
        active: true,
        groupKey: 'g:d52ce42dc307e1f1',
        pairTargets: <String>['00124'],
      );
      expect(v1.toCanonicalJson().keys.toList(), <String>[
        'sku',
        'name',
        'category',
        'unit',
        'initial_price',
        'active',
      ]);
      expect(
        computeProductPackageContentHash(<ProductPackageProduct>[v1]),
        'sha256:00fa220d5118eaf303949e812477474f66a25eb3fbd77644055d155e97e70e96',
      );
    });

    test('v2 canonical JSON 为 8 键且关联字段纳入 content_hash', () {
      const ProductPackageProduct v2 = ProductPackageProduct(
        sku: '00123',
        name: '可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: 3.5,
        active: true,
        formatVersion: 2,
        groupKey: 'g:d52ce42dc307e1f1',
        pairTargets: <String>['00124'],
      );
      expect(v2.toCanonicalJson().keys.toList(), <String>[
        'sku',
        'name',
        'category',
        'unit',
        'initial_price',
        'active',
        'group_key',
        'pair_targets',
      ]);
      final String hash = computeProductPackageContentHash(
        <ProductPackageProduct>[v2],
      );
      expect(
        hash,
        'sha256:1218d38b232cc27545321ac4798d042ca849000c0795bdfc90b53338ae47c7fb',
      );
      const ProductPackageProduct v2OtherGroup = ProductPackageProduct(
        sku: '00123',
        name: '可乐',
        category: '饮料',
        unit: '瓶',
        initialPrice: 3.5,
        active: true,
        formatVersion: 2,
        groupKey: 'g:0123456789abcdef',
        pairTargets: <String>['00124'],
      );
      expect(
        computeProductPackageContentHash(<ProductPackageProduct>[v2OtherGroup]),
        isNot(hash),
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

  group('v2 组键与关联值对象', () {
    test('productPackageGroupKeyFor 顺序无关、去重且稳定输出 g:<16hex>', () {
      expect(productPackageGroupKeyPrefix, 'g:');
      expect(productPackagePairSeparator, '|');
      final String key = productPackageGroupKeyFor(<String>['00123', '00124']);
      expect(key, 'g:d52ce42dc307e1f1');
      expect(RegExp(r'^g:[0-9a-f]{16}$').hasMatch(key), isTrue);
      expect(
        productPackageGroupKeyFor(<String>['00124', '00123', '00124']),
        key,
      );
      expect(productPackageGroupKeyFor(<String>['00123']), isNot(key));
      expect(
        productPackageGroupKeyFor(<String>['ab', 'c']),
        isNot(productPackageGroupKeyFor(<String>['a', 'bc'])),
      );
    });

    test('ProductPackageGroup / ProductPackagePair JSON 往返与相等性', () {
      const ProductPackageGroup group = ProductPackageGroup(
        groupKey: 'g:d52ce42dc307e1f1',
        skus: <String>['00123', '00124'],
      );
      expect(ProductPackageGroup.fromJson(group.toJson()), group);
      expect(group.toJson(), <String, Object?>{
        'group_key': 'g:d52ce42dc307e1f1',
        'skus': <String>['00123', '00124'],
      });

      const ProductPackagePair pair = ProductPackagePair(
        sourceSku: '00124',
        targetSku: '00123',
      );
      expect(ProductPackagePair.fromJson(pair.toJson()), pair);
      expect(pair.toJson(), <String, Object?>{
        'source_sku': '00124',
        'target_sku': '00123',
      });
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
        message: '条码 必填',
      );
      expect(issue.text, '第 3 行：条码 必填');
    });
  });
}
