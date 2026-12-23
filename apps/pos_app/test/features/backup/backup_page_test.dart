// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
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
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';

class _FakeBackupFileService implements BackupFileService {
  final Map<String, String> files = <String, String>{};
  String? nextImportPath;

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    final path = '/fake/$suggestedName';
    files[path] = content;
    return path;
  }

  @override
  Future<String> saveExportToPath(String path, String content) async {
    files[path] = content;
    return path;
  }

  @override
  Future<String?> pickImportFile() async => nextImportPath;

  @override
  Future<String> readFile(String path) async => files[path]!;

  @override
  Future<void> shareFile(String path) async {}
}

Map<String, Object?> _movementPayload(int index) => <String, Object?>{
  'movement_id': 'movement-$index',
  'stock_unit_id': 'product-1',
  'direction': 'in',
  'qty': index + 1,
  'reason': 'test',
  'reference': 'ref-$index',
};

class _PendingSaveFileService extends _FakeBackupFileService {
  final Completer<String> save = Completer<String>();

  @override
  Future<String> saveExport(String suggestedName, String content) =>
      save.future;
}

class _PendingImportFileService extends _FakeBackupFileService {
  final Completer<String?> pickImport = Completer<String?>();

  @override
  Future<String?> pickImportFile() => pickImport.future;
}

class _PendingSavePathFileService extends _FakeBackupFileService {
  final Completer<String> saveToPath = Completer<String>();

  @override
  Future<String> saveExportToPath(String path, String content) =>
      saveToPath.future;
}

class _PendingSaveFileSelector extends FileSelectorPlatform {
  _PendingSaveFileSelector(this.result);

  final Future<FileSaveLocation?> result;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) => result;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => null;
}

class _PendingOpenFileSelector extends FileSelectorPlatform {
  _PendingOpenFileSelector(this.result);

  final Future<XFile?> result;
  int openFileCalls = 0;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async => null;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) {
    openFileCalls++;
    return result;
  }
}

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

class _DiskSyncBackupFileService implements BackupFileService {
  final List<String> savedPaths = <String>[];
  final List<String> importedPaths = <String>[];

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    fail('Windows 导出不应走系统保存对话框 saveExport');
  }

  @override
  Future<String> saveExportToPath(String path, String content) async {
    savedPaths.add(path);
    File(path).writeAsStringSync(content, flush: true);
    return path;
  }

  @override
  Future<String?> pickImportFile() async {
    fail('Windows 导入不应走系统文件选择对话框 pickImportFile');
  }

  @override
  Future<String> readFile(String path) async {
    importedPaths.add(path);
    return File(path).readAsStringSync();
  }

  @override
  Future<void> shareFile(String path) async {}
}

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

String _textFieldText(WidgetTester tester, String key) {
  final Finder finder = find.byKey(ValueKey<String>(key));
  if (finder.evaluate().isEmpty) {
    return '';
  }
  return tester.widget<TextField>(finder).controller!.text;
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (ready()) {
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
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
  testWidgets('备份页导出、导入报告与冲突明细渲染', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    for (var index = 0; index < 2; index++) {
      store.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'stock.moved',
        payload: _movementPayload(index),
      );
    }

    final fileService = _FakeBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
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
    expect(find.textContaining('HarmonyOS'), findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'backup-pass-1',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(find.textContaining('2 条事件'), findsOneWidget);
    expect(fileService.files, hasLength(1));
    expect(isEncryptedBackupContent(fileService.files.values.single), isTrue);
    final String exportPath = fileService.files.keys.single;

    // 重复导入同一文件：全部按重复计数。
    fileService.nextImportPath = exportPath;
    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'backup-pass-1',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('总事件 2 · 导入 0 · 重复 2 · 冲突 0 · 拒绝 0'),
      findsOneWidget,
    );

    // 构造同 event_id 不同内容的冲突包并导入。
    final LedgerEvent original = store.eventsByHlc(limit: 10).first;
    final Map<String, Object?> modifiedJson = original.toJson();
    modifiedJson['payload'] = <String, Object?>{
      ..._movementPayload(0),
      'qty': 999,
    };
    final conflicting = LedgerExportBundle.create(
      storeId: 'store-1',
      deviceId: 'device-a',
      events: <LedgerEvent>[LedgerEvent.fromJson(modifiedJson)],
    );
    fileService.files['/fake/conflict.json'] = conflicting.encode();
    fileService.nextImportPath = '/fake/conflict.json';
    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('总事件 1 · 导入 0 · 重复 0 · 冲突 1 · 拒绝 0'),
      findsOneWidget,
    );
    expect(find.textContaining('冲突：content_mismatch'), findsOneWidget);
  });

  testWidgets('导入时间范围包显示明确拒绝原因且账本不变', (WidgetTester tester) async {
    final fileService = _FakeBackupFileService();
    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.database.dispose);
    sourceStore.setMeta('store_id', 'store-1');
    sourceStore.setMeta('device_id', 'device-a');
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
      now: DateTime.utc(2026, 5, 1),
    );
    final exported = await BackupService(
      eventStore: sourceStore,
      fileService: fileService,
    ).export(from: DateTime.utc(2026, 5, 1), to: DateTime.utc(2026, 5, 31));

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    final service = BackupService(
      eventStore: targetStore,
      fileService: fileService,
    );
    fileService.nextImportPath = exported.filePath;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => targetStore),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await tester.pumpAndSettle();

    final Finder errorFinder = find.byKey(
      const ValueKey<String>('backup-error'),
    );
    expect(errorFinder, findsOneWidget);
    expect(
      tester.widget<Text>(errorFinder).data,
      contains('按时间范围导出仅用于审计与人工核对，不得作为恢复包导入'),
    );
    expect(targetStore.count(), 0);
    expect(targetStore.meta('store_id'), isNull);
  });

  testWidgets('原生保存对话框未完成时显示等待提示并可取消等待', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final fileService = _PendingSaveFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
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
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsOneWidget,
    );
    expect(find.textContaining('正在等待系统文件对话框'), findsOneWidget);
    final FilledButton exportAll = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('backup-export-all')),
    );
    final FilledButton importButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('backup-import')),
    );
    expect(exportAll.onPressed, isNull);
    expect(importButton.onPressed, isNull);

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-picker-cancel')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('backup-error')))
          .data,
      '已取消等待系统文件对话框',
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-export-all')),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('导入等待系统文件对话框时等待提示位于导入备份卡片内并可取消等待', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final fileService = _PendingImportFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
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

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsOneWidget,
    );
    final Finder importCard = find.ancestor(
      of: find.text('导入备份'),
      matching: find.byType(Card),
    );
    final Finder exportCard = find.ancestor(
      of: find.text('导出备份'),
      matching: find.byType(Card),
    );
    expect(importCard, findsOneWidget);
    expect(exportCard, findsOneWidget);
    expect(
      find.descendant(
        of: importCard,
        matching: find.byKey(const ValueKey<String>('backup-picker-waiting')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: exportCard,
        matching: find.byKey(const ValueKey<String>('backup-picker-waiting')),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: importCard,
        matching: find.byKey(const ValueKey<String>('backup-picker-cancel')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: exportCard,
        matching: find.byKey(const ValueKey<String>('backup-picker-cancel')),
      ),
      findsNothing,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-picker-cancel')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('backup-error')))
          .data,
      '已取消等待系统文件对话框',
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-import')),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('最近导入批次列表展示 content_hash', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.recordImportBatch(
      batchId: 'batch-1',
      source: 'ledger-export:device-b',
      eventCount: 3,
      duplicateCount: 1,
      contentHash: 'sha256:deadbeef',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [eventStoreProvider.overrideWith((Ref ref) async => store)],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-batch-hash-batch-1')),
      findsOneWidget,
    );
    expect(find.textContaining('sha256:deadbeef'), findsOneWidget);
  });

  testWidgets('pickImportFile 超时后显示超时提示与「重试」「返回」入口', (
    WidgetTester tester,
  ) async {
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    final _PendingOpenFileSelector selector = _PendingOpenFileSelector(
      Completer<XFile?>().future,
    );
    FileSelectorPlatform.instance = selector;
    addTearDown(() => FileSelectorPlatform.instance = originalFileSelector);

    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final service = BackupService(
      eventStore: store,
      fileService: const SystemBackupFileService(
        filePickerTimeout: Duration(milliseconds: 10),
      ),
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

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();

    final Finder errorFinder = find.byKey(
      const ValueKey<String>('backup-error'),
    );
    expect(errorFinder, findsOneWidget);
    final String errorText = tester.widget<Text>(errorFinder).data!;
    expect(errorText, contains('系统文件对话框等待超时'));
    expect(errorText, isNot(contains('系统窗口')));
    expect(
      find.byKey(const ValueKey<String>('backup-error-retry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-error-return')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('backup-error-return')));
    await tester.pump();
    expect(errorFinder, findsNothing);
    expect(selector.openFileCalls, 1);

    // 再次触发超时后点击「重试」应重新走导入操作并再次得到超时入口。
    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();
    expect(errorFinder, findsOneWidget);
    expect(selector.openFileCalls, 2);

    await tester.tap(find.byKey(const ValueKey<String>('backup-error-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();
    expect(selector.openFileCalls, 3);
    expect(errorFinder, findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-error-retry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-error-return')),
      findsOneWidget,
    );
  });

  _testWidgetsAsWindows('Windows 全量导出走应用内路径对话框，不调用 getSaveLocation', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-export-',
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

    final fileService = _DiskSyncBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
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
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-save-path-input')),
    );
    expect(
      find.byKey(const ValueKey<String>('backup-save-path-input')),
      findsOneWidget,
    );
    final String savePath =
        '${tempDirectory.path}${Platform.pathSeparator}win-export.wptbak';
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-save-path-input')),
      savePath,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-confirm')),
    );
    await tester.pumpAndSettle();
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-export-result')),
    );

    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(File(savePath).existsSync(), isTrue);
    expect(isEncryptedBackupContent(File(savePath).readAsStringSync()), isTrue);
    expect(fileService.savedPaths, <String>[savePath]);
    expect(selector.getSaveLocationCalls, 0);
    expect(selector.openFileCalls, 0);
  });

  _testWidgetsAsWindows('Windows 选择备份文件导入走应用内路径对话框，不调用 openFile', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-import-',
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
    final File recentFile = File(
      '${backupDirectory.path}${Platform.pathSeparator}recent-backup.json',
    );
    final LedgerExportBundle bundle = LedgerExportBundle.create(
      storeId: 'store-1',
      deviceId: 'device-a',
      events: <LedgerEvent>[],
    );
    recentFile.writeAsStringSync(bundle.encode());
    final File manualFile = File(
      '${tempDirectory.path}${Platform.pathSeparator}manual-backup.json',
    )..writeAsStringSync(bundle.encode());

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

    final fileService = _DiskSyncBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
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

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await _pumpUntilVisible(
      tester,
      find.byKey(
        const ValueKey<String>('backup-recent-file-recent-backup.json'),
      ),
    );
    expect(
      find.byKey(const ValueKey<String>('backup-import-path-input')),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<String>('backup-recent-file-recent-backup.json'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(
        const ValueKey<String>('backup-recent-file-recent-backup.json'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('backup-import-report')),
      findsOneWidget,
    );
    expect(fileService.importedPaths, <String>[recentFile.path]);
    expect(selector.openFileCalls, 0);
    expect(selector.getSaveLocationCalls, 0);

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-import-path-input')),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-import-path-input')),
      manualFile.path,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-import-path-confirm')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('backup-import-report')),
      findsOneWidget,
    );
    expect(
      find.textContaining('总事件 0 · 导入 0 · 重复 0 · 冲突 0 · 拒绝 0'),
      findsOneWidget,
    );
    expect(fileService.importedPaths, <String>[
      recentFile.path,
      manualFile.path,
    ]);
    expect(selector.openFileCalls, 0);
  });

  _testWidgetsAsWindows('Windows 全量导出默认预填保存路径可直接确认并创建备份目录', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-default-path-',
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
      fileService: const SystemBackupFileService(),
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

    final Directory backupDirectory = Directory(
      '${tempDirectory.path}${Platform.pathSeparator}'
      '${SystemBackupFileService.backupDirectoryName}',
    );
    expect(backupDirectory.existsSync(), isFalse);

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-save-path-input')),
    );
    await _pumpUntil(
      tester,
      () => _textFieldText(tester, 'backup-save-path-input').isNotEmpty,
    );
    final String prefilledPath = _textFieldText(
      tester,
      'backup-save-path-input',
    );
    expect(
      prefilledPath,
      startsWith(
        '${backupDirectory.path}${Platform.pathSeparator}'
        'wang_pu_tong_backup_',
      ),
    );
    expect(prefilledPath, endsWith('.wptbak'));
    expect(backupDirectory.existsSync(), isFalse);
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-confirm')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-export-result')),
    );

    expect(find.byKey(const ValueKey<String>('backup-error')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(File(prefilledPath).existsSync(), isTrue);
    expect(
      isEncryptedBackupContent(File(prefilledPath).readAsStringSync()),
      isTrue,
    );
    expect(selector.getSaveLocationCalls, 0);
    expect(selector.openFileCalls, 0);
  });

  _testWidgetsAsWindows('Windows 应用内路径流程不显示等待系统文件对话框并保持可完成', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-no-waiting-',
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

    final fileService = _PendingSavePathFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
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
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-save-path-input')),
    );
    final String savePath =
        '${tempDirectory.path}${Platform.pathSeparator}pending.wptbak';
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-save-path-input')),
      savePath,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-confirm')),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-export-all')),
          )
          .onPressed,
      isNull,
    );

    fileService.saveToPath.complete(savePath);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-export-all')),
          )
          .onPressed,
      isNotNull,
    );
    expect(selector.getSaveLocationCalls, 0);
    expect(selector.openFileCalls, 0);
  });

  _testWidgetsAsWindows('Windows 按时间范围导出走应用内路径对话框', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-range-',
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
      now: DateTime.utc(2026, 12, 19, 12),
    );

    final service = BackupService(
      eventStore: store,
      fileService: const SystemBackupFileService(),
      clock: () => DateTime.utc(2026, 12, 19, 12),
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

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-range')));
    await tester.pumpAndSettle();
    expect(find.text('Select range'), findsOneWidget);
    final Finder dec19 = find.bySemanticsLabel(RegExp('December 19, 2026'));
    expect(dec19, findsOneWidget);
    await tester.tap(dec19);
    await tester.pumpAndSettle();
    await tester.tap(dec19);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-save-path-input')),
    );
    await _pumpUntil(
      tester,
      () => _textFieldText(tester, 'backup-save-path-input').isNotEmpty,
    );
    final String prefilledPath = _textFieldText(
      tester,
      'backup-save-path-input',
    );
    expect(
      prefilledPath,
      startsWith(
        '${tempDirectory.path}${Platform.pathSeparator}'
        '${SystemBackupFileService.backupDirectoryName}'
        '${Platform.pathSeparator}wang_pu_tong_backup_',
      ),
    );
    expect(prefilledPath, endsWith('_range.json'));

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-export-result')),
    );

    expect(find.byKey(const ValueKey<String>('backup-error')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(File(prefilledPath).existsSync(), isTrue);
    expect(
      isEncryptedBackupContent(File(prefilledPath).readAsStringSync()),
      isFalse,
    );
    expect(selector.getSaveLocationCalls, 0);
    expect(selector.openFileCalls, 0);
  });

  _testWidgetsAsWindows('Windows 选择加密备份导入：输入密码后重试导入成功', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-encrypted-import-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });

    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.database.dispose);
    sourceStore.setMeta('store_id', 'store-1');
    sourceStore.setMeta('device_id', 'device-a');
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );
    final String encryptedPath =
        '${tempDirectory.path}${Platform.pathSeparator}encrypted.wptbak';
    await tester.runAsync(() async {
      await BackupService(
        eventStore: sourceStore,
        fileService: const SystemBackupFileService(),
        clock: () => DateTime.utc(2026, 6, 1, 8),
      ).export(passphrase: 'shop1234', savePath: encryptedPath);
    });
    expect(File(encryptedPath).existsSync(), isTrue);
    expect(
      isEncryptedBackupContent(File(encryptedPath).readAsStringSync()),
      isTrue,
    );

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

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    final service = BackupService(
      eventStore: targetStore,
      fileService: const SystemBackupFileService(),
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => targetStore),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-import-path-input')),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-import-path-input')),
      encryptedPath,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-import-path-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
    );
    expect(find.text('输入备份密码'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-import-report')),
    );

    expect(
      find.byKey(const ValueKey<String>('backup-import-report')),
      findsOneWidget,
    );
    expect(
      find.textContaining('总事件 1 · 导入 1 · 重复 0 · 冲突 0 · 拒绝 0'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    expect(selector.openFileCalls, 0);
    expect(selector.getSaveLocationCalls, 0);
    expect(targetStore.count(), 1);
    expect(targetStore.meta('store_id'), 'store-1');
  });

  testWidgets('导出系统对话框超时后显示超时提示与「重试」「返回」入口', (WidgetTester tester) async {
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = _PendingSaveFileSelector(
      Completer<FileSaveLocation?>().future,
    );
    addTearDown(() => FileSelectorPlatform.instance = originalFileSelector);

    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final service = BackupService(
      eventStore: store,
      fileService: const SystemBackupFileService(
        filePickerTimeout: Duration(milliseconds: 10),
      ),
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
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pump();
    final Finder errorFinder = find.byKey(
      const ValueKey<String>('backup-error'),
    );
    for (
      var attempt = 0;
      attempt < 20 && errorFinder.evaluate().isEmpty;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(errorFinder, findsOneWidget);
    final String errorText = tester.widget<Text>(errorFinder).data!;
    expect(errorText, contains('系统文件对话框等待超时'));
    expect(errorText, isNot(contains('系统窗口')));
    expect(
      find.byKey(const ValueKey<String>('backup-error-retry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-error-return')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('backup-error-return')));
    await tester.pump();
    expect(errorFinder, findsNothing);
  });
}
