import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/product_package/domain/industry_template_packs.dart';
import 'package:pos_app/features/product_package/domain/product_package_models.dart';
import 'package:pos_app/features/product_package/domain/product_package_spec.dart';
import 'package:pos_app/features/product_package/domain/product_package_template.dart';

class _FakeBackupFileService implements BackupFileService {
  String? savedName;
  String? savedContent;

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    savedName = suggestedName;
    savedContent = content;
    return '/fake/$suggestedName';
  }

  @override
  Future<String> saveExportToPath(String path, String content) async {
    savedName = path;
    savedContent = content;
    return path;
  }

  @override
  Future<String?> pickImportFile() async => null;

  @override
  Future<String> readFile(String path) async => savedContent ?? '';

  @override
  Future<List<RecentBackupFile>> listRecentBackups() async =>
      const <RecentBackupFile>[];

  @override
  Future<void> shareFile(String path) async {}
}

void main() {
  group('buildProductPackageTemplate', () {
    test('UTF-8 带 BOM，第一行为固定表头（中文列名 + 英文 key 并列）', () {
      final String template = buildProductPackageTemplate();
      expect(template.startsWith('\uFEFF'), isTrue);

      final List<String> lines = template.substring(1).split('\n');
      expect(lines.first, productPackageCsvHeader);
      expect(
        lines.first,
        '条码(sku),商品名称(name),分类(category),单位(unit),初始售价(initial_price),状态(active),同款组(group_key),拆箱搭配(pair_targets)',
      );
      for (final ProductPackageColumn column in ProductPackageColumn.values) {
        expect(lines.first, contains(column.header));
      }
    });

    test('随后 2–3 行示例，示例列数与表头一致且含两位小数售价', () {
      expect(productPackageTemplateExampleRows.length, inInclusiveRange(2, 3));

      final List<String> lines = buildProductPackageTemplate()
          .substring(1)
          .split('\n');
      for (int i = 0; i < productPackageTemplateExampleRows.length; i++) {
        final List<String> expected = productPackageTemplateExampleRows[i];
        expect(expected.length, 8);
        expect(expected.length, ProductPackageColumn.values.length);
        expect(expected[6], '');
        expect(expected[7], '');
        expect(lines[1 + i], expected.join(','));
        expect(RegExp(r'^\d+\.\d{2}$').hasMatch(expected[4]), isTrue);
      }
      expect(lines[1 + productPackageTemplateExampleRows.length], '');
    });

    test('附「填写说明」：每列含义、必填、长度/格式与示例', () {
      final String template = buildProductPackageTemplate();
      expect(template, contains('【填写说明】'));
      expect(template, contains('是否必填'));
      expect(template, contains('长度/格式'));
      expect(template, contains('示例'));
      expect(
        productPackageTemplateColumnGuides.length,
        ProductPackageColumn.values.length,
      );

      for (final ProductPackageTemplateColumnGuide guide
          in productPackageTemplateColumnGuides) {
        expect(template, contains(guide.column.header));
        expect(template, contains(guide.meaning));
        expect(template, contains(guide.requiredRule));
        expect(template, contains(guide.formatRule));
      }
      final ProductPackageTemplateColumnGuide priceGuide =
          productPackageTemplateColumnGuides.firstWhere(
            (ProductPackageTemplateColumnGuide guide) =>
                guide.column == ProductPackageColumn.initialPrice,
          );
      expect(priceGuide.formatRule, contains('两位小数'));
      expect(priceGuide.example, '3.50');

      expect(
        productPackageTemplateColumnGuides.map((g) => g.column).toList(),
        ProductPackageColumn.values,
      );
      final ProductPackageTemplateColumnGuide groupGuide =
          productPackageTemplateColumnGuides.firstWhere(
            (ProductPackageTemplateColumnGuide guide) =>
                guide.column == ProductPackageColumn.groupKey,
          );
      expect(groupGuide.formatRule, contains('g:<16 位 hex>'));
      expect(groupGuide.requiredRule, '选填');
      final ProductPackageTemplateColumnGuide pairGuide =
          productPackageTemplateColumnGuides.firstWhere(
            (ProductPackageTemplateColumnGuide guide) =>
                guide.column == ProductPackageColumn.pairTargets,
          );
      expect(pairGuide.formatRule, contains('|'));
      expect(pairGuide.requiredRule, '选填');
      expect(template, contains('4. 同款组(group_key) 与 拆箱搭配(pair_targets) 为选填'));
    });

    test(
      'saveProductPackageTemplate 用 BackupFileService.saveExport 保存',
      () async {
        final _FakeBackupFileService fileService = _FakeBackupFileService();
        final String path = await saveProductPackageTemplate(fileService);
        expect(fileService.savedName, '商品档案包模板.csv');
        expect(fileService.savedContent, buildProductPackageTemplate());
        expect(path, '/fake/商品档案包模板.csv');
      },
    );
  });

  group('industryTemplatePacks 行业模板包样例', () {
    test('3 个内置样例：便利店、母婴店、烟酒店/超市', () {
      expect(industryTemplatePacks.length, 3);
      expect(
        industryTemplatePacks
            .map((IndustryTemplatePack pack) => pack.manifest.industry)
            .toSet(),
        <String>{'便利店', '母婴店', '烟酒店/超市'},
      );
      expect(industryTemplatePackByIndustry('便利店'), isNotNull);
      expect(industryTemplatePackByIndustry('不存在'), isNull);
    });

    test('每包 20–100 条，manifest.type=template，只给品名/分类/单位建议且 sku 留空', () {
      for (final IndustryTemplatePack pack in industryTemplatePacks) {
        expect(pack.products.length, inInclusiveRange(20, 100));
        expect(pack.manifest.count, pack.products.length);
        expect(pack.manifest.type, 'template');
        expect(pack.manifest.industry, isNotEmpty);
        expect(pack.manifest.version, isNotEmpty);
        expect(pack.manifest.source, isNotEmpty);
        for (final ProductPackageProduct product in pack.products) {
          expect(product.sku, '');
          expect(product.name.trim(), isNotEmpty);
          expect(product.category.trim(), isNotEmpty);
          expect(product.unit.trim(), isNotEmpty);
        }
      }
      expect(industryTemplatePackDisclaimer, contains('不承诺条码'));
    });
  });

  group('TPL-<行业>-<序号> 内部码', () {
    test('无 SKU 行按行业与序号生成，如 TPL-便利店-001', () {
      expect(industryTemplatePackInternalSku('便利店', 1), 'TPL-便利店-001');

      final IndustryTemplatePack pack = industryTemplatePacks.first;
      final List<ProductPackageProduct> assigned =
          assignIndustryTemplatePackInternalSkus(pack);
      expect(assigned.length, pack.products.length);
      expect(assigned.first.sku, 'TPL-便利店-001');
      expect(
        assigned.last.sku,
        'TPL-便利店-${pack.products.length.toString().padLeft(3, '0')}',
      );
      expect(
        assigned.map((ProductPackageProduct p) => p.sku).toSet().length,
        pack.products.length,
      );
      expect(
        assigned.map((ProductPackageProduct p) => p.name).toList(),
        pack.products.map((ProductPackageProduct p) => p.name).toList(),
      );
    });

    test('生成前查重，冲突顺延', () {
      final IndustryTemplatePack pack = industryTemplatePackByIndustry('便利店')!;
      final List<ProductPackageProduct> assigned =
          assignIndustryTemplatePackInternalSkus(
            pack,
            existingSkus: <String>{'TPL-便利店-001', 'TPL-便利店-002'},
          );
      expect(assigned.first.sku, 'TPL-便利店-003');
      expect(assigned[1].sku, 'TPL-便利店-004');
      expect(
        assigned.map((ProductPackageProduct p) => p.sku).toSet().length,
        pack.products.length,
      );
    });
  });

  group('IndustryTemplatePackPreview', () {
    test('预览清单可逐项删行、改 name/category/unit', () {
      final IndustryTemplatePack pack = industryTemplatePacks.first;
      final IndustryTemplatePackPreview preview = IndustryTemplatePackPreview(
        pack,
      );
      expect(preview.length, pack.products.length);

      preview.editAt(0, name: '冰可乐', category: '冷饮', unit: '罐');
      expect(preview.products[0].name, '冰可乐');
      expect(preview.products[0].category, '冷饮');
      expect(preview.products[0].unit, '罐');

      preview.removeAt(1);
      expect(preview.length, pack.products.length - 1);
    });
  });
}
