// J24 设置 → 备份与恢复 → 备份本机数据（设置密码并确认）→ 从备份恢复 → 输入同一密码 → 最近导入批次。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 覆盖 LLM 用户视角 E2E #175 的「建议固化的路径」：设置 → 备份与恢复 → 备份本机数据
// →「设置备份密码」输入密码并确认 → 确定 → 断言 backup-success-hint「备份成功」、
// backup-export-counts「本次备份：商品 1 个 · 订单 0 笔 · 班次 0 个」与
// backup-export-result「已备份 N 条记录 / 已保存在本机：…wptbak」→「从备份恢复」→ 在
// FileSelectorPlatform 边界装记录型替身返回刚导出的 .wptbak → 输入同一密码 →
// 断言 backup-import-report → 断言「最近导入批次」的 backup-batch-<batchId> 卡片出现导入记录。
//
// 系统保存文件对话框与系统打开文件对话框都是系统 UI：
// - Windows 走备份页的应用内保存路径/备份文件选择对话框（预填保存路径或输入
//   导出路径后确认，不调用 FileSelectorPlatform）；
// - Android 走 SystemBackupFileService 的 wangputong/backup_saf MethodChannel（SAF），
//   在 TestDefaultBinaryMessenger 边界装替身，把导出内容写入应用支持目录的 backing
//   文件并返回 content:// URI（与真机 ACTION_CREATE_DOCUMENT 返回值一致）；
//   readExportUri 按 URI 返回 backing 文本，供导入与「最近备份」读取；
// - 其它平台在 FileSelectorPlatform 边界装记录型替身，getSaveLocation 抛
//   UnimplementedError 触发应用文档目录 wang_pu_tong_backups 回退落盘；
// - openFile 返回刚导出的 .wptbak 路径（Android 为 content URI）。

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

  testWidgets('J24 设置 → 备份与恢复 → 备份本机数据（设置密码）→ 从备份恢复 → 最近导入批次', (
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
      expect(find.text('备份本机数据'), findsNWidgets(2));
    });

    final _RecordingFileSelectorPlatform selector =
        _RecordingFileSelectorPlatform();
    String exportPath = '';
    String? windowsSavePath;
    String? safBackingPath;
    String? safSavedUri;
    Map<String, String> safBackingByUri = <String, String>{};
    int eventCount = 0;

    await driver.step('备份本机数据 →「设置备份密码」输入密码并确认 → 确定', () async {
      if (Platform.isAndroid) {
        expect(FileSelectorPlatform.instance, isA<FileSelectorAndroid>());
      }
      final FileSelectorPlatform original = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = selector;
      addTearDown(() => FileSelectorPlatform.instance = original);

      final List<MethodCall> safCalls = <MethodCall>[];
      String? safSavedPath;
      safBackingByUri = <String, String>{};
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
                final String uri = 'content://e2e-saf/$suggestedName';
                safSavedUri = uri;
                safBackingByUri[uri] = file.path;
                return uri;
              case 'readExportUri':
                final String uri = args['uri']! as String;
                final String? backing = safBackingByUri[uri];
                if (backing == null) {
                  throw PlatformException(
                    code: 'SAF_READ_FAILED',
                    message: 'unknown uri $uri',
                  );
                }
                return File(backing).readAsStringSync();
              case 'cacheExportUri':
                final String uri = args['uri']! as String;
                return safBackingByUri[uri];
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
        eventCount = int.parse(match!.group(1)!);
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
        expect(
          find.byKey(const ValueKey<String>('backup-next-step-products')),
          findsOneWidget,
        );
        expect(find.text('去建商品'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('backup-next-step-checkout')),
          findsOneWidget,
        );
        expect(find.text('去开单'), findsOneWidget);
        expect(find.textContaining('事件'), findsNothing);
      },
    );

    await driver.step(
      '选择备份文件导入 → Windows 输入刚导出的 .wptbak 路径或系统选择器返回 → 输入同一密码',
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
          expect(groups!.single.label, '店铺数据备份 / 商品档案包');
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

    if (Platform.isAndroid) {
      await driver.step(
        '最近备份列表显示 content URI 导出条目 → 点击 backup-recent-item-0 输入同一密码并导入成功',
        () async {
          selector.openFilePath = null;
          final Finder recentItem = find.byKey(
            const ValueKey<String>('backup-recent-item-0'),
          );
          await revealFinder(tester, recentItem);
          expect(recentItem, findsOneWidget);
          expect(
            find.descendant(
              of: recentItem,
              matching: find.text(backupFileBaseName(exportPath)),
            ),
            findsOneWidget,
          );

          await tester.tap(recentItem);
          await pumpUntilVisible(tester, find.text('输入备份密码'));
          await enterTextByKey(tester, 'backup-passphrase-input', '1234');
          await tapByKey(tester, 'backup-passphrase-confirm');
          await revealByKey(tester, 'backup-import-report');

          final Text report = tester.widget<Text>(
            find.byKey(const ValueKey<String>('backup-import-report')),
          );
          expect(
            report.data,
            '总记录 $eventCount · 导入 0 · 重复 $eventCount · 冲突 0 · 拒绝 0',
          );
        },
      );
    }

    await driver.step('断言 backup-import-report 与「最近导入批次」的导入记录', () async {
      final Text report = tester.widget<Text>(
        find.byKey(const ValueKey<String>('backup-import-report')),
      );
      expect(
        report.data,
        '总记录 $eventCount · 导入 0 · 重复 $eventCount · 冲突 0 · 拒绝 0',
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
