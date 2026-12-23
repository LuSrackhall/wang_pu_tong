// J25 设置 → 备份与恢复 → 首次进入空态入口巡检。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 覆盖 LLM 用户视角 E2E #176 的「建议固化的路径」：全新空账本启动 → 设置 →
// 备份与恢复 → 不点任何操作，逐项断言四个区域的首次进入空态：
// 备份本机数据（标题 + 说明 + backup-export-all/backup-export-range 可点）、
// 从备份恢复（标题 + 说明 + backup-import 可点）、
// backup-host-recovery-entry「换机到新设备」可点、
// 「最近导入批次」下显示「还没有导入过备份」与下一步提示。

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

  testWidgets('J25 设置 → 备份与恢复 → 首次进入空态入口巡检', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j25');

    await driver.step('全新空账本启动 → 设置 → 备份与恢复', () async {
      expect(await readLedgerEvents(), isEmpty);
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await tapByKey(tester, 'nav-settings');
      await revealByKey(tester, 'settings-backup');
      await tapByKey(tester, 'settings-backup');
      await pumpUntilVisible(tester, find.text('备份与恢复'));
    });

    await driver.step('首次进入空态：未点任何操作，无导出结果与导入报告', () async {
      expect(
        find.byKey(const ValueKey<String>('backup-export-result')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('backup-import-report')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey<String>('backup-share')), findsNothing);
    });

    await driver.step('备份本机数据区域：标题 + 说明 + 两个导出按钮可点', () async {
      await revealByKey(tester, 'backup-scenario-guide');
      expect(
        find.byKey(const ValueKey<String>('backup-scenario-guide')),
        findsOneWidget,
      );
      expect(find.text('同一台设备：备份本机数据 / 从备份恢复。换到新设备：换机到新设备。'), findsOneWidget);

      await revealFinder(tester, find.text('备份本机数据'));
      expect(find.text('备份本机数据'), findsNWidgets(2));
      expect(find.text('审计导出（不可恢复）仅用于审计与人工核对，不得作为恢复包导入。'), findsOneWidget);
      expect(find.text('审计导出（不可恢复）'), findsOneWidget);

      await revealByKey(tester, 'backup-export-all');
      final FilledButton exportAll = tester.widget<FilledButton>(
        find.byKey(const ValueKey<String>('backup-export-all')),
      );
      expect(exportAll.onPressed, isNotNull);

      await revealByKey(tester, 'backup-export-range');
      final TextButton exportRange = tester.widget<TextButton>(
        find.byKey(const ValueKey<String>('backup-export-range')),
      );
      expect(exportRange.onPressed, isNotNull);
    });

    await driver.step('从备份恢复区域：标题 + 说明 + 从备份恢复可点', () async {
      await revealByKey(tester, 'backup-import');
      expect(find.text('从备份恢复'), findsNWidgets(2));
      expect(
        find.text('审计导出（不可恢复）的文件仅用于审计与人工核对，导入端会直接拒绝，不能作为恢复包导入。'),
        findsOneWidget,
      );
      final FilledButton importButton = tester.widget<FilledButton>(
        find.byKey(const ValueKey<String>('backup-import')),
      );
      expect(importButton.onPressed, isNotNull);
    });

    await driver.step('换机到新设备入口可点', () async {
      await revealByKey(tester, 'backup-host-recovery-entry');
      expect(find.text('换机到新设备'), findsOneWidget);
      expect(find.text('换一台新设备时，把原主收银机的数据迁到新设备'), findsOneWidget);
      final ListTile entry = tester.widget<ListTile>(
        find.byKey(const ValueKey<String>('backup-host-recovery-entry')),
      );
      expect(entry.onTap, isNotNull);
    });

    await driver.step('最近导入批次空态：显示「还没有导入过备份」与下一步提示', () async {
      await revealFinder(tester, find.text('最近导入批次'));
      expect(find.text('最近导入批次'), findsOneWidget);
      await revealFinder(tester, find.text('还没有导入过备份'));
      expect(find.text('还没有导入过备份'), findsOneWidget);
      expect(find.text('下一步：先点上方「备份本机数据」做第一次备份。'), findsOneWidget);
      expect(find.text('暂无导入批次'), findsNothing);
      expect(find.textContaining('事件'), findsNothing);
    });
  });
}
