// J10 首次开班（收银页入口）：无班次提示 → 开班弹窗 → 当前班次信息与关班。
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

  testWidgets('J10 首次开班（收银页入口）→ 当前班次信息与关班', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j10');

    await driver.step('收银页显示无班次提示与开班按钮', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await pumpUntilVisible(tester, find.text('当前没有打开的班次，请先开班才能结账'));
      expect(
        find.byKey(const ValueKey<String>('shift-open-button')),
        findsOneWidget,
      );
    });

    await driver.step('点开班按钮，弹窗默认操作人为店员', () async {
      await tapByKey(tester, 'shift-open-button');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('shift-open-operator')),
      );
      final TextField operatorField = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('shift-open-operator')),
      );
      expect(operatorField.controller!.text, '店员');
    });

    await driver.step('填写开班现金 200 并提交', () async {
      await enterTextByKey(tester, 'shift-open-cash', '200');
      await tapByKey(tester, 'shift-open-submit');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('shift-current-label')),
      );
    });

    await driver.step('当前班次信息与关班按钮', () async {
      final Text label = tester.widget<Text>(
        find.byKey(const ValueKey<String>('shift-current-label')),
      );
      expect(
        label.data,
        matches(RegExp(r'^班次 \S+ · 操作员 店员 · 开班 \d{2}:\d{2}$')),
      );
      expect(
        find.byKey(const ValueKey<String>('shift-close-button')),
        findsOneWidget,
      );
      expect(find.text('关班'), findsWidgets);
    });

    await driver.step('点击收银页刷新后当前班次身份与开班时间保留', () async {
      final Finder labelFinder = find.byKey(
        const ValueKey<String>('shift-current-label'),
      );
      final String before = tester.widget<Text>(labelFinder).data!;
      expect(before, matches(RegExp(r'^班次 \S+ · 操作员 店员 · 开班 \d{2}:\d{2}$')));

      await tapByKey(tester, 'checkout-refresh');
      await pumpUntilVisible(tester, labelFinder);
      expect(labelFinder, findsOneWidget);
      expect(tester.widget<Text>(labelFinder).data, before);
    });
  });
}
