// J24 设置 → 备份与恢复 → 设置密码全量导出 → 选择备份文件导入 → 输入同一密码 → 最近导入批次。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 覆盖 LLM 用户视角 E2E #175 的「建议固化的路径」：设置 → 备份与恢复 → 全量导出
// →「设置备份密码」输入密码 → 确定 → 断言 backup-export-result 的
// 「已导出 N 条事件 文件：…wptbak」→「选择备份文件导入」→ 在 FileSelectorPlatform
// 边界装记录型替身返回刚导出的 .wptbak → 输入同一密码 → 断言 backup-import-report
// → 断言「最近导入批次」的 backup-batch-<batchId> 卡片出现导入记录。
//
// 系统保存文件对话框与系统打开文件对话框都是系统 UI：Windows 走备份页的应用内
// 保存路径/备份文件选择对话框（预填保存路径或输入导出路径后确认，不调用
// FileSelectorPlatform）；其它平台在 FileSelectorPlatform 边界装记录型替身，不
// 拉起真实对话框。getSaveLocation 按 Android 的未实现形态抛 UnimplementedError，
// SystemBackupFileService 回退到应用文档目录 wang_pu_tong_backups 落盘；openFile
// 返回刚导出的 .wptbak 路径。

import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:file_selector_android/file_selector_android.dart';
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';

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

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J24 设置 → 备份与恢复 → 设置密码全量导出 → 选择备份文件导入 → 最近导入批次', (
    WidgetTester tester,
  ) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j24');

    await driver.step('启动 App → 商品 Tab 新建商品（准备导出数据）', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await createProductViaUi(
        tester,
        sku: '6900000000175',
        name: '备份导入测试商品',
        unit: '件',
        price: '1',
      );
      expect(await readLedgerEvents(), isNotEmpty);
    });

    await driver.step('设置 → 备份与恢复', () async {
      await tapByKey(tester, 'nav-settings');
      await revealByKey(tester, 'settings-backup');
      await tapByKey(tester, 'settings-backup');
      await pumpUntilVisible(tester, find.text('备份与恢复'));
      await revealByKey(tester, 'backup-export-all');
      expect(find.text('全量导出'), findsOneWidget);
    });

    final _RecordingFileSelectorPlatform selector =
        _RecordingFileSelectorPlatform();
    String exportPath = '';
    int eventCount = 0;

    await driver.step('全量导出 →「设置备份密码」输入密码 → 确定', () async {
      if (Platform.isAndroid) {
        expect(FileSelectorPlatform.instance, isA<FileSelectorAndroid>());
      }
      final FileSelectorPlatform original = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = selector;
      addTearDown(() => FileSelectorPlatform.instance = original);

      await tapByKey(tester, 'backup-export-all');
      await pumpUntilVisible(tester, find.text('设置备份密码'));
      await enterTextByKey(tester, 'backup-passphrase-input', '1234');
      await tapByKey(tester, 'backup-passphrase-confirm');
      if (Platform.isWindows) {
        await pumpUntilVisible(
          tester,
          find.byKey(const ValueKey<String>('backup-save-path-input')),
        );
        final String prefilledPath = await pumpUntilTextFieldText(
          tester,
          'backup-save-path-input',
        );
        expect(prefilledPath, endsWith('.wptbak'));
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
        expect(selector.suggestedName, endsWith('.wptbak'));
      }
    });

    await driver.step(
      '断言 backup-export-result 的「已导出 N 条事件 文件：…wptbak」',
      () async {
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
        expect(exportPath, endsWith('.wptbak'));
        expect(exportPath, contains('wang_pu_tong_backups'));
        expect(File(exportPath).existsSync(), isTrue);
        eventCount = int.parse(match!.group(1)!);
        expect(eventCount, greaterThan(0));
        expect(eventCount, (await readLedgerEvents()).length);
        expect(
          isEncryptedBackupContent(File(exportPath).readAsStringSync()),
          isTrue,
        );
      },
    );

    await driver.step(
      '选择备份文件导入 → 输入刚导出的 .wptbak 路径 → 输入同一密码',
      () async {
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
        await pumpUntilVisible(tester, find.text('输入备份密码'));

        if (Platform.isWindows) {
          expect(selector.openFileCalls, 0);
          expect(selector.getSaveLocationCalls, 0);
        } else {
          expect(selector.openFileCalls, 1);
          final List<XTypeGroup>? groups = selector.acceptedTypeGroups;
          expect(groups, isNotNull);
          expect(groups, hasLength(1));
          expect(groups!.single.label, '账本备份 / 商品档案包');
          expect(
            groups.single.extensions,
            containsAll(<String>['json', 'csv', 'wptbak']),
          );
        }

        await enterTextByKey(tester, 'backup-passphrase-input', '1234');
        await tapByKey(tester, 'backup-passphrase-confirm');
        await revealByKey(tester, 'backup-import-report');
      },
    );

    await driver.step('断言 backup-import-report 与「最近导入批次」的导入记录', () async {
      final Text report = tester.widget<Text>(
        find.byKey(const ValueKey<String>('backup-import-report')),
      );
      expect(
        report.data,
        '总事件 $eventCount · 导入 0 · 重复 $eventCount · 冲突 0 · 拒绝 0',
      );

      final Text hash = tester.widget<Text>(
        find.byKey(const ValueKey<String>('backup-import-hash')),
      );
      final String contentHash = (hash.data ?? '').substring('内容哈希：'.length);
      final String batchId =
          'import-${contentHash.substring('sha256:'.length)}';

      await revealByKey(tester, 'backup-batch-$batchId');
      expect(
        find.byKey(ValueKey<String>('backup-batch-$batchId')),
        findsOneWidget,
      );
      expect(find.text(batchId), findsOneWidget);
      final Text batchHash = tester.widget<Text>(
        find.byKey(ValueKey<String>('backup-batch-hash-$batchId')),
      );
      expect(batchHash.data, '内容哈希：$contentHash');
      expect(find.textContaining('ledger-export'), findsOneWidget);
      expect(
        find.textContaining('$eventCount 条（重复 $eventCount）'),
        findsOneWidget,
      );
    });
  });
}
