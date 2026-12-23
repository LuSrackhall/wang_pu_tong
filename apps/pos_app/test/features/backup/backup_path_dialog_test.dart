// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/backup/application/backup_controller.dart';
import 'package:pos_app/features/backup/backup_page.dart';
import 'package:pos_app/features/backup/backup_path_dialog.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';

class _FailOnCallFileSelector extends FileSelectorPlatform {
  int getSaveLocationCalls = 0;
  int openFileCalls = 0;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    getSaveLocationCalls++;
    fail('Windows 应用内路径对话框不应调用 getSaveLocation');
  }

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    openFileCalls++;
    fail('Windows 应用内路径对话框不应调用 openFile');
  }
}

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.documentsPath);

  final String documentsPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => documentsPath;
}

Map<String, Object?> _movementPayload(int index) => <String, Object?>{
  'movement_id': 'movement-$index',
  'stock_unit_id': 'product-1',
  'direction': 'in',
  'qty': index + 1,
  'reason': 'test',
  'reference': 'ref-$index',
};

Future<void> _pumpUntilVisible(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (finder.evaluate().isNotEmpty) {
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Widget _dialogLauncher({
  required String buttonKey,
  required String label,
  required Future<String?> Function(BuildContext context) open,
  required List<String?> results,
}) {
  return MaterialApp(
    home: Builder(
      builder: (BuildContext context) => Scaffold(
        body: Center(
          child: ElevatedButton(
            key: ValueKey<String>(buttonKey),
            onPressed: () async {
              results.add(await open(context));
            },
            child: Text(label),
          ),
        ),
      ),
    ),
  );
}

/// 在测试体内设置 Windows 平台覆盖，并在测试体结束前恢复。
///
/// flutter_test 会在测试体返回后、addTearDown 之前校验 foundation debug
/// 变量未被改动，因此不能用 addTearDown 延迟还原。
void _testWidgetsAsWindows(
  String description,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(description, (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

void main() {
  testWidgets('保存路径对话框：空路径确认提示请输入路径，取消返回 null', (WidgetTester tester) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-save-dialog-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });
    final List<String?> results = <String?>[];
    await tester.pumpWidget(
      _dialogLauncher(
        buttonKey: 'open-save-dialog',
        label: '打开保存对话框',
        open: (BuildContext context) => showBackupSavePathDialog(
          context,
          suggestedName: 'x.wptbak',
          directoryProvider: () async => tempDirectory,
        ),
        results: results,
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open-save-dialog')));
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-save-path-input')),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-save-path-input')),
      '',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-confirm')),
    );
    await tester.pumpAndSettle();
    expect(find.text('请输入路径'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-save-path-input')),
      findsOneWidget,
    );
    expect(results, isEmpty);

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-cancel')),
    );
    await tester.pumpAndSettle();
    expect(results, <String?>[null]);
    expect(
      find.byKey(const ValueKey<String>('backup-save-path-input')),
      findsNothing,
    );
  });

  testWidgets('导入路径对话框：空目录提示暂无最近备份，空输入确认提示请输入路径，取消返回 null', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-import-dialog-empty-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });
    final List<String?> results = <String?>[];
    await tester.pumpWidget(
      _dialogLauncher(
        buttonKey: 'open-import-dialog',
        label: '打开导入对话框',
        open: (BuildContext context) => showBackupImportPathDialog(
          context,
          directoryProvider: () async => tempDirectory,
        ),
        results: results,
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open-import-dialog')));
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-import-path-input')),
    );
    await _pumpUntilVisible(tester, find.text('暂无最近备份'));
    expect(find.text('暂无最近备份'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-import-path-confirm')),
    );
    await tester.pumpAndSettle();
    expect(find.text('请输入路径'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-import-path-input')),
      findsOneWidget,
    );
    expect(results, isEmpty);

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-import-path-cancel')),
    );
    await tester.pumpAndSettle();
    expect(results, <String?>[null]);
    expect(
      find.byKey(const ValueKey<String>('backup-import-path-input')),
      findsNothing,
    );
  });

  testWidgets('导入路径对话框：列出最近备份文件并点选返回路径', (WidgetTester tester) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-import-dialog-files-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });
    final Directory backupDirectory = Directory(
      '${tempDirectory.path}${Platform.pathSeparator}'
      '${SystemBackupFileService.backupDirectoryName}',
    )..createSync(recursive: true);
    final File jsonFile = File(
      '${backupDirectory.path}${Platform.pathSeparator}a.json',
    )..writeAsStringSync('{}');
    final File wptbakFile = File(
      '${backupDirectory.path}${Platform.pathSeparator}b.wptbak',
    )..writeAsStringSync('{}');
    File(
      '${backupDirectory.path}${Platform.pathSeparator}readme.txt',
    ).writeAsStringSync('ignored');

    final List<String?> results = <String?>[];
    await tester.pumpWidget(
      _dialogLauncher(
        buttonKey: 'open-import-dialog',
        label: '打开导入对话框',
        open: (BuildContext context) => showBackupImportPathDialog(
          context,
          directoryProvider: () async => tempDirectory,
        ),
        results: results,
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open-import-dialog')));
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-import-path-input')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-recent-file-a.json')),
    );
    expect(
      find.byKey(const ValueKey<String>('backup-recent-file-a.json')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-recent-file-b.wptbak')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-recent-file-readme.txt')),
      findsNothing,
    );
    expect(wptbakFile.existsSync(), isTrue);

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-recent-file-a.json')),
    );
    await tester.pumpAndSettle();
    expect(results, <String?>[jsonFile.path]);
  });

  _testWidgetsAsWindows('Windows 路径对话框取消不产生错误且不显示导出结果', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-dialog-cancel-page-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });
    final PathProviderPlatform originalPathProvider =
        PathProviderPlatform.instance;
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    final _FailOnCallFileSelector selector = _FailOnCallFileSelector();
    PathProviderPlatform.instance = _FakePathProviderPlatform(
      tempDirectory.path,
    );
    FileSelectorPlatform.instance = selector;
    addTearDown(() {
      PathProviderPlatform.instance = originalPathProvider;
      FileSelectorPlatform.instance = originalFileSelector;
    });

    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );
    final service = BackupService(
      eventStore: store,
      fileService: SystemBackupFileService(),
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-save-path-input')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-cancel')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('backup-error')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-import-path-input')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-import-path-cancel')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('backup-error')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('backup-import-report')),
      findsNothing,
    );
    expect(selector.getSaveLocationCalls, 0);
    expect(selector.openFileCalls, 0);
  });

  _testWidgetsAsWindows('Windows 保存路径父级为普通文件时显示导出失败提示', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-dialog-error-page-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });
    final File blockingFile = File(
      '${tempDirectory.path}${Platform.pathSeparator}blocked',
    )..writeAsStringSync('not-a-directory');
    final String savePath =
        '${blockingFile.path}${Platform.pathSeparator}child.wptbak';

    final PathProviderPlatform originalPathProvider =
        PathProviderPlatform.instance;
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    final _FailOnCallFileSelector selector = _FailOnCallFileSelector();
    PathProviderPlatform.instance = _FakePathProviderPlatform(
      tempDirectory.path,
    );
    FileSelectorPlatform.instance = selector;
    addTearDown(() {
      PathProviderPlatform.instance = originalPathProvider;
      FileSelectorPlatform.instance = originalFileSelector;
    });

    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );
    final service = BackupService(
      eventStore: store,
      fileService: SystemBackupFileService(),
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-save-path-input')),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-save-path-input')),
      savePath,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-error')),
    );

    final Finder errorFinder = find.byKey(
      const ValueKey<String>('backup-error'),
    );
    expect(errorFinder, findsOneWidget);
    expect(tester.widget<Text>(errorFinder).data, startsWith('导出失败：'));
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsNothing,
    );
    expect(selector.getSaveLocationCalls, 0);
    expect(selector.openFileCalls, 0);
  });
}
