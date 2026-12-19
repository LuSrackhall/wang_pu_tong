// J11 设置 → 班次管理：当前班次卡片与历史班次列表。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J11 设置 → 班次管理：当前班次卡片与历史班次列表', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j11');

    await driver.step('设置 Tab 的班次管理入口可见并可进入', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await tapByKey(tester, 'nav-settings');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('settings-shifts')),
      );
      expect(find.text('班次管理'), findsOneWidget);
      expect(find.text('开班、关班与历史班次'), findsOneWidget);
      await tapByKey(tester, 'settings-shifts');
      await pumpUntilVisible(tester, find.text('当前没有打开的班次'));
    });

    await driver.step('当前班次卡片：操作员、开班现金与关班按钮', () async {
      await tapByKey(tester, 'shift-page-open');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('shift-open-operator')),
      );
      final TextField operatorField = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('shift-open-operator')),
      );
      expect(operatorField.controller!.text, '店员');
      await enterTextByKey(tester, 'shift-open-cash', '200');
      await tapByKey(tester, 'shift-open-submit');
      await pumpUntilVisible(tester, find.text('当前班次'));
      expect(find.textContaining('操作员 店员 · 开班现金 200.00'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('shift-page-close')),
        findsOneWidget,
      );
      expect(find.text('关班'), findsWidgets);
    });

    await driver.step('进行中的当前班次不混入历史班次列表', () async {
      expect(find.text('历史班次'), findsOneWidget);
      expect(findKeyStartingWith('shift-history-'), findsNothing);
      expect(find.text('暂无班次记录'), findsOneWidget);
    });

    await driver.step('关班后历史班次列表显示已关班条目', () async {
      await tapByKey(tester, 'shift-page-close');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('shift-close-expected')),
      );
      await enterTextByKey(tester, 'shift-close-cash', '200');
      await tapByKey(tester, 'shift-close-submit');
      await pumpUntilVisible(tester, find.textContaining('已关班'));
      final Finder history = findKeyStartingWith('shift-history-');
      await revealFinder(tester, history);
      expect(history, findsOneWidget);
      expect(find.textContaining('已关班'), findsWidgets);
    });

    await driver.step('再开班后历史班次只保留已关班记录', () async {
      await tapByKey(tester, 'shift-page-open');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('shift-open-operator')),
      );
      await enterTextByKey(tester, 'shift-open-cash', '200');
      await tapByKey(tester, 'shift-open-submit');
      await pumpUntilVisible(tester, find.text('当前班次'));
      expect(findKeyStartingWith('shift-history-'), findsOneWidget);
      expect(find.textContaining('进行中'), findsNothing);
    });
  });
}
