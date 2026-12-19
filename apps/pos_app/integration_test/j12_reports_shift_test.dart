// J12 报表 → 班结：进行中当前班次卡片的完整字段断言。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J12 报表 → 班结：进行中当前班次卡片完整字段', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j12');
    String shiftShortId = '';

    await driver.step('收银页开班：开班现金 200', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await openShiftFromCheckout(tester, openingCash: '200');
      final Text current = tester.widget<Text>(
        find.byKey(const ValueKey<String>('shift-current-label')),
      );
      final RegExpMatch? match = RegExp(
        r'^班次 (\S+) · 操作员 店员 · 开班 \d{2}:\d{2}$',
      ).firstMatch(current.data ?? '');
      expect(match, isNotNull);
      shiftShortId = match!.group(1)!;
    });

    await driver.step('底部「报表」Tab → 「班结」子 Tab', () async {
      await tapByKey(tester, 'nav-reports');
      await pumpUntilVisible(tester, find.text('日结'));
      await tapByText(tester, '班结');
      await pumpUntilVisible(tester, find.textContaining(' · 进行中'));
    });

    await driver.step('当前班次卡片：班次 UUID、操作员、进行中', () async {
      final Finder titleFinder = find.byWidgetPredicate((Widget widget) {
        if (widget is! Text) {
          return false;
        }
        final String data = widget.data ?? '';
        return data.startsWith('班次 ') &&
            data.contains(' · 操作员 ') &&
            data.endsWith(' · 进行中');
      });
      expect(titleFinder, findsOneWidget);
      final String title = tester.widget<Text>(titleFinder).data!;
      final RegExpMatch? match = RegExp(
        r'^班次 ([0-9a-fA-F-]+) · 操作员 店员 · 进行中$',
      ).firstMatch(title);
      expect(match, isNotNull);
      final String shiftId = match!.group(1)!;
      expect(isValidEventId(shiftId), isTrue);
      expect(shiftId.startsWith(shiftShortId), isTrue);
    });

    await driver.step('当前班次卡片：金额、销售汇总与支付方式汇总', () async {
      _expectMetricValue(tester, '开班现金', '200.00');
      _expectMetricValue(tester, '应有现金', '200.00');
      _expectMetricValue(tester, '实收现金', '—');
      _expectMetricValue(tester, '现金差异', '—');
      _expectMetricValue(tester, '申报差异', '—');
      expect(
        find.text('销售：销售 0.00 / 退货 0.00 / 冲正 0.00 / 净销售 0.00'),
        findsOneWidget,
      );
      expect(find.text('支付方式：无'), findsOneWidget);
    });
  });
}

void _expectMetricValue(WidgetTester tester, String label, String value) {
  final Finder labelFinder = find.text(label);
  expect(labelFinder, findsOneWidget);
  final Finder column = find
      .ancestor(of: labelFinder, matching: find.byType(Column))
      .first;
  expect(
    find.descendant(of: column, matching: find.text(value)),
    findsOneWidget,
  );
}
