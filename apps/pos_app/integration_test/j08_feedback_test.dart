// J8 反馈页 → 反馈历史。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 反馈提交依赖系统分享（share_plus）或在线中继；模拟器上既无网络也不应弹出
// 系统分享面板，因此本旅程覆盖离线可验证的反馈编写链路与历史空状态：
// 编号生成、类型选择、描述与联系方式、完整反馈包预览、诊断信息开关、
// 「我的反馈」入口与空状态。真实发送/导出与在线提交按 docs/e2e.md
// 「未验证清单」标注，不在此假装覆盖。

import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _description = 'E2E 反馈：结账后小票上的时间显示为 UTC。';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J8 反馈页 → 反馈历史', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j08');

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('设置页进入意见反馈', () async {
      await tapByKey(tester, 'nav-settings');
      await tapByKey(tester, 'settings-feedback');
      await pumpUntilVisible(tester, find.text('意见反馈'));
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('feedback-id')),
      );
    });

    await driver.step('反馈编号与类型选择', () async {
      final SelectableText id = tester.widget<SelectableText>(
        find.byKey(const ValueKey<String>('feedback-id')),
      );
      expect(id.data, startsWith('WPT-FB-'));
      expect(find.text('本次反馈编号'), findsOneWidget);
      await tapByKey(tester, 'feedback-kind-suggestion');
      final ChoiceChip chip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey<String>('feedback-kind-suggestion')),
      );
      expect(chip.selected, isTrue);
    });

    await driver.step('填写描述与联系方式', () async {
      await enterTextByKey(tester, 'feedback-description', _description);
      await enterTextByKey(tester, 'feedback-contact', 'e2e@example.com');
      expect(find.text(_description), findsOneWidget);
    });

    await driver.step('完整反馈包预览包含反馈内容', () async {
      await tapByKey(tester, 'feedback-package-preview');
      await revealByKey(tester, 'feedback-package-preview-text');
      final SelectableText preview = tester.widget<SelectableText>(
        find.byKey(const ValueKey<String>('feedback-package-preview-text')),
      );
      expect(preview.data, contains('反馈内容'));
      expect(preview.data, contains(_description));
      expect(preview.data, contains('suggestion'));
      expect(preview.data, contains('e2e@example.com'));
    });

    await driver.step('诊断信息预览已采集', () async {
      await revealByKey(tester, 'feedback-diagnostics-preview');
      expect(find.text('诊断信息预览'), findsOneWidget);
    });

    await driver.step('关闭诊断信息需二次确认', () async {
      await tapByKey(tester, 'feedback-diagnostics-toggle');
      await pumpUntilVisible(tester, find.text('关闭诊断信息'));
      await tapByText(tester, '仍要关闭');
      await pumpUntilGone(
        tester,
        find.byKey(const ValueKey<String>('feedback-diagnostics-preview')),
      );
    });

    await driver.step('导出反馈包入口随平台能力显示', () async {
      final bool desktop =
          Platform.isWindows || Platform.isMacOS || Platform.isLinux;
      if (desktop) {
        await revealByKey(tester, 'feedback-save');
        expect(
          find.byKey(const ValueKey<String>('feedback-save')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('feedback-save-unavailable')),
          findsNothing,
        );
      } else {
        await revealByKey(tester, 'feedback-save-unavailable');
        expect(find.textContaining('导出反馈包仅桌面端支持'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('feedback-save')),
          findsNothing,
        );
      }
      // 未配置在线中继时不展示「在线提交」。
      expect(
        find.byKey(const ValueKey<String>('feedback-submit-online')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('feedback-share')),
        findsOneWidget,
      );
    });

    await driver.step('进入我的反馈，初始为空', () async {
      await tapByKey(tester, 'feedback-history-open');
      await pumpUntilVisible(tester, find.text('我的反馈'));
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('feedback-history-empty')),
      );
      expect(find.text('暂无反馈记录'), findsOneWidget);
      expect(find.textContaining('在「意见反馈」页发送或导出反馈后'), findsOneWidget);
    });
  });
}
