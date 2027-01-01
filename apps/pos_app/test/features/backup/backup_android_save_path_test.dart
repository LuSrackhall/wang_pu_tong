// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/backup/application/backup_controller.dart';
import 'package:pos_app/features/backup/backup_page.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

class _RecordingSharePlatform extends SharePlatform {
  final List<ShareParams> calls = <ShareParams>[];

  @override
  Future<ShareResult> share(ShareParams params) async {
    calls.add(params);
    return const ShareResult('', ShareResultStatus.success);
  }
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
  }) => result;
}

class _FixedSaveFileSelector extends FileSelectorPlatform {
  _FixedSaveFileSelector(this.result);

  final FileSaveLocation? result;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async => result;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  late FileSelectorPlatform originalFileSelectorPlatform;
  late SharePlatform originalSharePlatform;
  final _RecordingSharePlatform sharePlatform = _RecordingSharePlatform();
  final List<MethodCall> safCalls = <MethodCall>[];
  Future<Object?> Function(MethodCall call)? safHandler;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'wpt-backup-android-',
    );
    originalFileSelectorPlatform = FileSelectorPlatform.instance;
    originalSharePlatform = SharePlatform.instance;
    SharePlatform.instance = sharePlatform;
    sharePlatform.calls.clear();
    safCalls.clear();
    safHandler = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemBackupFileService.androidSafChannel, (
          MethodCall call,
        ) async {
          safCalls.add(call);
          if (safHandler != null) {
            return safHandler!(call);
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          SystemBackupFileService.androidSafChannel,
          null,
        );
    FileSelectorPlatform.instance = originalFileSelectorPlatform;
    SharePlatform.instance = originalSharePlatform;
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  BackupService buildService(SqliteEventStore store) => BackupService(
    eventStore: store,
    fileService: SystemBackupFileService(
      directoryProvider: () async => tempDirectory,
    ),
    clock: () => DateTime.utc(2026, 12, 19, 12),
  );

  Future<void> pumpBackupPage(
    WidgetTester tester,
    SqliteEventStore store,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith(
            (Ref ref) async => buildService(store),
          ),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectExportSucceeded(WidgetTester tester) {
    expect(find.byKey(const ValueKey<String>('backup-error')), findsNothing);
    final Finder result = find.byKey(
      const ValueKey<String>('backup-export-result'),
    );
    expect(result, findsOneWidget);
    final String text = tester.widget<Text>(result).data!;
    expect(text, isNot(contains(tempDirectory.path)));
    expect(text, isNot(contains('content://')));
    expect(text, contains('已保存在本机：'));
    final String name = text
        .split('\n')
        .firstWhere((String line) => line.startsWith('已保存在本机：'))
        .substring('已保存在本机：'.length);
    expect(name, isNotEmpty);
    expect(name, isNot(contains(Platform.pathSeparator)));
    expect(name, isNot(contains('/')));
    expect(
      name,
      (safCalls.last.arguments as Map<Object?, Object?>)['suggestedName'],
    );
  }

  test('SystemBackupFileService.saveExport 在 Android 平台走 SAF 保存成功', () async {
    const String encodedUri =
        'content://saf/document/primary%3ADownload%2Fbackup.json';
    safHandler = (MethodCall call) async => encodedUri;
    final SystemBackupFileService service = SystemBackupFileService(
      directoryProvider: () async => tempDirectory,
    );

    final String path = await service.saveExport('backup.json', '{"ok":true}');

    expect(path, encodedUri);
    expect(safCalls, hasLength(1));
    expect(safCalls.single.method, 'saveExport');
    final Map<Object?, Object?> args =
        safCalls.single.arguments as Map<Object?, Object?>;
    expect(args['suggestedName'], 'backup.json');
    expect(args['content'], '{"ok":true}');
    final List<RecentBackupFile> recent = await service.listRecentBackups();
    expect(recent.first.path, encodedUri);
    expect(recent.first.fileName, 'backup.json');
  });

  test('backupFileBaseName 解码 URI 编码的 content URI 取真实文件名', () {
    expect(
      backupFileBaseName(
        'content://com.android.providers.downloads.documents/document/'
        'primary%3ADownload%2Fwang_pu_tong_backup_20261219.wptbak',
      ),
      'wang_pu_tong_backup_20261219.wptbak',
    );
    expect(
      backupFileBaseName('content://saf/backup%2Ffoo%20bar.wptbak'),
      'foo bar.wptbak',
    );
    expect(backupFileBaseName('content://saf/backup.json'), 'backup.json');
    expect(backupFileBaseName('content://saf/backup%2'), 'backup%2');
  });

  test('SystemBackupFileService.readFile 对 content URI 通过 SAF 读取原文', () async {
    const String contentUri =
        'content://saf/document/primary%3ADownload%2Fbackup.json';
    safHandler = (MethodCall call) async {
      expect(call.method, 'readExportUri');
      final Map<Object?, Object?> args =
          call.arguments as Map<Object?, Object?>;
      expect(args['uri'], contentUri);
      return '{"ok":true}';
    };
    final SystemBackupFileService service = SystemBackupFileService(
      directoryProvider: () async => tempDirectory,
    );

    final String content = await service.readFile(contentUri);

    expect(content, '{"ok":true}');
    expect(safCalls, hasLength(1));
    expect(safCalls.single.method, 'readExportUri');
    expect(
      (safCalls.single.arguments as Map<Object?, Object?>)['uri'],
      contentUri,
    );
  });

  test('SystemBackupFileService.shareFile 对 content URI 先缓存为本地文件再分享', () async {
    const String contentUri =
        'content://saf/document/primary%3ADownload%2Fbackup.wptbak';
    final File cached = File(
      '${tempDirectory.path}${Platform.pathSeparator}backup.wptbak',
    )..writeAsStringSync('{}');
    safHandler = (MethodCall call) async {
      expect(call.method, 'cacheExportUri');
      final Map<Object?, Object?> args =
          call.arguments as Map<Object?, Object?>;
      expect(args['uri'], contentUri);
      expect(args['suggestedName'], 'backup.wptbak');
      return cached.path;
    };
    final SystemBackupFileService service = SystemBackupFileService(
      directoryProvider: () async => tempDirectory,
    );

    await service.shareFile(contentUri);

    expect(safCalls, hasLength(1));
    expect(safCalls.single.method, 'cacheExportUri');
    expect(sharePlatform.calls, hasLength(1));
    final String sharedPath = sharePlatform.calls.single.files!.single.path;
    expect(sharedPath, cached.path);
    expect(sharedPath, isNot(contains('content://')));
    expect(File(sharedPath).existsSync(), isTrue);
  });

  test(
    'SystemBackupFileService.saveExport 在 Android 遇到 SAF 写入失败时明确报错且不回退',
    () async {
      safHandler = (MethodCall call) async => throw PlatformException(
        code: 'SAF_WRITE_FAILED',
        message: 'disk full',
      );
      final SystemBackupFileService service = SystemBackupFileService(
        directoryProvider: () async => tempDirectory,
      );

      await expectLater(
        service.saveExport('backup.json', '{}'),
        throwsA(
          isA<BackupFileServiceException>().having(
            (BackupFileServiceException error) => error.message,
            'message',
            contains('保存备份失败'),
          ),
        ),
      );
      expect(safCalls, hasLength(1));
      expect(safCalls.single.method, 'saveExport');
      final Directory backupDirectory = Directory(
        '${tempDirectory.path}${Platform.pathSeparator}'
        '${SystemBackupFileService.backupDirectoryName}',
      );
      expect(backupDirectory.existsSync(), isFalse);
    },
  );

  test('SystemBackupFileService.saveExport 在 Android 缺少插件时仍回退应用目录', () async {
    safHandler = (MethodCall call) async => throw MissingPluginException(
      'No implementation found for method saveExport',
    );
    final SystemBackupFileService service = SystemBackupFileService(
      directoryProvider: () async => tempDirectory,
    );

    final String path = await service.saveExport('backup.json', '{"ok":true}');

    expect(path, contains(SystemBackupFileService.backupDirectoryName));
    expect(File(path).existsSync(), isTrue);
    expect(File(path).readAsStringSync(), '{"ok":true}');
  });

  test(
    'SystemBackupFileService.saveExport 在 Android SAF 取消返回 null 按取消处理',
    () async {
      final SystemBackupFileService service = SystemBackupFileService(
        directoryProvider: () async => tempDirectory,
      );

      expect(
        service.saveExport('backup.json', '{}'),
        throwsA(isA<BackupPickerCancelled>()),
      );
    },
  );

  test(
    'SystemBackupFileService.saveExport 非 Android 平台继续走 getSaveLocation',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final String target =
            '${tempDirectory.path}${Platform.pathSeparator}chosen.json';
        FileSelectorPlatform.instance = _FixedSaveFileSelector(
          FileSaveLocation(target),
        );
        final SystemBackupFileService service = SystemBackupFileService(
          directoryProvider: () async => tempDirectory,
        );

        final String path = await service.saveExport(
          'backup.json',
          '{"ok":true}',
        );

        expect(path, target);
        expect(await File(target).readAsString(), '{"ok":true}');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  test('SystemBackupFileService.saveExport 原生对话框超时后抛出可提示错误', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final Completer<FileSaveLocation?> picker =
          Completer<FileSaveLocation?>();
      FileSelectorPlatform.instance = _PendingSaveFileSelector(picker.future);
      final SystemBackupFileService service = SystemBackupFileService(
        filePickerTimeout: const Duration(milliseconds: 10),
        directoryProvider: () async => tempDirectory,
      );

      await expectLater(
        service.saveExport('backup.json', '{}'),
        throwsA(
          isA<SystemFilePickerTimeout>().having(
            (SystemFilePickerTimeout error) => error.message,
            'message',
            contains('等待超时'),
          ),
        ),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('SystemBackupFileService.pickImportFile 原生对话框超时后抛出可提示错误', () async {
    final Completer<XFile?> picker = Completer<XFile?>();
    FileSelectorPlatform.instance = _PendingOpenFileSelector(picker.future);
    final SystemBackupFileService service = SystemBackupFileService(
      filePickerTimeout: const Duration(milliseconds: 10),
      directoryProvider: () async => tempDirectory,
    );

    await expectLater(
      service.pickImportFile(),
      throwsA(
        isA<SystemFilePickerTimeout>().having(
          (SystemFilePickerTimeout error) => error.message,
          'message',
          contains('系统文件选择对话框等待超时'),
        ),
      ),
    );
  });

  test('SystemBackupFileService.listRecentBackups 按修改时间倒序最多 5 条', () async {
    final Directory directory = Directory(
      '${tempDirectory.path}${Platform.pathSeparator}'
      '${SystemBackupFileService.backupDirectoryName}',
    )..createSync(recursive: true);
    for (int index = 0; index < 6; index++) {
      final File file = File(
        '${directory.path}${Platform.pathSeparator}backup-$index.wptbak',
      );
      file.writeAsStringSync('{}');
      await file.setLastModified(DateTime(2026, 1, 1 + index));
    }
    final SystemBackupFileService service = SystemBackupFileService(
      directoryProvider: () async => tempDirectory,
    );

    final List<RecentBackupFile> recent = await service.listRecentBackups();

    expect(recent, hasLength(5));
    expect(recent.first.fileName, 'backup-5.wptbak');
    expect(recent.last.fileName, 'backup-1.wptbak');
  });

  testWidgets('Android 全量导出：SAF 保存成功并显示导出结果', (WidgetTester tester) async {
    safHandler = (MethodCall call) async =>
        'content://saf/${(call.arguments as Map)['suggestedName']}';
    final SqliteEventStore store = SqliteEventStore(
      openInMemoryLedgerDatabase(),
    );
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    await pumpBackupPage(tester, store);

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    expect(find.text('设置备份密码'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      '123456',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      '123456',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();

    expectExportSucceeded(tester);
  });

  testWidgets('Android 按时间范围导出：SAF 保存成功并显示导出结果', (WidgetTester tester) async {
    safHandler = (MethodCall call) async =>
        'content://saf/${(call.arguments as Map)['suggestedName']}';
    final SqliteEventStore store = SqliteEventStore(
      openInMemoryLedgerDatabase(),
    );
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    await pumpBackupPage(tester, store);

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-range')));
    await tester.pumpAndSettle();
    expect(find.text('Select range'), findsOneWidget);

    final Finder todayCell = find.bySemanticsLabel(RegExp(r', Today$'));
    expect(todayCell, findsOneWidget);
    await tester.tap(todayCell);
    await tester.pumpAndSettle();
    await tester.tap(todayCell);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expectExportSucceeded(tester);
  });

  testWidgets('Android 导出后最近备份条目可点击并经由 SAF 读取导入', (WidgetTester tester) async {
    final Map<String, String> safFiles = <String, String>{};
    safHandler = (MethodCall call) async {
      final Map<Object?, Object?> args =
          call.arguments as Map<Object?, Object?>;
      switch (call.method) {
        case 'saveExport':
          final String suggestedName = args['suggestedName']! as String;
          final String content = args['content']! as String;
          final String uri = 'content://saf/$suggestedName';
          safFiles[uri] = content;
          return uri;
        case 'readExportUri':
          return safFiles[args['uri']! as String];
        default:
          return null;
      }
    };
    final SqliteEventStore store = SqliteEventStore(
      openInMemoryLedgerDatabase(),
    );
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    await pumpBackupPage(tester, store);

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      '123456',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      '123456',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();
    expectExportSucceeded(tester);
    expect(safFiles, hasLength(1));
    final String savedUri = safFiles.keys.single;
    expect(savedUri, startsWith('content://saf/'));

    final Finder recentItem = find.byKey(
      const ValueKey<String>('backup-recent-item-0'),
    );
    await tester.scrollUntilVisible(
      recentItem,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: recentItem,
        matching: find.text(backupFileBaseName(savedUri)),
      ),
      findsOneWidget,
    );

    await tester.tap(recentItem);
    await tester.pumpAndSettle();
    expect(find.text('输入备份密码'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      '123456',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-import-report')),
      findsOneWidget,
    );
    final List<MethodCall> readCalls = safCalls
        .where((MethodCall call) => call.method == 'readExportUri')
        .toList();
    expect(readCalls, isNotEmpty);
    expect(
      (readCalls.first.arguments as Map<Object?, Object?>)['uri'],
      savedUri,
    );
  });

  test('SystemBackupFileService.saveExportToPath 在父目录不存在时自动创建并写入', () async {
    final String path =
        '${tempDirectory.path}${Platform.pathSeparator}not-yet'
        '${Platform.pathSeparator}nested${Platform.pathSeparator}backup.wptbak';
    expect(File(path).parent.existsSync(), isFalse);

    final String saved = await SystemBackupFileService().saveExportToPath(
      path,
      '{"ok":true}',
    );

    expect(saved, path);
    expect(File(path).existsSync(), isTrue);
    expect(File(path).parent.existsSync(), isTrue);
    expect(File(path).readAsStringSync(), '{"ok":true}');
  });

  test('SystemBackupFileService 默认 filePickerTimeout 为 30 秒', () {
    expect(
      SystemBackupFileService().filePickerTimeout,
      const Duration(seconds: 30),
    );
  });
}
