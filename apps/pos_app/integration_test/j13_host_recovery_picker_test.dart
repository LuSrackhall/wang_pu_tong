// J13 设置 → 备份与恢复 → 换机到新设备 → 选择备份文件并恢复 → 系统文件选择器。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// Android 系统文件选择器是系统 UI，固定 E2E 在 FileSelectorPlatform 边界装记录型
// 替身：断言点击「选择备份文件并恢复」后调用 file_selector 的 openFile
// （file_selector_android 的 FileSelectorApiImpl.openFile 用
// Intent.ACTION_OPEN_DOCUMENT + CATEGORY_OPENABLE 拉起系统文件选择器）。

import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:file_selector_android/file_selector_android.dart';
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

class _RecordingFileSelectorPlatform extends FileSelectorPlatform {
  int openFileCalls = 0;
  List<XTypeGroup>? acceptedTypeGroups;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    openFileCalls += 1;
    this.acceptedTypeGroups = acceptedTypeGroups;
    return null;
  }
}

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J13 设置 → 备份与恢复 → 换机到新设备 → 系统文件选择器', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j13');

    await driver.step('设置 → 备份与恢复 → 换机到新设备入口', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await tapByKey(tester, 'nav-settings');
      await revealByKey(tester, 'settings-backup');
      await tapByKey(tester, 'settings-backup');
      await revealByKey(tester, 'backup-host-recovery-entry');
      expect(find.text('换机到新设备'), findsOneWidget);
      await tapByKey(tester, 'backup-host-recovery-entry');
      await revealByKey(tester, 'host-recovery-restore');
    });

    await driver.step('host-recovery-restore 按钮存在可点', () async {
      expect(find.text('选择备份文件并恢复'), findsOneWidget);
      final Text ledgerState = tester.widget<Text>(
        find.byKey(const ValueKey<String>('host-recovery-ledger-state')),
      );
      expect(ledgerState.data, '当前店铺数据为空，符合换机恢复条件。');
      final FilledButton restoreButton = tester.widget<FilledButton>(
        find.byKey(const ValueKey<String>('host-recovery-restore')),
      );
      expect(restoreButton.onPressed, isNotNull);
    });

    await driver.step(
      '点击后进入 file_selector openFile（Android 系统文件选择器入口）',
      () async {
        if (Platform.isAndroid) {
          expect(FileSelectorPlatform.instance, isA<FileSelectorAndroid>());
        }
        final FileSelectorPlatform original = FileSelectorPlatform.instance;
        final _RecordingFileSelectorPlatform recording =
            _RecordingFileSelectorPlatform();
        FileSelectorPlatform.instance = recording;
        addTearDown(() => FileSelectorPlatform.instance = original);

        await tapByKey(tester, 'host-recovery-restore');

        expect(recording.openFileCalls, 1);
        final List<XTypeGroup>? groups = recording.acceptedTypeGroups;
        expect(groups, isNotNull);
        expect(groups, hasLength(1));
        expect(groups!.single.label, '店铺数据备份 / 商品档案包');
        expect(
          groups.single.extensions,
          containsAll(<String>['json', 'csv', 'wptbak']),
        );
      },
    );

    await driver.step('取消选择后停留本页、显示可恢复提示与恢复按钮复位', () async {
      expect(find.text('换机到新设备'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('host-recovery-picker-recover')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('host-recovery-error')),
        findsNothing,
      );
      expect(find.text('已取消选择文件'), findsOneWidget);
      expect(find.text('未选择备份文件'), findsNothing);
      final Text ledgerState = tester.widget<Text>(
        find.byKey(const ValueKey<String>('host-recovery-ledger-state')),
      );
      expect(ledgerState.data, '当前店铺数据为空，符合换机恢复条件。');
      final FilledButton restoreButton = tester.widget<FilledButton>(
        find.byKey(const ValueKey<String>('host-recovery-restore')),
      );
      expect(restoreButton.onPressed, isNotNull);
    });

    await driver.step('再次点击恢复才重新打开系统文件选择器', () async {
      final FileSelectorPlatform recording = FileSelectorPlatform.instance;
      expect(recording, isA<_RecordingFileSelectorPlatform>());
      expect((recording as _RecordingFileSelectorPlatform).openFileCalls, 1);

      await tapByKey(tester, 'host-recovery-restore');

      expect(recording.openFileCalls, 2);
      expect(find.text('换机到新设备'), findsOneWidget);
      expect(find.text('已取消选择文件'), findsOneWidget);
    });
  });
}
