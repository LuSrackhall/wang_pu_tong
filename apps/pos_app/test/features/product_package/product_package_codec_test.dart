import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/product_package/domain/product_package_csv_codec.dart';
import 'package:pos_app/features/product_package/domain/product_package_models.dart';
import 'package:pos_app/features/product_package/domain/product_package_parser.dart';
import 'package:pos_app/features/product_package/domain/product_package_spec.dart';

const String _v1CsvHeader =
    '条码(sku),商品名称(name),分类(category),单位(unit),初始售价(initial_price),状态(active)';

List<int> _bytes(String text) => utf8.encode(text);

void main() {
  group('ProductPackageCsvCodec（RFC 4180）', () {
    test('引号内逗号、双引号转义与内嵌换行', () {
      final List<List<String>> records = ProductPackageCsvCodec.decode(
        '"A""1","可乐, ""大瓶""","多行\n名称",x\r\nnext,row,,,,\r\n',
      );
      expect(records.length, 2);
      expect(records[0][0], 'A"1');
      expect(records[0][1], '可乐, "大瓶"');
      expect(records[0][2], '多行\n名称');
      expect(records[1][0], 'next');
      expect(records[1].length, 6);
    });

    test('encode 对需转义字段加引号并可往返', () {
      final List<List<String>> rows = <List<String>>[
        <String>['sku', 'name'],
        <String>['A"1', '可乐, 大瓶\n装'],
      ];
      final String encoded = ProductPackageCsvCodec.encode(rows);
      expect(encoded, contains('"A""1"'));
      expect(ProductPackageCsvCodec.decode(encoded), rows);
    });

    test('非法引号转义抛出 ProductPackageCsvFormatException', () {
      expect(
        () => ProductPackageCsvCodec.decode('a,"b"c,d'),
        throwsA(isA<ProductPackageCsvFormatException>()),
      );
      expect(
        () => ProductPackageCsvCodec.decode('a,"b'),
        throwsA(isA<ProductPackageCsvFormatException>()),
      );
    });
  });

  group('CSV 文件级解析', () {
    test('UTF-8 BOM + v1 6 列表头解析为 6 列数据行且 formatVersion=1', () {
      final ProductPackageParseResult result = parseProductPackageFile(
        fileName: '商品档案包_总店_20261216-000000.csv',
        bytes: _bytes('\uFEFF$_v1CsvHeader\r\n00123,可乐,饮料,瓶,3.50,在售\r\n'),
      );
      expect(result.formatVersion, 1);
      expect(result.groups, isEmpty);
      expect(result.pairs, isEmpty);
      expect(result.rows.length, 1);
      expect(result.warnings, isEmpty);
      final row = result.rows.single;
      expect(row.lineNumber, 1);
      expect(row.values, <String, String>{
        'sku': '00123',
        'name': '可乐',
        'category': '饮料',
        'unit': '瓶',
        'initial_price': '3.50',
        'active': '在售',
      });
    });

    test('v2 8 列表头解析为 8 键数据行并派生 groups/pairs', () {
      const String groupKey = 'g:d52ce42dc307e1f1';
      final ProductPackageParseResult result = parseProductPackageFile(
        fileName: '商品档案包_总店_20261216-000000.csv',
        bytes: _bytes(
          '\uFEFF$productPackageCsvHeader\r\n'
          '00123,可乐,饮料,瓶,3.50,在售,$groupKey,00124\r\n'
          '00124,雪碧,饮料,瓶,3.50,在售,$groupKey,\r\n',
        ),
      );
      expect(result.formatVersion, 2);
      expect(result.warnings, isEmpty);
      expect(result.rows, hasLength(2));
      expect(result.rows[0].values, <String, String>{
        'sku': '00123',
        'name': '可乐',
        'category': '饮料',
        'unit': '瓶',
        'initial_price': '3.50',
        'active': '在售',
        'group_key': groupKey,
        'pair_targets': '00124',
      });
      expect(result.rows[1].values['group_key'], groupKey);
      expect(result.rows[1].values['pair_targets'], '');
      expect(result.groups, <ProductPackageGroup>[
        const ProductPackageGroup(
          groupKey: groupKey,
          skus: <String>['00123', '00124'],
        ),
      ]);
      expect(result.pairs, <ProductPackagePair>[
        const ProductPackagePair(sourceSku: '00123', targetSku: '00124'),
      ]);
    });

    test('半 v2 表头（只含 group_key 或只含 pair_targets）整包拒绝', () {
      for (final String partialHeader in <String>[
        '$_v1CsvHeader,同款组(group_key)',
        '$_v1CsvHeader,拆箱搭配(pair_targets)',
      ]) {
        expect(
          () =>
              parseProductPackageCsv('$partialHeader\n00123,可乐,饮料,瓶,3.50,在售,'),
          throwsA(
            isA<ProductPackageFileError>().having(
              (ProductPackageFileError error) => error.message,
              'message',
              contains('半 v2 表头'),
            ),
          ),
        );
      }
    });

    test('表头列名归一：纯中文名与纯英文 key 均可接受', () {
      final ProductPackageParseResult chinese = parseProductPackageCsv(
        '条码,商品名称,分类,单位,初始售价,状态\n00123,可乐,饮料,瓶,3.50,在售',
      );
      final ProductPackageParseResult keys = parseProductPackageCsv(
        'sku,name,category,unit,initial_price,active\n00123,可乐,饮料,瓶,3.50,在售',
      );
      expect(chinese.formatVersion, 1);
      expect(keys.formatVersion, 1);
      expect(chinese.rows.single.values['name'], '可乐');
      expect(keys.rows.single.values['name'], '可乐');

      final ProductPackageParseResult chineseV2 = parseProductPackageCsv(
        '条码,商品名称,分类,单位,初始售价,状态,同款组,拆箱搭配\n'
        '00123,可乐,饮料,瓶,3.50,在售,,00124\n'
        '00124,雪碧,饮料,瓶,3.50,在售,,',
      );
      expect(chineseV2.formatVersion, 2);
      expect(chineseV2.rows.first.values['pair_targets'], '00124');
      expect(chineseV2.pairs.single.targetSku, '00124');
    });

    test('引号转义与内嵌换行正常解析', () {
      final ProductPackageParseResult result = parseProductPackageCsv(
        '$productPackageCsvHeader\n'
        '"A""1","可乐, ""大瓶""","饮料","瓶","3.50","在售","",""\n'
        '"B2","多行\n名称","","","0","停用","",""\n',
      );
      expect(result.formatVersion, 2);
      expect(result.rows.length, 2);
      expect(result.rows[0].values['sku'], 'A"1');
      expect(result.rows[0].values['name'], '可乐, "大瓶"');
      expect(result.rows[1].values['name'], '多行\n名称');
      expect(result.rows[1].lineNumber, 2);
    });

    test('未知列只记 warning 并忽略，group_key/pair_targets 已是已知列', () {
      final ProductPackageParseResult result = parseProductPackageCsv(
        '$productPackageCsvHeader,备注\n00123,可乐,饮料,瓶,3.50,在售,,,这是备注',
      );
      expect(result.rows.single.values['sku'], '00123');
      expect(result.rows.single.values['group_key'], '');
      expect(result.rows.single.values['pair_targets'], '');
      expect(result.warnings.length, 1);
      expect(result.warnings.single.message, contains('未知列'));
      expect(result.warnings.single.message, contains('备注'));
    });

    test('v2 pair_targets 未知条码、重复方向或空段由 parser 层拒绝', () {
      expect(
        () => parseProductPackageCsv(
          '$productPackageCsvHeader\n00123,可乐,饮料,瓶,3.50,在售,,99999',
        ),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('未知条码'),
          ),
        ),
      );
      expect(
        () => parseProductPackageCsv(
          '$productPackageCsvHeader\n'
          '00123,可乐,饮料,瓶,3.50,在售,,00124|00124\n'
          '00124,雪碧,饮料,瓶,3.50,在售,,',
        ),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('重复方向'),
          ),
        ),
      );
      expect(
        () => parseProductPackageCsv(
          '$productPackageCsvHeader\n'
          '00123,可乐,饮料,瓶,3.50,在售,,00124|\n'
          '00124,雪碧,饮料,瓶,3.50,在售,,',
        ),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('空段'),
          ),
        ),
      );
    });

    test('缺表头整包拒绝', () {
      expect(
        () => parseProductPackageFile(fileName: 'empty.csv', bytes: _bytes('')),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('缺表头'),
          ),
        ),
      );
      expect(
        () => parseProductPackageCsv('00123,可乐,饮料,瓶,3.50,在售'),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('缺表头'),
          ),
        ),
      );
      expect(
        () => parseProductPackageCsv('条码(sku),分类(category)\nA,饮料'),
        throwsA(isA<ProductPackageFileError>()),
      );
    });

    test('重名列整包拒绝', () {
      expect(
        () => parseProductPackageCsv(
          '$productPackageCsvHeader,商品名称(name)\n'
          '00123,可乐,饮料,瓶,3.50,在售,,,可乐',
        ),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('重名'),
          ),
        ),
      );
    });

    test('6 MB 文件整包拒绝', () {
      final List<int> bytes = List<int>.filled(
        productPackageMaxFileBytes + 1,
        0x20,
      );
      expect(
        () => parseProductPackageFile(fileName: 'big.csv', bytes: bytes),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('5 MB'),
          ),
        ),
      );
    });

    test('10001 数据行整包拒绝；10000 行允许', () {
      final String oneRow = 'A,商品,分类,件,1,在售,,';
      final String over =
          '$productPackageCsvHeader\n'
          '${List<String>.filled(productPackageMaxDataRows + 1, oneRow).join('\n')}';
      expect(
        () => parseProductPackageCsv(over),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('10,000'),
          ),
        ),
      );
      final String exact =
          '$productPackageCsvHeader\n'
          '${List<String>.filled(productPackageMaxDataRows, oneRow).join('\n')}';
      expect(
        parseProductPackageCsv(exact).rows.length,
        productPackageMaxDataRows,
      );
    });

    test('不支持的扩展名拒绝、非 UTF-8 字节拒绝', () {
      expect(
        () => parseProductPackageFile(
          fileName: '商品档案包.txt',
          bytes: _bytes(productPackageCsvHeader),
        ),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('.csv'),
          ),
        ),
      );
      expect(
        () => parseProductPackageFile(
          fileName: 'bad.csv',
          bytes: <int>[0xFF, 0xFE, 0xFD],
        ),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('UTF-8'),
          ),
        ),
      );
    });
  });

  group('JSON 信封解析', () {
    Map<String, Object?> envelope({
      Object? format = productPackageFormat,
      Object? formatVersion = 1,
      Object? products,
      Object? groups,
      Object? pairs,
    }) {
      return <String, Object?>{
        'format': format,
        'format_version': formatVersion,
        'manifest': <String, Object?>{
          'name': '商品档案包',
          'count': 1,
          'content_hash': 'sha256:abc',
        },
        'groups': groups,
        'pairs': pairs,
        'products':
            products ??
            <Object?>[
              <String, Object?>{
                'sku': '00123',
                'name': '可乐',
                'category': '饮料',
                'unit': '瓶',
                'initial_price': 3.5,
                'active': true,
              },
            ],
      };
    }

    test('JSON 信封解析为与 CSV 同字段的数据行', () {
      final ProductPackageParseResult result = parseProductPackageFile(
        fileName: '商品档案包.json',
        bytes: utf8.encode('\uFEFF${jsonEncode(envelope())}'),
      );
      expect(result.rows.length, 1);
      expect(result.formatVersion, 1);
      expect(result.groups, isEmpty);
      expect(result.pairs, isEmpty);
      expect(result.rows.single.values, <String, String>{
        'sku': '00123',
        'name': '可乐',
        'category': '饮料',
        'unit': '瓶',
        'initial_price': '3.5',
        'active': '在售',
      });
      expect(result.rows.single.values['initial_price'], '3.5');
      expect(result.rows.single.values['active'], '在售');
    });

    test('v1 JSON 即使产品对象带 group_key/pair_targets 也按 v1 忽略', () {
      final ProductPackageParseResult result = parseProductPackageJson(
        jsonEncode(
          envelope(
            formatVersion: 1,
            products: <Object?>[
              <String, Object?>{
                'sku': '00123',
                'name': '可乐',
                'category': '饮料',
                'unit': '瓶',
                'initial_price': 3.5,
                'active': true,
                'group_key': 'g:d52ce42dc307e1f1',
                'pair_targets': <String>['00124'],
              },
            ],
          ),
        ),
      );
      expect(result.formatVersion, 1);
      expect(result.groups, isEmpty);
      expect(result.pairs, isEmpty);
      expect(result.rows.single.values.keys, hasLength(6));
      expect(result.rows.single.values.containsKey('group_key'), isFalse);
      expect(result.rows.single.values.containsKey('pair_targets'), isFalse);
    });

    test('format_version=2 接受并解析 8 键行与顶层 groups/pairs 节', () {
      const String groupKey = 'g:d52ce42dc307e1f1';
      final ProductPackageParseResult result = parseProductPackageJson(
        jsonEncode(
          envelope(
            formatVersion: 2,
            groups: <Object?>[
              <String, Object?>{
                'group_key': groupKey,
                'skus': <String>['00124', '00123'],
              },
            ],
            pairs: <Object?>[
              <String, Object?>{'source_sku': '00123', 'target_sku': '00124'},
            ],
            products: <Object?>[
              <String, Object?>{
                'sku': '00123',
                'name': '可乐',
                'category': '饮料',
                'unit': '瓶',
                'initial_price': 3.5,
                'active': true,
                'group_key': groupKey,
                'pair_targets': <String>['00124'],
              },
              <String, Object?>{
                'sku': '00124',
                'name': '雪碧',
                'category': '饮料',
                'unit': '瓶',
                'initial_price': 3.5,
                'active': true,
                'group_key': groupKey,
                'pair_targets': <String>[],
              },
            ],
          ),
        ),
      );
      expect(result.formatVersion, 2);
      expect(result.warnings, isEmpty);
      expect(result.rows, hasLength(2));
      expect(result.rows[0].values['group_key'], groupKey);
      expect(result.rows[0].values['pair_targets'], '00124');
      expect(result.rows[1].values['group_key'], groupKey);
      expect(result.rows[1].values['pair_targets'], '');
      expect(result.groups, <ProductPackageGroup>[
        const ProductPackageGroup(
          groupKey: groupKey,
          skus: <String>['00123', '00124'],
        ),
      ]);
      expect(result.pairs, <ProductPackagePair>[
        const ProductPackagePair(sourceSku: '00123', targetSku: '00124'),
      ]);
    });

    test('format_version=2 关联列为空时解析为空 groups/pairs', () {
      final ProductPackageParseResult result = parseProductPackageJson(
        jsonEncode(
          envelope(
            formatVersion: 2,
            groups: const <Object?>[],
            pairs: const <Object?>[],
            products: <Object?>[
              <String, Object?>{
                'sku': '00123',
                'name': '可乐',
                'category': '饮料',
                'unit': '瓶',
                'initial_price': 3.5,
                'active': true,
                'group_key': null,
                'pair_targets': <String>[],
              },
            ],
          ),
        ),
      );
      expect(result.formatVersion, 2);
      expect(result.groups, isEmpty);
      expect(result.pairs, isEmpty);
      expect(result.rows.single.values['group_key'], '');
      expect(result.rows.single.values['pair_targets'], '');
    });

    test('v2 JSON 顶层 groups/pairs 与每行不一致或引用未知条码整包拒绝', () {
      const String groupKey = 'g:d52ce42dc307e1f1';
      expect(
        () => parseProductPackageJson(
          jsonEncode(
            envelope(
              formatVersion: 2,
              groups: const <Object?>[],
              pairs: const <Object?>[],
              products: <Object?>[
                <String, Object?>{
                  'sku': '00123',
                  'name': '可乐',
                  'group_key': groupKey,
                  'pair_targets': <String>[],
                },
              ],
            ),
          ),
        ),
        throwsA(isA<ProductPackageFileError>()),
      );
      expect(
        () => parseProductPackageJson(
          jsonEncode(
            envelope(
              formatVersion: 2,
              groups: <Object?>[
                <String, Object?>{
                  'group_key': groupKey,
                  'skus': <String>['99999'],
                },
              ],
              pairs: const <Object?>[],
              products: <Object?>[
                <String, Object?>{
                  'sku': '00123',
                  'name': '可乐',
                  'group_key': groupKey,
                  'pair_targets': <String>[],
                },
              ],
            ),
          ),
        ),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('未知条码'),
          ),
        ),
      );
    });

    test('未知 format_version=3 或 0 整包拒绝并说明不支持', () {
      for (final int unsupported in <int>[0, 3]) {
        expect(
          () => parseProductPackageJson(
            jsonEncode(envelope(formatVersion: unsupported)),
          ),
          throwsA(
            isA<ProductPackageFileError>().having(
              (ProductPackageFileError error) => error.message,
              'message',
              contains('format_version'),
            ),
          ),
        );
      }
    });

    test('format 不对 / products 不是数组 整包拒绝', () {
      expect(
        () => parseProductPackageJson(jsonEncode(envelope(format: 'other'))),
        throwsA(isA<ProductPackageFileError>()),
      );
      expect(
        () => parseProductPackageJson(
          jsonEncode(envelope(products: <String, Object?>{'a': 1})),
        ),
        throwsA(isA<ProductPackageFileError>()),
      );
    });

    test('JSON 未知字段只 warning 并忽略', () {
      final ProductPackageParseResult result = parseProductPackageJson(
        jsonEncode(
          envelope(
            products: <Object?>[
              <String, Object?>{
                'sku': '00123',
                'name': '可乐',
                'category': '饮料',
                'unit': '瓶',
                'initial_price': 3.5,
                'active': false,
                '备注': '多出来的',
              },
            ],
          ),
        ),
      );
      expect(result.rows.single.values['active'], '停用');
      expect(result.warnings.single.message, contains('备注'));
    });
  });
}
