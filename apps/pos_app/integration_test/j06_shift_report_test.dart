// J6 班次开班 → 收银 → 关班 → 报表。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 说明：当前版本没有独立的「交接班」界面，班次旅程按「开班 → 收银 → 关班 →
// 报表（日结/班结）」覆盖；交接语义由关班时的实收现金与差异审计承担。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _barcode = '6900000000004';
const String _productName = '手冲咖啡';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J6 班次开班 → 收银 → 关班 → 报表', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j06');

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('在收银页开班（开班现金 100）', () async {
      await openShiftFromCheckout(tester, openingCash: '100');
      expect(
        find.byKey(const ValueKey<String>('shift-current-label')),
        findsOneWidget,
      );
    });

    await driver.step('建品', () async {
      await createProductViaUi(
        tester,
        sku: _barcode,
        name: _productName,
        category: '饮品',
        unit: '杯',
        price: '12.00',
        initialStock: '10',
      );
    });

    await driver.step('收银结账（现金 12）', () async {
      await tapByKey(tester, 'nav-checkout');
      await addProductToCartByBarcode(tester, _barcode);
      await tapByKey(tester, 'checkout-pay');
      await pumpUntilVisible(tester, find.text('结账收款'));
      await tapByKey(tester, 'checkout-payment-confirm');
      await pumpUntilVisible(tester, find.text('结账成功：¥12.00'));
    });

    await driver.step('在设置页关班（应有现金 100 + 12 = 112）', () async {
      await tapByKey(tester, 'nav-settings');
      await tapByKey(tester, 'settings-shifts');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('shift-page-close')),
      );
      expect(find.textContaining('开班现金 100.00'), findsOneWidget);
      await tapByKey(tester, 'shift-page-close');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('shift-close-expected')),
      );
      expect(find.textContaining('应有现金 112.00'), findsOneWidget);
      await enterTextByKey(tester, 'shift-close-cash', '112');
      await tapByKey(tester, 'shift-close-submit');
      await pumpUntilGone(
        tester,
        find.byKey(const ValueKey<String>('shift-close-cash')),
      );
    });

    await driver.step('历史班次显示已关班且差异为 0', () async {
      // 等关班写回投影，历史条目从「进行中」变为「已关班」。
      await pumpUntilVisible(tester, find.textContaining('已关班'));
      final Finder history = findKeyStartingWith('shift-history-');
      await revealFinder(tester, history);
      expect(history, findsOneWidget);
      expect(find.textContaining('已关班'), findsWidgets);
      expect(find.textContaining('实收 112.00'), findsWidgets);
      expect(find.textContaining('差异 0.00'), findsWidgets);
    });

    await driver.step('报表日结展示当日销售', () async {
      await tapByKey(tester, 'nav-reports');
      await pumpUntilVisible(tester, find.text('日结'));
      // 日结页：销售额/净销售 12.00，笔数 1 收。
      expect(find.text('12.00'), findsWidgets);
      expect(find.textContaining('1 收'), findsWidgets);
    });

    await driver.step('报表班结展示关班现金', () async {
      await tapByText(tester, '班结');
      await pumpUntilVisible(tester, find.textContaining('已关班'));
      // 班结页：应有现金/实收现金 112.00，现金差异 0.00。
      expect(find.text('112.00'), findsWidgets);
      expect(find.text('0.00'), findsWidgets);
    });
  });
}
