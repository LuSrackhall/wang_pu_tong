import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/product_package/domain/product_package_csv_codec.dart';
import 'package:pos_app/features/product_package/domain/product_package_parser.dart';
import 'package:pos_app/features/product_package/domain/product_package_spec.dart';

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
    test('UTF-8 BOM + 固定表头解析为 6 列数据行', () {
      final ProductPackageParseResult result = parseProductPackageFile(
        fileName: '商品档案包_总店_20261216-000000.csv',
        bytes: _bytes(
          '\uFEFF$productPackageCsvHeader\r\n00123,可乐,饮料,瓶,3.50,在售\r\n',
        ),
      );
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

    test('表头列名归一：纯中文名与纯英文 key 均可接受', () {
      final ProductPackageParseResult chinese = parseProductPackageCsv(
        'SKU/条码,商品名称,分类,单位,初始售价,状态\n00123,可乐,饮料,瓶,3.50,在售',
      );
      final ProductPackageParseResult keys = parseProductPackageCsv(
        'sku,name,category,unit,initial_price,active\n00123,可乐,饮料,瓶,3.50,在售',
      );
      expect(chinese.rows.single.values['name'], '可乐');
      expect(keys.rows.single.values['name'], '可乐');
    });

    test('引号转义与内嵌换行正常解析', () {
      final ProductPackageParseResult result = parseProductPackageCsv(
        '$productPackageCsvHeader\n'
        '"A""1","可乐, ""大瓶""","饮料","瓶","3.50","在售"\n'
        '"B2","多行\n名称","","","0","停用"\n',
      );
      expect(result.rows.length, 2);
      expect(result.rows[0].values['sku'], 'A"1');
      expect(result.rows[0].values['name'], '可乐, "大瓶"');
      expect(result.rows[1].values['name'], '多行\n名称');
      expect(result.rows[1].lineNumber, 2);
    });

    test('未知列只记 warning 并忽略', () {
      final ProductPackageParseResult result = parseProductPackageCsv(
        '$productPackageCsvHeader,备注\n00123,可乐,饮料,瓶,3.50,在售,这是备注',
      );
      expect(result.rows.single.values['sku'], '00123');
      expect(result.warnings.length, 1);
      expect(result.warnings.single.message, contains('未知列'));
      expect(result.warnings.single.message, contains('备注'));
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
        () => parseProductPackageCsv('SKU/条码(sku),分类(category)\nA,饮料'),
        throwsA(isA<ProductPackageFileError>()),
      );
    });

    test('重名列整包拒绝', () {
      expect(
        () => parseProductPackageCsv(
          '$productPackageCsvHeader,商品名称(name)\n'
          '00123,可乐,饮料,瓶,3.50,在售,可乐',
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
      final String oneRow = 'A,商品,分类,件,1,在售';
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
    }) {
      return <String, Object?>{
        'format': format,
        'format_version': formatVersion,
        'manifest': <String, Object?>{
          'name': '商品档案包',
          'count': 1,
          'content_hash': 'sha256:abc',
        },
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
      expect(result.rows.single.values['sku'], '00123');
      expect(result.rows.single.values['initial_price'], '3.5');
      expect(result.rows.single.values['active'], '在售');
    });

    test('format_version=2 整包拒绝并说明不支持', () {
      expect(
        () => parseProductPackageJson(jsonEncode(envelope(formatVersion: 2))),
        throwsA(
          isA<ProductPackageFileError>().having(
            (ProductPackageFileError error) => error.message,
            'message',
            contains('format_version'),
          ),
        ),
      );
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
