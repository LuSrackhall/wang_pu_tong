// J2 商品建档（手输条码、分类、包装形态、初始价）→ 改价 → 停用。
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

    await driver.step('新建商品（手输条码、名称、分类、包装形态、初始价）', () async {
      await createProductViaUi(
        tester,
        sku: _sku,
        name: _productName,
        category: '乳制品',
        unit: '盒',
        price: '5.50',
      );
      expect(find.text(_productName), findsOneWidget);
      expect(find.text('1 盒 · 乳制品'), findsOneWidget);
      expect(find.text('¥5.50'), findsOneWidget);
      expect(find.text('在售'), findsOneWidget);
    });

    await driver.step('打开商品详情', () async {
      await tapByText(tester, _productName);
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-change-price')),
      );
      expect(find.text('SKU'), findsWidgets);
      expect(find.text(_sku), findsOneWidget);
      expect(find.text('乳制品'), findsOneWidget);
      expect(find.text('盒 · ¥5.50'), findsOneWidget);
      expect(find.textContaining('条码：$_sku'), findsOneWidget);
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
      final Finder changed = find.text('¥5.50 → ¥6.00（盒）');
      await revealFinder(tester, changed);
      expect(changed, findsOneWidget);
      expect(find.text('盒 · ¥6.00'), findsOneWidget);
    });

    await driver.step('停用商品', () async {
      await tapByKey(tester, 'product-toggle-active');
      await pumpUntilVisible(tester, find.text('停用商品'));
      await tapByKey(tester, 'product-toggle-confirm');
      await revealFinder(tester, find.text('已停用'));
      expect(find.text('已停用'), findsOneWidget);
      await revealFinder(tester, find.text('启用商品'));
      expect(find.text('启用商品'), findsOneWidget);
    });

    await driver.step('返回商品列表确认停用状态', () async {
      await tester.pageBack();
      await tester.pumpAndSettle();
      await pumpUntilVisible(tester, find.text(_productName));
      expect(find.text('已停用'), findsOneWidget);
      expect(find.text('¥6.00'), findsOneWidget);
    });
  });
}
