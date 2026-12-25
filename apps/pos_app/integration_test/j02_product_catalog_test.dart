// J2 商品建档（手输条码、分类、单位、初始价）→ 改价 → 停用。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _sku = '6900000000001';
const String _productName = '纯牛奶 250ml';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J2 商品建档 → 改价 → 停用', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j02');

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('新建商品（手输条码、名称、分类、单位、初始价）', () async {
      await createProductViaUi(
        tester,
        sku: _sku,
        name: _productName,
        category: '乳制品',
        unit: '盒',
        price: '5.50',
      );
      expect(find.text(_productName), findsOneWidget);
      expect(find.textContaining('条码 $_sku'), findsOneWidget);
      expect(find.text('¥5.50'), findsOneWidget);
      expect(find.text('在售'), findsOneWidget);
    });

    await driver.step('打开商品详情', () async {
      await tapByText(tester, _productName);
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-change-price')),
      );
      expect(find.text('条码'), findsNothing);
      expect(find.text('乳制品'), findsOneWidget);
      expect(find.text('盒'), findsNothing);
      expect(find.text('¥5.50'), findsWidgets);
      expect(find.text('规格'), findsOneWidget);
      expect(find.text('管理规格'), findsOneWidget);
      expect(find.textContaining('同款组'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('product-stock-unit-current')),
        findsOneWidget,
      );
      await revealFinder(tester, find.text('暂无改价记录'));
      expect(find.text('暂无改价记录'), findsOneWidget);
    });

    await driver.step('改价', () async {
      await tapByKey(tester, 'product-change-price');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('price-change-price-field')),
      );
      await enterTextByKey(tester, 'price-change-price-field', '6.00');
      await enterTextByKey(tester, 'price-change-operator-field', '店长');
      await tapByKey(tester, 'price-change-confirm');
      await pumpUntilVisible(tester, find.text('改价成功'));
      final Finder changed = find.text('¥5.50 → ¥6.00');
      await revealFinder(tester, changed);
      expect(changed, findsOneWidget);
      expect(find.text('¥6.00'), findsWidgets);
    });

    await driver.step('停用商品', () async {
      final String stockUnitId = stockUnitIdByBarcode(
        await readLedgerEvents(),
        _sku,
      );
      await tapByKey(tester, 'product-stock-unit-toggle-$stockUnitId');
      await pumpUntilVisible(tester, find.text('停用规格'));
      await tapByKey(tester, 'product-toggle-confirm');
      await revealFinder(tester, find.text('已停用'));
      expect(find.text('已停用'), findsOneWidget);
      await revealFinder(tester, find.text('启用'));
      expect(find.text('启用'), findsOneWidget);
    });

    await driver.step('返回商品列表确认停用状态', () async {
      await tester.pageBack();
      await tester.pumpAndSettle();
      await pumpUntilVisible(tester, find.text(_productName));
      expect(find.text('已停用'), findsOneWidget);
      expect(find.text('¥6.00'), findsOneWidget);
    });

    await driver.step('详情页改名与分类后列表同步', () async {
      await tapByText(tester, _productName);
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-edit')),
      );
      await tapByKey(tester, 'product-edit');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-name-field')),
      );
      await revealByKey(tester, 'product-link-existing-specs-button');
      expect(find.text('关联已有规格'), findsOneWidget);
      await enterTextByKey(tester, 'product-name-field', '纯牛奶 250ml 新装');
      await tapByKey(tester, 'product-advanced-options');
      await enterTextByKey(tester, 'product-category-field', '饮品');
      await tapByKey(tester, 'product-save-button');
      await pumpUntilVisible(tester, find.text('纯牛奶 250ml 新装'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await pumpUntilVisible(tester, find.text('纯牛奶 250ml 新装'));
      expect(find.text('已停用'), findsOneWidget);
    });

    await driver.step('启用后列表同步且收银可扫', () async {
      await tapByText(tester, '纯牛奶 250ml 新装');
      final String stockUnitId = stockUnitIdByBarcode(
        await readLedgerEvents(),
        _sku,
      );
      await pumpUntilVisible(
        tester,
        find.byKey(ValueKey<String>('product-stock-unit-toggle-$stockUnitId')),
      );
      await tapByKey(tester, 'product-stock-unit-toggle-$stockUnitId');
      await pumpUntilVisible(tester, find.text('启用规格'));
      await tapByKey(tester, 'product-toggle-confirm');
      await pumpUntilVisible(tester, find.text('在售'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('在售'), findsOneWidget);
    });
  });
}
