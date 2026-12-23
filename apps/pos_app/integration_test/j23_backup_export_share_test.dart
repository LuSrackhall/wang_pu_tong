// J23 设置 → 备份与恢复 → 全量导出（含密码）→ 分享备份文件。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 覆盖 LLM 用户视角 E2E #165 的「建议固化的路径」：设置 → 备份与恢复 → 全量导出
// →「设置备份密码」输入密码 → 确定 → 断言 backup-export-result 的
// 「已导出 N 条事件 文件：…wptbak」→ 点 backup-share → 在 share_plus 边界装
// 记录型替身断言收到该文件路径（不断言真实系统分享面板）。
//
// 系统保存文件对话框与系统分享面板都是系统 UI：Windows 走备份页的应用内保存路径
// 对话框（预填应用文档目录 wang_pu_tong_backups 下的路径，直接确认即可，不调用
// FileSelectorPlatform）；其它平台在 FileSelectorPlatform 与 SharePlatform 边界
// 装记录型替身，不拉起真实对话框/面板：getSaveLocation 按 Android 的未实现形态
// 抛 UnimplementedError，SystemBackupFileService 回退到应用文档目录落盘。

import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:file_selector_android/file_selector_android.dart';
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
// ignore: depend_on_referenced_packages
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

class _RecordingFileSelectorPlatform extends FileSelectorPlatform {
  int getSaveLocationCalls = 0;
  String? suggestedName;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    getSaveLocationCalls += 1;
    suggestedName = options.suggestedName;
    throw UnimplementedError('getSavePath() has not been implemented.');
  }
}

class _RecordingSharePlatform extends SharePlatform {
  final List<ShareParams> calls = <ShareParams>[];

  @override
  Future<ShareResult> share(ShareParams params) async {
    calls.add(params);
    return const ShareResult('', ShareResultStatus.success);
  }
}

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J23 设置 → 备份与恢复 → 全量导出（含密码）→ 分享备份文件', (
    WidgetTester tester,
  ) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j23');

    await driver.step('启动 App → 商品 Tab 新建商品（准备导出数据）', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await createProductViaUi(
        tester,
        sku: '6900000000165',
        name: '备份导出测试商品',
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

    String exportPath = '';

    await driver.step('全量导出 →「设置备份密码」输入密码 → 确定', () async {
      if (Platform.isAndroid) {
        expect(FileSelectorPlatform.instance, isA<FileSelectorAndroid>());
      }
      final FileSelectorPlatform original = FileSelectorPlatform.instance;
      final _RecordingFileSelectorPlatform selector =
          _RecordingFileSelectorPlatform();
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
        final int eventCount = int.parse(match!.group(1)!);
        expect(eventCount, greaterThan(0));
        expect(eventCount, (await readLedgerEvents()).length);
        expect(
          isEncryptedBackupContent(File(exportPath).readAsStringSync()),
          isTrue,
        );
      },
    );

    await driver.step('点 backup-share → share_plus 边界记录型替身收到该文件路径', () async {
      expect(find.text('分享文件'), findsOneWidget);
      final SharePlatform original = SharePlatform.instance;
      final _RecordingSharePlatform recorder = _RecordingSharePlatform();
      SharePlatform.instance = recorder;
      addTearDown(() => SharePlatform.instance = original);

      await tapByKey(tester, 'backup-share');

      expect(recorder.calls, hasLength(1));
      final ShareParams params = recorder.calls.single;
      expect(params.files, isNotNull);
      expect(params.files, hasLength(1));
      expect(params.files!.single.path, exportPath);
    });
  });
}
