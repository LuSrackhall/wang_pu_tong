import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/product_package/domain/product_package_csv_codec.dart';
import 'package:pos_app/features/product_package/domain/product_package_models.dart';
import 'package:pos_app/features/product_package/domain/product_package_preview.dart';
import 'package:pos_app/features/product_package/domain/product_package_spec.dart';

ProductPackageRow _row(
  int lineNumber, {
  required String sku,
  required String name,
  String category = '饮料',
  String unit = '瓶',
  String initialPrice = '3.50',
  String active = '在售',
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
    },
  );
}

void main() {
  group('ProductPackagePreview 四类计数（TS-005、AC-003、EX-016）', () {
    test('新增/已存在/重复/错误四类计数与逐行原因', () {
      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[
          _row(1, sku: 'A', name: '可乐'),
          _row(2, sku: 'B', name: '雪碧'),
          _row(3, sku: 'B', name: '雪碧重复'),
          _row(4, sku: 'X', name: '已有商品'),
          _row(5, sku: '', name: '缺 SKU'),
        ],
        existingProducts: const <ProductPackageExistingProduct>[
          ProductPackageExistingProduct(sku: 'X'),
        ],
      );

      expect(preview.newCount, 2);
      expect(preview.existingCount, 1);
      expect(preview.duplicateCount, 1);
      expect(preview.errorCount, 1);
      expect(preview.rows.length, 5);

      expect(preview.rows[0].isAdded, isTrue);
      expect(preview.rows[2].isDuplicate, isTrue);
      expect(preview.rows[2].reason, '重复（文件内第 2 行）');
      expect(preview.rows[2].duplicateOfLine, 2);
      expect(preview.rows[3].isExisting, isTrue);
      expect(preview.rows[3].reason, '已存在，跳过');
      expect(preview.rows[4].isError, isTrue);
      expect(preview.rows[4].reason, 'SKU/条码 必填');
      expect(preview.issues.single.lineNumber, 5);
    });

    test('样例口径 100 行：新增 82、已存在 12、重复 3、错误 3', () {
      final List<ProductPackageRow> rows = <ProductPackageRow>[];
      int line = 1;
      for (int i = 0; i < 79; i++) {
        rows.add(_row(line++, sku: 'NEW-$i', name: '新商品$i'));
      }
      for (int i = 0; i < 12; i++) {
        rows.add(_row(line++, sku: 'EXIST-$i', name: '已有$i'));
      }
      for (int i = 0; i < 3; i++) {
        // 同文件重复：先给一个有效首行，再重复。
        rows.add(_row(line++, sku: 'DUP-$i', name: '重复源$i'));
        rows.add(_row(line++, sku: 'DUP-$i', name: '重复副本$i'));
      }
      for (int i = 0; i < 3; i++) {
        rows.add(_row(line++, sku: '', name: '错误$i'));
      }

      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: rows,
        existingProducts: <ProductPackageExistingProduct>[
          for (int i = 0; i < 12; i++)
            ProductPackageExistingProduct(sku: 'EXIST-$i'),
        ],
      );

      // 79 新增 + 3 个重复源首行 = 82 新增；12 已存在；3 重复；3 错误。
      expect(preview.newCount, 82);
      expect(preview.existingCount, 12);
      expect(preview.duplicateCount, 3);
      expect(preview.errorCount, 3);
      expect(preview.rows.length, 100);
    });

    test('错误行不阻断其它行', () {
      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[
          _row(1, sku: 'A', name: '可乐'),
          _row(2, sku: '', name: '错误'),
          _row(3, sku: 'B', name: '雪碧'),
        ],
      );
      expect(preview.errorCount, 1);
      expect(preview.newCount, 2);
      expect(
        preview.productsToCreate.map((ProductPackageProduct p) => p.sku),
        <String>['A', 'B'],
      );
    });
  });

  group('同文件重复（BR-014、EX-007）', () {
    test('首行有效，后续标「重复（文件内第 N 行）」', () {
      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[
          _row(1, sku: 'A', name: '可乐'),
          _row(2, sku: 'B', name: '雪碧'),
          _row(3, sku: 'A', name: '可乐再来'),
        ],
      );
      expect(preview.newCount, 2);
      expect(preview.duplicateCount, 1);
      expect(preview.rows[2].reason, '重复（文件内第 1 行）');
      expect(
        preview.productsToCreate.map((ProductPackageProduct p) => p.sku),
        <String>['A', 'B'],
      );
    });

    test('重复键区分大小写', () {
      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[
          _row(1, sku: 'abc', name: '小写'),
          _row(2, sku: 'ABC', name: '大写'),
        ],
      );
      expect(preview.newCount, 2);
      expect(preview.duplicateCount, 0);
    });

    test('重复键 trim 后比较', () {
      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[
          _row(1, sku: 'A-1', name: '可乐'),
          _row(2, sku: ' A-1 ', name: '可乐空格'),
        ],
      );
      expect(preview.newCount, 1);
      expect(preview.duplicateCount, 1);
    });
  });

  group('与现有商品重复（BR-015、EX-008~EX-010）', () {
    test('默认「已存在，跳过」计入重复跳过', () {
      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[_row(1, sku: 'A', name: '可乐')],
        existingProducts: const <ProductPackageExistingProduct>[
          ProductPackageExistingProduct(sku: 'A'),
        ],
      );
      expect(preview.newCount, 0);
      expect(preview.existingCount, 1);
      expect(preview.duplicateSkipCount, 1);
      expect(preview.updateCount, 0);
      expect(preview.productsToUpdate, isEmpty);
      expect(preview.rows.single.reason, '已存在，跳过');
    });

    test('切换「更新已有资料」只重算计数，更新行不含价格', () {
      final ProductPackagePreview skipPreview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[_row(1, sku: 'A', name: '可乐')],
        existingProducts: const <ProductPackageExistingProduct>[
          ProductPackageExistingProduct(sku: 'A'),
        ],
      );
      final ProductPackagePreview updatePreview = skipPreview
          .withExistingAction(ProductPackageExistingAction.update);

      expect(updatePreview.existingCount, 1);
      expect(updatePreview.updateCount, 1);
      expect(updatePreview.duplicateSkipCount, 0);
      expect(
        updatePreview.productsToUpdate.map((ProductPackageProduct p) => p.sku),
        <String>['A'],
      );
      expect(updatePreview.rows.single.reason, '已存在，将更新已有资料');
      // 内容哈希与批次 ID 在切换处理方式时保持不变。
      expect(updatePreview.contentHash, skipPreview.contentHash);
      expect(updatePreview.batchId, skipPreview.batchId);
    });

    test('同名不同 SKU 不判重', () {
      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[
          _row(1, sku: 'A', name: '可乐'),
          _row(2, sku: 'B', name: '可乐'),
        ],
      );
      expect(preview.newCount, 2);
      expect(preview.duplicateCount, 0);
    });
  });

  group('content_hash 批次去重（BR-017、AC-008、EX-017）', () {
    test('同一文件内容重复导入：新增 0、全重复', () {
      final List<ProductPackageRow> rows = <ProductPackageRow>[
        _row(1, sku: 'A', name: '可乐'),
        _row(2, sku: 'B', name: '雪碧'),
      ];
      final ProductPackagePreview first = ProductPackagePreview.build(
        rows: rows,
      );
      expect(first.newCount, 2);
      expect(first.batchAlreadyImported, isFalse);

      final ProductPackagePreview again = ProductPackagePreview.build(
        rows: rows,
        importedBatchHashes: <String>[first.contentHash],
      );
      expect(again.newCount, 0);
      expect(again.duplicateCount, 2);
      expect(again.batchAlreadyImported, isTrue);
      expect(again.productsToCreate, isEmpty);
      expect(
        again.rows.every((ProductPackagePreviewRow row) => row.isDuplicate),
        isTrue,
      );
    });

    test('batch_id = product-import-<sha256 前16位>', () {
      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[_row(1, sku: 'A', name: '可乐')],
      );
      expect(preview.contentHash, startsWith(productPackageContentHashPrefix));
      expect(preview.batchId, productPackageBatchId(preview.contentHash));
      expect(preview.batchId, startsWith(productPackageBatchIdPrefix));
    });
  });

  group('新增行初始售价必填（BR-007）', () {
    test('新增行缺初始售价判错误，已存在行不受影响', () {
      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[
          _row(1, sku: 'NEW', name: '新商品', initialPrice: ''),
          _row(2, sku: 'OLD', name: '已有商品', initialPrice: ''),
        ],
        existingProducts: const <ProductPackageExistingProduct>[
          ProductPackageExistingProduct(sku: 'OLD'),
        ],
      );
      expect(preview.errorCount, 1);
      expect(preview.rows[0].isError, isTrue);
      expect(preview.rows[0].reason, '初始售价 必填（新增行）');
      expect(preview.rows[1].isExisting, isTrue);
      expect(preview.existingCount, 1);
    });
  });

  group('纯内存预检不写库（BR-010、EX-027）', () {
    test('build 与 withExistingAction 均只读输入，不产生副作用', () {
      final List<ProductPackageRow> rows = <ProductPackageRow>[
        _row(1, sku: 'A', name: '可乐'),
      ];
      final List<ProductPackageExistingProduct> existing =
          <ProductPackageExistingProduct>[
            const ProductPackageExistingProduct(sku: 'B'),
          ];

      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: rows,
        existingProducts: existing,
      );
      final ProductPackagePreview updated = preview.withExistingAction(
        ProductPackageExistingAction.update,
      );

      // 输入集合与行对象未被修改。
      expect(rows.length, 1);
      expect(existing.length, 1);
      expect(preview.newCount, 1);
      expect(updated.existingCount, 0);
      // 行原始值仍可读，证明预检未消费/改写解析结果。
      expect(preview.rows.single.row.values['sku'], 'A');
    });
  });

  group('错误明细 CSV（TS-015、BR-013、AC-015）', () {
    test('列「行号」「原因」与预检逐行错误原因一致', () {
      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[
          _row(1, sku: 'A', name: '可乐'),
          _row(2, sku: '', name: '缺 SKU'),
          _row(3, sku: 'B', name: ''),
          _row(4, sku: 'C', name: '雪碧', initialPrice: '-1'),
        ],
      );

      final String csv = preview.buildErrorDetailCsv();
      expect(csv.startsWith('﻿'), isTrue);
      final List<List<String>> records = ProductPackageCsvCodec.decode(
        csv.substring(1),
      );
      expect(records.first, <String>['行号', '原因']);
      expect(records.length, 1 + preview.errorCount);

      final List<ProductPackagePreviewRow> errorRows = preview.rows
          .where((ProductPackagePreviewRow row) => row.isError)
          .toList(growable: false);
      for (int i = 0; i < errorRows.length; i++) {
        expect(records[i + 1], <String>[
          errorRows[i].row.lineNumber.toString(),
          errorRows[i].reason,
        ]);
      }
      expect(records[1], <String>['2', 'SKU/条码 必填']);
      expect(records[2], <String>['3', '商品名称 必填']);
    });

    test('无错误行时只有表头', () {
      final ProductPackagePreview preview = ProductPackagePreview.build(
        rows: <ProductPackageRow>[_row(1, sku: 'A', name: '可乐')],
      );
      final List<List<String>> records = ProductPackageCsvCodec.decode(
        preview.buildErrorDetailCsv().substring(1),
      );
      expect(records, <List<String>>[
        <String>['行号', '原因'],
      ]);
    });
  });
}
