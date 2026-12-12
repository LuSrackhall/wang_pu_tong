// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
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
  'product_id': 'product-1',
  'direction': 'in',
  'qty': index + 1,
  'reason': 'test',
  'reference': 'ref-$index',
};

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

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(find.textContaining('2 条事件'), findsOneWidget);
    expect(fileService.files, hasLength(1));
    final String exportPath = fileService.files.keys.single;

    // 重复导入同一文件：全部按重复计数。
    fileService.nextImportPath = exportPath;
    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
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
}
