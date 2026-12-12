import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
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
  Future<String> readFile(String path) async {
    final content = files[path];
    if (content == null) {
      throw StateError('missing fake file $path');
    }
    return content;
  }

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
  test('导出→导入空库恢复 store_id→追加→再次导出/导入闭环', () async {
    final fileService = _FakeBackupFileService();
    var clockValue = DateTime.utc(2026, 6, 1, 8);
    DateTime clock() {
      final value = clockValue;
      clockValue = clockValue.add(const Duration(seconds: 1));
      return value;
    }

    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.database.dispose);
    sourceStore.setMeta('store_id', 'store-1');
    sourceStore.setMeta('device_id', 'device-a');
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'product.created',
      payload: <String, Object?>{
        'product_id': 'product-1',
        'sku': 'SKU-1',
        'name': '可乐',
        'category': '饮料',
        'unit': '瓶',
        'initial_price': 3.5,
      },
    );
    for (var index = 0; index < 2; index++) {
      sourceStore.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'stock.moved',
        payload: _movementPayload(index),
      );
    }

    final sourceBackup = BackupService(
      eventStore: sourceStore,
      fileService: fileService,
      clock: clock,
    );
    final exported = await sourceBackup.export();
    expect(exported.eventCount, 3);
    expect(exported.filePath, contains('wang_pu_tong_backup_'));
    expect(fileService.files, contains(exported.filePath));

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    final targetBackup = BackupService(
      eventStore: targetStore,
      fileService: fileService,
      clock: clock,
    );
    fileService.nextImportPath = exported.filePath;
    final report = await targetBackup.importFromFile();

    expect(report.importedEvents, 3);
    expect(report.complete, isTrue);
    expect(targetStore.meta('store_id'), 'store-1');
    expect(targetStore.count(), 3);

    // 换机后继续追加本地事件，并以恢复后的 store_id 再次导出/导入。
    targetStore.appendNew(
      storeId: targetStore.meta('store_id')!,
      deviceId: 'device-b',
      type: 'stock.moved',
      payload: _movementPayload(10),
    );
    final secondExport = await targetBackup.export();
    expect(secondExport.eventCount, 4);

    final thirdStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(thirdStore.database.dispose);
    final thirdBackup = BackupService(
      eventStore: thirdStore,
      fileService: fileService,
      clock: clock,
    );
    fileService.nextImportPath = secondExport.filePath;
    final secondReport = await thirdBackup.importFromFile();
    expect(secondReport.importedEvents, 4);
    expect(thirdStore.meta('store_id'), 'store-1');
    expect(thirdStore.count(), 4);
  });

  test('时间范围导出只包含范围内事件并标注审计用途', () async {
    final fileService = _FakeBackupFileService();
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
      now: DateTime.utc(2026, 1, 1),
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(1),
      now: DateTime.utc(2026, 6, 1),
    );

    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 2),
    );
    final result = await service.export(
      from: DateTime.utc(2026, 5, 1),
      to: DateTime.utc(2026, 7, 1),
    );
    expect(result.eventCount, 1);
    expect(result.from, isNotNull);
    expect(result.to, isNotNull);
  });
}
