import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/product_package/domain/product_package_models.dart';
import 'package:pos_app/features/product_package/domain/product_package_spec.dart';
import 'package:pos_app/features/product_package/domain/product_package_validator.dart';

ProductPackageRow _row(
  int lineNumber, {
  String? sku,
  String? name,
  String? category,
  String? unit,
  String? initialPrice,
  String? active,
}) {
  return ProductPackageRow(
    lineNumber: lineNumber,
    values: <String, String>{
      'sku': sku ?? '',
      'name': name ?? '',
      'category': category ?? '',
      'unit': unit ?? '',
      'initial_price': initialPrice ?? '',
      'active': active ?? '',
    },
  );
}

ProductPackageRow _v2Row(
  int lineNumber, {
  required String sku,
  required String name,
  String category = '饮料',
  String unit = '瓶',
  String initialPrice = '3.50',
  String active = '在售',
  String groupKey = '',
  String pairTargets = '',
}) {
  return ProductPackageRow(
    lineNumber: lineNumber,
    values: <String, String>{
      'sku': sku,
      'name': name,
      'category': category,
      'unit': unit,
      'initial_price': initialPrice,
      'active': active,
      'group_key': groupKey,
      'pair_targets': pairTargets,
    },
  );
}

void main() {
  group('validateProductPackageRow（AC-002、EX-002~EX-006）', () {
    test('EX-002 一行完整字段解析为规范化商品并保留前导 0', () {
      final ProductPackageRowValidation result = validateProductPackageRow(
        _row(
          1,
          sku: '00123',
          name: '可乐',
          category: '饮料',
          unit: '瓶',
          initialPrice: '3.50',
          active: '在售',
        ),
      );
      expect(result.isValid, isTrue);
      expect(result.issues, isEmpty);
      final ProductPackageProduct product = result.product!;
      expect(product.sku, '00123');
      expect(product.name, '可乐');
      expect(product.category, '饮料');
      expect(product.unit, '瓶');
      expect(product.initialPrice, 3.5);
      expect(product.active, isTrue);
      expect(product.formatVersion, 1);
      expect(product.groupKey, isNull);
      expect(product.pairTargets, isEmpty);
      expect(result.groupKey, isNull);
      expect(result.pairTargets, isEmpty);
      expect(result.product!.toCanonicalJson().keys, hasLength(6));
      expect(result.initialPriceProvided, isTrue);
    });

    test('EX-003 SKU 为空报「条码 必填」', () {
      final ProductPackageRowValidation result = validateProductPackageRow(
        _row(3, sku: '   ', name: '可乐', initialPrice: '3.50'),
      );
      expect(result.isValid, isFalse);
      expect(result.issues.single.text, '第 3 行：条码 必填');
    });

    test('EX-004 商品名称为空报「商品名称 必填」', () {
      final ProductPackageRowValidation result = validateProductPackageRow(
        _row(2, sku: 'A-1', name: '', initialPrice: '1.00'),
      );
      expect(result.isValid, isFalse);
      expect(result.reason, '商品名称 必填');
    });

    test('EX-005 初始售价为 -1 报价格规则错误', () {
      final ProductPackageRowValidation result = validateProductPackageRow(
        _row(4, sku: 'A-1', name: '可乐', initialPrice: '-1'),
      );
      expect(result.isValid, isFalse);
      expect(result.reason, '初始售价 须 ≥0 且最多两位小数');
    });

    test('EX-006 分类、单位、状态留空取默认值', () {
      final ProductPackageRowValidation result = validateProductPackageRow(
        _row(5, sku: 'A-1', name: '可乐', initialPrice: '3.50'),
      );
      expect(result.isValid, isTrue);
      final ProductPackageProduct product = result.product!;
      expect(product.category, productPackageDefaultCategory);
      expect(product.unit, productPackageDefaultUnit);
      expect(product.active, isTrue);
    });
  });

  group('字段边界', () {
    test('SKU trim 后 1 与 64 字符合法，65 字符报错', () {
      final ProductPackageRowValidation one = validateProductPackageRow(
        _row(1, sku: 'A', name: '可乐', initialPrice: '0'),
      );
      expect(one.isValid, isTrue);
      final ProductPackageRowValidation sixtyFour = validateProductPackageRow(
        _row(1, sku: 'a' * 64, name: '可乐', initialPrice: '0'),
      );
      expect(sixtyFour.isValid, isTrue);
      final ProductPackageRowValidation sixtyFive = validateProductPackageRow(
        _row(1, sku: 'a' * 65, name: '可乐', initialPrice: '0'),
      );
      expect(sixtyFive.isValid, isFalse);
      expect(sixtyFive.reason, contains('最多 64 个字符'));
    });

    test('商品名称 trim 后 1 与 100 字符合法，101 字符报错', () {
      expect(
        validateProductPackageRow(
          _row(1, sku: 'A', name: '可乐', initialPrice: '0'),
        ).isValid,
        isTrue,
      );
      expect(
        validateProductPackageRow(
          _row(1, sku: 'A', name: '名' * 100, initialPrice: '0'),
        ).isValid,
        isTrue,
      );
      final ProductPackageRowValidation tooLong = validateProductPackageRow(
        _row(1, sku: 'A', name: '名' * 101, initialPrice: '0'),
      );
      expect(tooLong.isValid, isFalse);
      expect(tooLong.reason, contains('最多 100 个字符'));
    });

    test('SKU 前后空白被 trim，前导 0 保留', () {
      final ProductPackageRowValidation result = validateProductPackageRow(
        _row(1, sku: '  00123  ', name: '可乐', initialPrice: '0'),
      );
      expect(result.product!.sku, '00123');
    });

    test('初始售价接受 0、整数与两位小数，拒绝负值、三位小数与文本', () {
      for (final String value in <String>['0', '10', '3.5', '3.50', '0.05']) {
        expect(
          validateProductPackageRow(
            _row(1, sku: 'A', name: '可乐', initialPrice: value),
          ).isValid,
          isTrue,
          reason: '应接受 $value',
        );
      }
      for (final String value in <String>['-1', '3.505', '1.', 'abc', '1,5']) {
        final ProductPackageRowValidation result = validateProductPackageRow(
          _row(1, sku: 'A', name: '可乐', initialPrice: value),
        );
        expect(result.isValid, isFalse, reason: '应拒绝 $value');
        expect(result.reason, '初始售价 须 ≥0 且最多两位小数');
      }
    });

    test('初始售价留空不在此层报错，仅标记未填写', () {
      final ProductPackageRowValidation result = validateProductPackageRow(
        _row(1, sku: 'A', name: '可乐'),
      );
      expect(result.isValid, isTrue);
      expect(result.initialPriceProvided, isFalse);
      expect(result.product!.initialPrice, 0);
    });

    test('状态只认在售/停用，其它值报错', () {
      expect(
        validateProductPackageRow(
          _row(1, sku: 'A', name: '可乐', initialPrice: '0', active: '停用'),
        ).product!.active,
        isFalse,
      );
      final ProductPackageRowValidation invalid = validateProductPackageRow(
        _row(1, sku: 'A', name: '可乐', initialPrice: '0', active: '下架'),
      );
      expect(invalid.isValid, isFalse);
      expect(invalid.reason, '状态 须为「在售」或「停用」');
    });

    test('同一行多个错误合并为原因，行号保留', () {
      final ProductPackageRowValidation result = validateProductPackageRow(
        _row(7, sku: '', name: '', initialPrice: '-1'),
      );
      expect(result.isValid, isFalse);
      expect(result.issues.length, 3);
      expect(result.reason, '条码 必填；商品名称 必填；初始售价 须 ≥0 且最多两位小数');
      expect(result.issues.first.lineNumber, 7);
      expect(result.issues.first.text, '第 7 行：条码 必填');
    });
  });

  group('v2 8 键行与 v1 6 键兼容', () {
    test('手工 6 键 values 按 v1 处理且 contentHash 保持 v1 口径', () {
      final ProductPackageRowValidation result = validateProductPackageRow(
        _row(
          1,
          sku: '00123',
          name: '可乐',
          category: '饮料',
          unit: '瓶',
          initialPrice: '3.50',
          active: '在售',
        ),
      );
      expect(result.isValid, isTrue);
      expect(result.product!.formatVersion, 1);
      expect(
        computeProductPackageContentHash(<ProductPackageProduct>[
          result.product!,
        ]),
        'sha256:00fa220d5118eaf303949e812477474f66a25eb3fbd77644055d155e97e70e96',
      );
    });

    test('v2 8 键 values 解析 group_key 与排序去重后的 pair_targets', () {
      final ProductPackageRowValidation result = validateProductPackageRow(
        _v2Row(
          2,
          sku: '00123',
          name: '可乐',
          groupKey: '  g:0123456789abcdef  ',
          pairTargets: ' 00125 | 00124 | 00125 ',
        ),
      );
      expect(result.isValid, isTrue);
      expect(result.groupKey, 'g:0123456789abcdef');
      expect(result.pairTargets, <String>['00124', '00125']);
      final ProductPackageProduct product = result.product!;
      expect(product.formatVersion, 2);
      expect(product.groupKey, 'g:0123456789abcdef');
      expect(product.pairTargets, <String>['00124', '00125']);
      expect(product.toCanonicalJson().keys.toList(), <String>[
        'sku',
        'name',
        'category',
        'unit',
        'initial_price',
        'active',
        'group_key',
        'pair_targets',
      ]);
      expect(
        computeProductPackageContentHash(<ProductPackageProduct>[product]),
        'sha256:0bb5d6ba57ce10ae515496655058477d10d7b4b108c1e8e0d6fd6bb489167247',
      );
    });

    test('v2 8 键行关联列留空时 groupKey 为 null 且 canonical 仍为 8 键', () {
      final ProductPackageRowValidation result = validateProductPackageRow(
        _v2Row(3, sku: '00123', name: '可乐'),
      );
      expect(result.isValid, isTrue);
      final ProductPackageProduct product = result.product!;
      expect(product.formatVersion, 2);
      expect(product.groupKey, isNull);
      expect(product.pairTargets, isEmpty);
      expect(result.groupKey, isNull);
      expect(result.pairTargets, isEmpty);
      expect(product.toCanonicalJson()['group_key'], isNull);
      expect(product.toCanonicalJson()['pair_targets'], isEmpty);
      expect(product.toCanonicalJson().keys, hasLength(8));
    });
  });
}
