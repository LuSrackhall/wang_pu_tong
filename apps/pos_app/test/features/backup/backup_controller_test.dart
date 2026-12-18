import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/backup/application/backup_controller.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';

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

void main() {
  test('导入备份后刷新班次仓储：开班写入新店铺并可再次导出', () async {
    final fileService = _FakeBackupFileService();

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
    final exported = await BackupService(
      eventStore: sourceStore,
      fileService: fileService,
    ).export();
    fileService.nextImportPath = exported.filePath;

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => targetStore),
        backupServiceProvider.overrideWith(
          (Ref ref) async =>
              BackupService(eventStore: targetStore, fileService: fileService),
        ),
      ],
    );
    addTearDown(container.dispose);

    // 模拟应用启动进入收银页：先创建班次仓储并缓存首次启动生成的店铺身份。
    final before = await container.read(shiftRepositoryProvider.future);
    expect(
      targetStore.meta('store_id'),
      isNot(BackupService.placeholderStoreId),
    );

    await container.read(backupControllerProvider.notifier).importBackup();
    expect(targetStore.meta('store_id'), 'store-1');

    final after = await container.read(shiftRepositoryProvider.future);
    expect(identical(before, after), isFalse);

    after.openShift(operatorId: 'op', openingCash: Money.fromYuan(100));
    final shiftEvent = targetStore.latest().firstWhere(
      (LedgerEvent event) => event.type == 'shift.opened',
    );
    expect(shiftEvent.storeId, 'store-1');

    final backupService = await container.read(backupServiceProvider.future);
    final reExported = await backupService.export();
    expect(reExported.eventCount, 2);
  });
}
