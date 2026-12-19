// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'dart:io';

import 'package:file_selector_android/file_selector_android.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/backup/application/backup_controller.dart';
import 'package:pos_app/features/backup/backup_page.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';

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

void main() {
  late Directory tempDirectory;
  late FileSelectorPlatform originalFileSelectorPlatform;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'wpt-backup-android-',
    );
    originalFileSelectorPlatform = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = FileSelectorAndroid();
  });

  tearDown(() async {
    FileSelectorPlatform.instance = originalFileSelectorPlatform;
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
    expect(text, contains(tempDirectory.path));
    expect(
      text,
      contains(
        '${Platform.pathSeparator}'
        '${SystemBackupFileService.backupDirectoryName}'
        '${Platform.pathSeparator}',
      ),
    );
    final String path = text
        .split('\n')
        .firstWhere((String line) => line.startsWith('文件：'))
        .substring('文件：'.length);
    expect(File(path).existsSync(), isTrue);
  }

  test('SystemBackupFileService.saveExport 在 Android 平台回退到应用备份目录', () async {
    final SystemBackupFileService service = SystemBackupFileService(
      directoryProvider: () async => tempDirectory,
    );

    final String path = await service.saveExport('backup.json', '{"ok":true}');

    expect(
      path,
      '${tempDirectory.path}${Platform.pathSeparator}'
      '${SystemBackupFileService.backupDirectoryName}'
      '${Platform.pathSeparator}backup.json',
    );
    expect(await File(path).readAsString(), '{"ok":true}');
  });

  test('SystemBackupFileService.saveExport 原生对话框超时后抛出可提示错误', () async {
    final Completer<FileSaveLocation?> picker = Completer<FileSaveLocation?>();
    FileSelectorPlatform.instance = _PendingSaveFileSelector(picker.future);
    final SystemBackupFileService service = SystemBackupFileService(
      filePickerTimeout: const Duration(milliseconds: 10),
      directoryProvider: () async => tempDirectory,
    );

    expect(
      service.saveExport('backup.json', '{}'),
      throwsA(
        isA<SystemFilePickerTimeout>().having(
          (SystemFilePickerTimeout error) => error.message,
          'message',
          contains('等待超时'),
        ),
      ),
    );
  });

  testWidgets('Android 全量导出：保存阶段回退到应用备份目录并显示导出结果', (WidgetTester tester) async {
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
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();

    expectExportSucceeded(tester);
  });

  testWidgets('Android 按时间范围导出：保存阶段回退到应用备份目录并显示导出结果', (
    WidgetTester tester,
  ) async {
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

    final Finder dec19 = find.bySemanticsLabel(RegExp('December 19, 2026'));
    expect(dec19, findsOneWidget);
    await tester.tap(dec19);
    await tester.pumpAndSettle();
    await tester.tap(dec19);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expectExportSucceeded(tester);
  });
}
