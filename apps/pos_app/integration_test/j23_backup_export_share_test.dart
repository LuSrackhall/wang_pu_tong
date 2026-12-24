// J23 设置 → 备份与恢复 → 备份本机数据（含密码）→ 分享备份文件。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 覆盖 LLM 用户视角 E2E #165 的「建议固化的路径」：设置 → 备份与恢复 → 备份本机数据
// →「设置备份密码」输入密码并确认 → 确定 → 断言 backup-success-hint「备份成功」、
// backup-export-counts「本次备份：商品 1 个 · 订单 0 笔 · 班次 0 个」与
// backup-export-result 的「已备份 N 条记录 已保存在本机：…wptbak」→ 点 backup-share
// → 在 share_plus 边界装记录型替身断言收到该文件路径（不断言真实系统分享面板）。
//
// 系统保存文件对话框、系统分享面板与 Android SAF 都是系统 UI：
// - Windows 走备份页的应用内保存路径对话框（预填应用文档目录 wang_pu_tong_backups 下的
//   路径，直接确认即可，不调用 FileSelectorPlatform）；
// - Android 走 SystemBackupFileService 的 wangputong/backup_saf MethodChannel（SAF），
//   在 TestDefaultBinaryMessenger 边界装替身，把导出内容写入应用支持目录的 backing
//   文件并返回 content:// URI（与真机 ACTION_CREATE_DOCUMENT 返回值一致）；分享时
//   替身处理 cacheExportUri 返回 backing 本地路径；
// - 其它平台在 FileSelectorPlatform 边界装记录型替身，getSaveLocation 按 Android 的
//   未实现形态抛 UnimplementedError，SystemBackupFileService 回退到应用文档目录
//   wang_pu_tong_backups 落盘；
// - 分享面板在 SharePlatform 边界装记录型替身，断言收到本地文件路径（不是 content://）。

import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:file_selector_android/file_selector_android.dart';
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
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

  testWidgets('J23 设置 → 备份与恢复 → 备份本机数据（含密码）→ 分享备份文件', (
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
      expect(find.text('备份本机数据'), findsNWidgets(2));
      expect(find.text('全量导出'), findsNothing);
    });

    String exportPath = '';
    String? safBackingPath;
    String? safSavedUri;

    await driver.step('备份本机数据 →「设置备份密码」输入密码并确认 → 确定', () async {
      if (Platform.isAndroid) {
        expect(FileSelectorPlatform.instance, isA<FileSelectorAndroid>());
      }
      final FileSelectorPlatform original = FileSelectorPlatform.instance;
      final _RecordingFileSelectorPlatform selector =
          _RecordingFileSelectorPlatform();
      FileSelectorPlatform.instance = selector;
      addTearDown(() => FileSelectorPlatform.instance = original);

      final List<MethodCall> safCalls = <MethodCall>[];
      String? safSavedPath;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemBackupFileService.androidSafChannel, (
            MethodCall call,
          ) async {
            safCalls.add(call);
            final Map<Object?, Object?> args =
                call.arguments as Map<Object?, Object?>;
            switch (call.method) {
              case 'saveExport':
                final String suggestedName = args['suggestedName']! as String;
                final String content = args['content']! as String;
                final Directory support =
                    await getApplicationSupportDirectory();
                final Directory directory = Directory(
                  '${support.path}${Platform.pathSeparator}e2e-saf-backups',
                );
                directory.createSync(recursive: true);
                final File file = File(
                  '${directory.path}${Platform.pathSeparator}$suggestedName',
                );
                file.writeAsStringSync(content, flush: true);
                safSavedPath = file.path;
                safSavedUri = 'content://e2e-saf/$suggestedName';
                return safSavedUri;
              case 'cacheExportUri':
                expect(args['uri'], safSavedUri);
                expect(safSavedPath, isNotNull);
                return safSavedPath;
              case 'readExportUri':
                expect(args['uri'], safSavedUri);
                return File(safSavedPath!).readAsStringSync();
              default:
                return null;
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              SystemBackupFileService.androidSafChannel,
              null,
            );
      });

      await tapByKey(tester, 'backup-export-all');
      await pumpUntilVisible(tester, find.text('设置备份密码'));
      await enterTextByKey(tester, 'backup-passphrase-input', '1234');
      await enterTextByKey(tester, 'backup-passphrase-confirm-input', '1234');
      await tapByKey(tester, 'backup-passphrase-confirm');
      String? windowsSavePath;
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
        windowsSavePath = prefilledPath;
        await tapByKey(tester, 'backup-save-path-confirm');
      }
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('backup-export-result')),
      );

      if (Platform.isWindows) {
        expect(selector.getSaveLocationCalls, 0);
        exportPath = windowsSavePath!;
      } else if (Platform.isAndroid) {
        expect(selector.getSaveLocationCalls, 0);
        expect(safCalls, hasLength(1));
        final MethodCall call = safCalls.single;
        expect(call.method, 'saveExport');
        final Map<Object?, Object?> args =
            call.arguments as Map<Object?, Object?>;
        expect(args['suggestedName'], endsWith('.wptbak'));
        expect(safSavedPath, isNotNull);
        expect(safSavedUri, startsWith('content://e2e-saf/'));
        exportPath = safSavedUri!;
        safBackingPath = safSavedPath;
      } else {
        expect(selector.getSaveLocationCalls, 1);
        expect(selector.suggestedName, endsWith('.wptbak'));
        final Directory documents = await getApplicationDocumentsDirectory();
        exportPath =
            '${documents.path}${Platform.pathSeparator}'
            '${SystemBackupFileService.backupDirectoryName}'
            '${Platform.pathSeparator}${selector.suggestedName}';
      }
      final File backingFile = Platform.isAndroid
          ? File(safBackingPath!)
          : File(exportPath);
      expect(backingFile.existsSync(), isTrue);
    });

    await driver.step(
      '断言备份成功提示、业务数量与 backup-export-result 的「已备份 N 条记录 已保存在本机：…wptbak」',
      () async {
        final Text result = tester.widget<Text>(
          find.byKey(const ValueKey<String>('backup-export-result')),
        );
        final List<String> lines = (result.data ?? '').split('\n');
        expect(lines, hasLength(2));
        final RegExpMatch? match = RegExp(
          r'^已备份 (\d+) 条记录$',
        ).firstMatch(lines[0]);
        expect(match, isNotNull);
        expect(lines[1], startsWith('已保存在本机：'));
        final String shownName = lines[1].substring('已保存在本机：'.length);
        expect(shownName, endsWith('.wptbak'));
        expect(shownName, backupFileBaseName(exportPath));
        expect(shownName, isNot(contains('/')));
        expect(shownName, isNot(contains('\\')));
        expect(lines[1], isNot(contains('wang_pu_tong_backups')));
        final File backingFile = Platform.isAndroid
            ? File(safBackingPath!)
            : File(exportPath);
        expect(backingFile.existsSync(), isTrue);
        final int eventCount = int.parse(match!.group(1)!);
        expect(eventCount, greaterThan(0));
        expect(eventCount, (await readLedgerEvents()).length);
        expect(
          isEncryptedBackupContent(backingFile.readAsStringSync()),
          isTrue,
        );
        final Text counts = tester.widget<Text>(
          find.byKey(const ValueKey<String>('backup-export-counts')),
        );
        expect(counts.data, '本次备份：商品 1 个 · 订单 0 笔 · 班次 0 个');
        expect(
          find.byKey(const ValueKey<String>('backup-success-hint')),
          findsOneWidget,
        );
        expect(find.text('备份成功'), findsOneWidget);
      },
    );

    await driver.step('点 backup-share → share_plus 边界记录型替身收到本地文件路径', () async {
      expect(find.text('分享/另存'), findsOneWidget);
      final SharePlatform original = SharePlatform.instance;
      final _RecordingSharePlatform recorder = _RecordingSharePlatform();
      SharePlatform.instance = recorder;
      addTearDown(() => SharePlatform.instance = original);

      await tapByKey(tester, 'backup-share');

      expect(recorder.calls, hasLength(1));
      final ShareParams params = recorder.calls.single;
      expect(params.files, isNotNull);
      expect(params.files, hasLength(1));
      final String sharedPath = params.files!.single.path;
      if (Platform.isAndroid) {
        expect(sharedPath, safBackingPath);
        expect(sharedPath, isNot(contains('content://')));
        expect(File(sharedPath).existsSync(), isTrue);
      } else {
        expect(sharedPath, exportPath);
      }
    });
  });
}
