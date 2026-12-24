import 'dart:async';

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
  Future<String> saveExportToPath(String path, String content) async {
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
  Future<List<RecentBackupFile>> listRecentBackups() async =>
      const <RecentBackupFile>[];

  @override
  Future<void> shareFile(String path) async {}
}

class _BlockingBackupFileService extends _FakeBackupFileService {
  final Completer<String> save = Completer<String>();
  final Completer<String> saveToPath = Completer<String>();
  final Completer<String?> pick = Completer<String?>();
  final Completer<String> read = Completer<String>();

  @override
  Future<String> saveExport(String suggestedName, String content) =>
      save.future;

  @override
  Future<String> saveExportToPath(String path, String content) =>
      saveToPath.future;

  @override
  Future<String?> pickImportFile() => pick.future;

  @override
  Future<String> readFile(String path) => read.future;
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
      type: 'stock.unit.created',
      payload: <String, Object?>{
        'product_id': 'product-1',
        'barcode': 'SKU-1',
        'stock_unit_id': 'stock-unit-1',
        'name': '可乐',
        'category': '饮料',
        'unit': '瓶',
        'price_cents': 350,
        'operator_id': 'operator-1',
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

  test('仅系统对话框路径置等待提示标志，应用内路径不置位', () async {
    final blocking = _BlockingBackupFileService();
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        backupServiceProvider.overrideWith(
          (Ref ref) async =>
              BackupService(eventStore: store, fileService: blocking),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(backupControllerProvider.future);
    final BackupController controller = container.read(
      backupControllerProvider.notifier,
    );

    final Future<BackupExportResult> exportToPath = controller.export(
      savePath: '/fake/x.wptbak',
    );
    await Future<void>.delayed(Duration.zero);
    BackupState state = container.read(backupControllerProvider).value!;
    expect(state.busy, isTrue);
    expect(state.waitingForExportPicker, isFalse);
    expect(state.waitingForImportPicker, isFalse);
    blocking.saveToPath.complete('/fake/x.wptbak');
    final BackupExportResult exported = await exportToPath;
    expect(exported.filePath, '/fake/x.wptbak');
    state = container.read(backupControllerProvider).value!;
    expect(state.busy, isFalse);
    expect(state.lastExport, same(exported));
    expect(state.waitingForExportPicker, isFalse);

    final Future<ImportReport> importFromPath = controller.importBackup(
      filePath: '/fake/x.json',
    );
    await Future<void>.delayed(Duration.zero);
    state = container.read(backupControllerProvider).value!;
    expect(state.busy, isTrue);
    expect(state.waitingForImportPicker, isFalse);
    expect(state.waitingForExportPicker, isFalse);
    blocking.read.complete('not-json');
    await expectLater(importFromPath, throwsA(isA<BackupException>()));
    state = container.read(backupControllerProvider).value!;
    expect(state.busy, isFalse);
    expect(state.waitingForImportPicker, isFalse);

    final Future<BackupExportResult> exportDialog = controller.export();
    await Future<void>.delayed(Duration.zero);
    state = container.read(backupControllerProvider).value!;
    expect(state.busy, isTrue);
    expect(state.waitingForExportPicker, isTrue);
    expect(state.waitingForImportPicker, isFalse);
    blocking.save.complete('/fake/system.wptbak');
    final BackupExportResult dialogExported = await exportDialog;
    expect(dialogExported.filePath, '/fake/system.wptbak');
    state = container.read(backupControllerProvider).value!;
    expect(state.busy, isFalse);
    expect(state.waitingForExportPicker, isFalse);

    final Future<ImportReport> importDialog = controller.importBackup();
    await Future<void>.delayed(Duration.zero);
    state = container.read(backupControllerProvider).value!;
    expect(state.busy, isTrue);
    expect(state.waitingForImportPicker, isTrue);
    expect(state.waitingForExportPicker, isFalse);
    blocking.pick.complete(null);
    await expectLater(importDialog, throwsA(isA<BackupException>()));
    state = container.read(backupControllerProvider).value!;
    expect(state.busy, isFalse);
    expect(state.waitingForImportPicker, isFalse);
  });

  test('等待系统文件对话框标志按导出/导入分别置位与清除，取消后置 PickerRecover', () async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final fileService = _BlockingBackupFileService();
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        backupServiceProvider.overrideWith(
          (Ref ref) async =>
              BackupService(eventStore: store, fileService: fileService),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(backupControllerProvider.future);
    final BackupController controller = container.read(
      backupControllerProvider.notifier,
    );

    final Future<BackupExportResult> exportFuture = controller.export();
    await Future<void>.delayed(Duration.zero);
    BackupState state = container.read(backupControllerProvider).value!;
    expect(state.busy, isTrue);
    expect(state.waitingForExportPicker, isTrue);
    expect(state.waitingForImportPicker, isFalse);
    fileService.save.complete('/fake/backup.json');
    await exportFuture;
    state = container.read(backupControllerProvider).value!;
    expect(state.waitingForExportPicker, isFalse);
    expect(state.waitingForImportPicker, isFalse);

    final Future<ImportReport> importFuture = controller.importBackup();
    await Future<void>.delayed(Duration.zero);
    state = container.read(backupControllerProvider).value!;
    expect(state.waitingForImportPicker, isTrue);
    expect(state.waitingForExportPicker, isFalse);
    fileService.pick.completeError(const BackupPickerCancelled());
    await expectLater(importFuture, throwsA(isA<BackupPickerCancelled>()));
    state = container.read(backupControllerProvider).value!;
    expect(state.waitingForImportPicker, isFalse);
    expect(state.pickerRecover?.operation, BackupPickerOperation.import);
    expect(state.pickerRecover?.message, isNotEmpty);

    controller.dismissPickerRecover();
    state = container.read(backupControllerProvider).value!;
    expect(state.pickerRecover, isNull);
  });

  test('系统文件对话框超时会自动退出等待态且不置 PickerRecover', () async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final fileService = _BlockingBackupFileService();
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        backupServiceProvider.overrideWith(
          (Ref ref) async =>
              BackupService(eventStore: store, fileService: fileService),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(backupControllerProvider.future);

    final exportFuture = container
        .read(backupControllerProvider.notifier)
        .export();
    await Future<void>.delayed(Duration.zero);
    fileService.save.completeError(
      const SystemFilePickerTimeout('系统保存对话框等待超时'),
    );
    await expectLater(exportFuture, throwsA(isA<SystemFilePickerTimeout>()));
    final BackupState state = container.read(backupControllerProvider).value!;
    expect(state.busy, isFalse);
    expect(state.waitingForExportPicker, isFalse);
    expect(state.pickerRecover, isNull);
  });

  test('SystemBackupFileService.filePickerTimeout 默认 30 秒', () {
    expect(
      SystemBackupFileService().filePickerTimeout,
      const Duration(seconds: 30),
    );
  });

  test('BackupController 生产默认 pickerWaitTimeout 为 30 秒', () {
    expect(BackupController().pickerWaitTimeout, const Duration(seconds: 30));
  });

  test('系统文件对话框等待超过 pickerWaitTimeout 自动以超时结束并复位等待态', () async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final fileService = _BlockingBackupFileService();
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        backupServiceProvider.overrideWith(
          (Ref ref) async =>
              BackupService(eventStore: store, fileService: fileService),
        ),
        backupControllerProvider.overrideWith(
          () => BackupController(
            pickerWaitTimeout: const Duration(milliseconds: 20),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(backupControllerProvider.future);
    final BackupController controller = container.read(
      backupControllerProvider.notifier,
    );

    await expectLater(
      controller.export(),
      throwsA(
        isA<SystemFilePickerTimeout>().having(
          (SystemFilePickerTimeout error) => error.message,
          'message',
          '系统文件对话框等待超时',
        ),
      ),
    );
    final BackupState state = container.read(backupControllerProvider).value!;
    expect(state.busy, isFalse);
    expect(state.waitingForExportPicker, isFalse);
    expect(state.waitingForImportPicker, isFalse);
    expect(state.pickerRecover, isNull);
  });

  test('应用内路径操作不启动 picker 等待计时，不会被超时误伤', () async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final fileService = _BlockingBackupFileService();
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        backupServiceProvider.overrideWith(
          (Ref ref) async =>
              BackupService(eventStore: store, fileService: fileService),
        ),
        backupControllerProvider.overrideWith(
          () => BackupController(
            pickerWaitTimeout: const Duration(milliseconds: 20),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(backupControllerProvider.future);
    final BackupController controller = container.read(
      backupControllerProvider.notifier,
    );

    final Future<BackupExportResult> exportFuture = controller.export(
      savePath: '/fake/internal.wptbak',
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(
      container.read(backupControllerProvider).value!.busy,
      isTrue,
      reason: '应用内路径操作不应被 picker 兜底计时误判为超时',
    );
    fileService.saveToPath.complete('/fake/internal.wptbak');
    final BackupExportResult result = await exportFuture;
    expect(result.filePath, '/fake/internal.wptbak');
    final BackupState state = container.read(backupControllerProvider).value!;
    expect(state.busy, isFalse);
    expect(state.lastExport, same(result));
  });
}
