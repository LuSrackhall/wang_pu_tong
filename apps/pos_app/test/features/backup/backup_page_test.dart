// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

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
}
