// J26 设置 → 备份与恢复 → 按时间范围导出（仅审计，不可导入恢复）。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 覆盖 LLM 用户视角 E2E #166 的「建议固化的路径」：设置 → 备份与恢复 →
// 点 backup-export-range → 日期范围选择器选区间 → 断言 backup-export-result
// 出现且导出卡片提示「按时间范围导出仅用于审计与人工核对，不得作为恢复包导入」
// → 点 backup-import 尝试导入该文件 → 断言 backup-error 显示
// rangeExportRejectionMessage 且账本不变。
//
// 系统保存文件对话框与系统打开文件对话框都是系统 UI：Windows 走备份页的应用内
// 保存路径/备份文件选择对话框（预填保存路径或输入导出路径后确认，不调用
// FileSelectorPlatform）；其它平台在 FileSelectorPlatform 边界装记录型替身。
// getSaveLocation 按 Android 的未实现形态抛 UnimplementedError，
// SystemBackupFileService 回退到应用文档目录 wang_pu_tong_backups 落盘；openFile
// 返回刚导出的时间范围包路径。

import 'dart:convert';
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
  int getSaveLocationCalls = 0;
  int openFileCalls = 0;
  String? suggestedName;
  String? openFilePath;
  List<XTypeGroup>? acceptedTypeGroups;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    getSaveLocationCalls += 1;
    suggestedName = options.suggestedName;
    throw UnimplementedError('getSavePath() has not been implemented.');
  }

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    openFileCalls += 1;
    this.acceptedTypeGroups = acceptedTypeGroups;
    final String? path = openFilePath;
    return path == null ? null : XFile(path);
  }
}

String _dateLabel(DateTime date) {
  const List<String> months = <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${months[date.month - 1]} ${date.day}, ${date.year}';
}

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J26 设置 → 备份与恢复 → 按时间范围导出（仅审计，不可导入恢复）', (
    WidgetTester tester,
  ) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j26');
    final _RecordingFileSelectorPlatform selector =
        _RecordingFileSelectorPlatform();

    await driver.step('启动 App → 商品 Tab 新建商品（准备导出数据）', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await createProductViaUi(
        tester,
        sku: '6900000000166',
        name: '时间范围导出测试商品',
        unit: '件',
        price: '1',
      );
      expect(await readLedgerEvents(), isNotEmpty);
    });

    await driver.step('设置 → 备份与恢复 → 点 backup-export-range', () async {
      await tapByKey(tester, 'nav-settings');
      await revealByKey(tester, 'settings-backup');
      await tapByKey(tester, 'settings-backup');
      await pumpUntilVisible(tester, find.text('备份与恢复'));
      expect(find.text('按时间范围导出仅用于审计与人工核对，不得作为恢复包导入。'), findsOneWidget);

      if (Platform.isAndroid) {
        expect(FileSelectorPlatform.instance, isA<FileSelectorAndroid>());
      }
      final FileSelectorPlatform original = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = selector;
      addTearDown(() => FileSelectorPlatform.instance = original);

      await tapByKey(tester, 'backup-export-range');
      await pumpUntilVisible(tester, find.text('Select range'));
    });

    String exportPath = '';
    int eventCount = 0;

    await driver.step('日期范围选择器选区间 → 断言 backup-export-result 与审计提示', () async {
      final DateTime today = DateTime.now();
      final Finder todayLabel = find.bySemanticsLabel(
        RegExp(RegExp.escape(_dateLabel(today))),
      );
      expect(todayLabel, findsOneWidget);
      await tester.tap(todayLabel);
      await tester.pumpAndSettle();
      await tester.tap(todayLabel);
      await tester.pumpAndSettle();
      await tapByText(tester, 'Save');
      if (Platform.isWindows) {
        await pumpUntilVisible(
          tester,
          find.byKey(const ValueKey<String>('backup-save-path-input')),
        );
        final String prefilledPath = await pumpUntilTextFieldText(
          tester,
          'backup-save-path-input',
        );
        expect(prefilledPath, endsWith('_range.json'));
        await tapByKey(tester, 'backup-save-path-confirm');
      }
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('backup-export-result')),
      );

      if (Platform.isWindows) {
        expect(selector.getSaveLocationCalls, 0);
      } else {
        expect(selector.getSaveLocationCalls, 1);
        expect(selector.suggestedName, endsWith('_range.json'));
      }

      final Text result = tester.widget<Text>(
        find.byKey(const ValueKey<String>('backup-export-result')),
      );
      final List<String> lines = (result.data ?? '').split('\n');
      expect(lines, hasLength(2));
      final RegExpMatch? match = RegExp(
        r'^已导出 (\d+) 条事件$',
      ).firstMatch(lines[0]);
      expect(match, isNotNull);
      expect(lines[1], startsWith('文件：'));
      exportPath = lines[1].substring('文件：'.length);
      expect(exportPath, endsWith('.json'));
      expect(exportPath, contains('wang_pu_tong_backups'));
      expect(exportPath, contains('_range'));
      expect(File(exportPath).existsSync(), isTrue);
      eventCount = int.parse(match!.group(1)!);
      expect(eventCount, greaterThan(0));
      expect(eventCount, (await readLedgerEvents()).length);
      expect(find.text('按时间范围导出仅用于审计与人工核对，不得作为恢复包导入。'), findsOneWidget);

      final Map<String, Object?> bundle =
          jsonDecode(File(exportPath).readAsStringSync())
              as Map<String, Object?>;
      final Map<String, Object?> manifest = Map<String, Object?>.from(
        bundle['manifest']! as Map,
      );
      expect(manifest['range_from'], isNotNull);
      expect(manifest['range_to'], isNotNull);
    });

    await driver.step(
      '点 backup-import 尝试导入该文件 → 断言 backup-error 拒绝文案且账本不变',
      () async {
        final List<String> beforeIds = (await readLedgerEvents())
            .map((event) => event.eventId)
            .toList();
        if (Platform.isWindows) {
          await tapByKey(tester, 'backup-import');
          await pumpUntilVisible(
            tester,
            find.byKey(const ValueKey<String>('backup-import-path-input')),
          );
          await enterTextByKey(tester, 'backup-import-path-input', exportPath);
          await tapByKey(tester, 'backup-import-path-confirm');
        } else {
          selector.openFilePath = exportPath;

          await tapByKey(tester, 'backup-import');
        }
        await pumpUntilVisible(
          tester,
          find.byKey(const ValueKey<String>('backup-error')),
        );

        if (Platform.isWindows) {
          expect(selector.openFileCalls, 0);
        } else {
          expect(selector.openFileCalls, 1);
        }
        final Text error = tester.widget<Text>(
          find.byKey(const ValueKey<String>('backup-error')),
        );
        expect(error.data, '按时间范围导出仅用于审计与人工核对，不得作为恢复包导入');
        expect(
          find.byKey(const ValueKey<String>('backup-import-report')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('backup-import-hash')),
          findsNothing,
        );

        final List<String> afterIds = (await readLedgerEvents())
            .map((event) => event.eventId)
            .toList();
        expect(afterIds, beforeIds);
        expect(afterIds.length, eventCount);
      },
    );
  });
}
