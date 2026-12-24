import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/backup/application/host_recovery_controller.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';
import 'package:pos_app/features/backup/data/host_recovery_service.dart';
import 'package:pos_app/features/settings/application/store_role_controller.dart';
import 'package:pos_app/features/settings/data/store_config_repository.dart';

import '../settings/store_role_test_support.dart';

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

Map<String, Object?> _movementPayload(int index) => <String, Object?>{
  'movement_id': 'movement-$index',
  'stock_unit_id': 'product-1',
  'direction': 'in',
  'qty': index + 1,
  'reason': 'test',
  'reference': 'ref-$index',
};

Map<String, Object?> _productPayload() => <String, Object?>{
  'product_id': 'product-1',
  'barcode': 'SKU-1',
  'stock_unit_id': 'stock-unit-1',
  'name': '可乐',
  'category': '饮料',
  'unit': '瓶',
  'price_cents': 350,
  'operator_id': 'operator-1',
};

StoreConfig _storeHostConfig() => StoreConfig(
  storeId: 'store-1',
  deviceId: 'device-old-host',
  topology: StoreTopology.hub,
  role: StoreRole.storeHost,
);

Future<String> _exportSourceBackup(
  _FakeBackupFileService fileService, {
  int movementCount = 2,
}) async {
  final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
  addTearDown(sourceStore.database.dispose);
  sourceStore.setMeta('store_id', 'store-1');
  sourceStore.setMeta('device_id', 'device-old-host');
  sourceStore.appendNew(
    storeId: 'store-1',
    deviceId: 'device-old-host',
    type: 'stock.unit.created',
    payload: _productPayload(),
  );
  for (var index = 0; index < movementCount; index++) {
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-old-host',
      type: 'stock.moved',
      payload: _movementPayload(index),
    );
  }
  final exported = await HostRecoveryService(
    eventStore: sourceStore,
    fileService: fileService,
    storeConfigLoader: () async => _storeHostConfig(),
  ).exportHostBackup();
  return exported.filePath;
}

Future<String> _exportRangeBackup(_FakeBackupFileService fileService) async {
  final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
  addTearDown(sourceStore.database.dispose);
  sourceStore.setMeta('store_id', 'store-1');
  sourceStore.setMeta('device_id', 'device-old-host');
  for (var index = 0; index < 2; index++) {
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-old-host',
      type: 'stock.moved',
      payload: _movementPayload(index),
      now: DateTime.utc(2026, 5, 1 + index),
    );
  }
  final exported = await BackupService(
    eventStore: sourceStore,
    fileService: fileService,
  ).export(from: DateTime.utc(2026, 5, 1), to: DateTime.utc(2026, 5, 31));
  return exported.filePath;
}

void main() {
  test('店主机全量导出→空设备恢复：账本一致、报告完整并接管店主机', () async {
    final fileService = _FakeBackupFileService();
    final backupPath = await _exportSourceBackup(fileService);
    expect(backupPath, contains('wang_pu_tong_host_backup_'));

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('device_id', 'device-new-host');

    var promoted = 0;
    final service = HostRecoveryService(
      eventStore: targetStore,
      fileService: fileService,
      promoteToStoreHost: () async => promoted++,
      clock: () => DateTime.utc(2026, 6, 2, 9),
    );
    fileService.nextImportPath = backupPath;

    final report = await service.restoreFromFile();

    expect(report.complete, isTrue);
    expect(report.verified, isTrue);
    expect(report.becameStoreHost, isTrue);
    expect(report.isFullBackup, isTrue);
    expect(report.rangeFrom, isNull);
    expect(report.rangeTo, isNull);
    expect(report.storeId, 'store-1');
    expect(report.sourceDeviceId, 'device-old-host');
    expect(report.backupEvents, 3);
    expect(report.ledgerEvents, 3);
    expect(report.matchedEvents, 3);
    expect(report.importedEvents, 3);
    expect(report.importReport.duplicateEvents, 0);
    expect(report.importReport.conflictEvents, 0);
    expect(report.importReport.rejectedEvents, 0);
    expect(report.verification.storeIdVerified, isTrue);
    expect(report.verification.vectorVerified, isTrue);
    expect(promoted, 1);
    expect(targetStore.meta('store_id'), 'store-1');
    expect(targetStore.count(), 3);
    final Map<String, Object?> recorded =
        jsonDecode(targetStore.meta(HostRecoveryService.lastReportMetaKey)!)
            as Map<String, Object?>;
    expect(recorded['complete'], isTrue);
    expect(recorded['became_store_host'], isTrue);
  });

  test('重复恢复同一备份幂等：全部按重复计数且校验仍通过', () async {
    final fileService = _FakeBackupFileService();
    final backupPath = await _exportSourceBackup(fileService);

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('device_id', 'device-new-host');

    final service = HostRecoveryService(
      eventStore: targetStore,
      fileService: fileService,
      allowNonEmptyRestore: true,
    );
    fileService.nextImportPath = backupPath;
    await service.restoreFromFile();
    final second = await service.restoreFromFile();

    expect(second.complete, isTrue);
    expect(second.importedEvents, 0);
    expect(second.importReport.duplicateEvents, 3);
    expect(targetStore.count(), 3);
  });

  test('损坏的备份文件在导入前被拒绝且目标账本不变', () async {
    final fileService = _FakeBackupFileService();
    final backupPath = await _exportSourceBackup(fileService);
    final Map<String, Object?> tampered =
        jsonDecode(fileService.files[backupPath]!) as Map<String, Object?>;
    final List<Object?> events = tampered['events']! as List<Object?>;
    final Map<String, Object?> first = Map<String, Object?>.from(
      events.first! as Map,
    );
    first['payload'] = <String, Object?>{..._productPayload(), 'name': '篡改'};
    events[0] = first;
    fileService.files['/fake/tampered.json'] = jsonEncode(tampered);

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('device_id', 'device-new-host');

    var promoted = 0;
    final service = HostRecoveryService(
      eventStore: targetStore,
      fileService: fileService,
      promoteToStoreHost: () async => promoted++,
    );
    fileService.nextImportPath = '/fake/tampered.json';

    await expectLater(
      service.restoreFromFile(),
      throwsA(
        predicate<HostRecoveryException>(
          (HostRecoveryException error) =>
              error.message.contains('校验失败') &&
              error.message.contains('content hash'),
        ),
      ),
    );
    expect(promoted, 0);
    expect(targetStore.count(), 0);
    expect(targetStore.meta('store_id'), isNull);
  });

  test('非空账本拒绝恢复且不切换店主机', () async {
    final fileService = _FakeBackupFileService();
    final backupPath = await _exportSourceBackup(fileService);

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('store_id', BackupService.placeholderStoreId);
    targetStore.setMeta('device_id', 'device-new-host');
    targetStore.appendNew(
      storeId: BackupService.placeholderStoreId,
      deviceId: 'device-new-host',
      type: 'stock.unit.created',
      payload: _productPayload(),
    );

    var promoted = 0;
    final service = HostRecoveryService(
      eventStore: targetStore,
      fileService: fileService,
      promoteToStoreHost: () async => promoted++,
    );
    fileService.nextImportPath = backupPath;

    await expectLater(
      service.restoreFromFile(),
      throwsA(
        predicate<HostRecoveryException>(
          (HostRecoveryException error) =>
              error.message == '换机恢复只能在店铺数据为空的新设备上执行',
        ),
      ),
    );
    expect(promoted, 0);
    expect(targetStore.count(), 1);
    expect(targetStore.meta('store_id'), BackupService.placeholderStoreId);
  });

  test('非店主机导出换机备份被拒绝且不写文件', () async {
    final fileService = _FakeBackupFileService();
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _productPayload(),
    );

    final service = HostRecoveryService(
      eventStore: store,
      fileService: fileService,
      storeConfigLoader: () async =>
          StoreConfig.initial(storeId: 'store-1', deviceId: 'device-a'),
    );

    await expectLater(
      service.exportHostBackup(),
      throwsA(
        predicate<HostRecoveryException>(
          (HostRecoveryException error) => error.message == '只有主收银机可以导出换机备份',
        ),
      ),
    );
    expect(fileService.files, isEmpty);
  });

  test('按时间范围导出的包不能作为换机恢复包且账本不变', () async {
    final fileService = _FakeBackupFileService();
    final rangePath = await _exportRangeBackup(fileService);

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('device_id', 'device-new-host');

    var promoted = 0;
    final service = HostRecoveryService(
      eventStore: targetStore,
      fileService: fileService,
      promoteToStoreHost: () async => promoted++,
    );
    fileService.nextImportPath = rangePath;

    await expectLater(
      service.restoreFromFile(),
      throwsA(
        predicate<HostRecoveryException>(
          (HostRecoveryException error) =>
              error.message == '审计导出（不可恢复）的包仅用于审计，不能作为换机恢复包',
        ),
      ),
    );
    expect(promoted, 0);
    expect(targetStore.count(), 0);
    expect(targetStore.meta('store_id'), isNull);
    expect(targetStore.meta(HostRecoveryService.lastReportMetaKey), isNull);
  });

  test('恢复成功后店铺配置切换为店主机并保存新店铺身份', () async {
    final fileService = _FakeBackupFileService();
    final backupPath = await _exportSourceBackup(fileService);

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('device_id', 'device-new-host');

    final configLocalStore = InMemoryStoreConfigLocalStore();
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => targetStore),
        backupFileServiceProvider.overrideWithValue(fileService),
        storeConfigLocalStoreProvider.overrideWithValue(configLocalStore),
      ],
    );
    addTearDown(container.dispose);
    fileService.nextImportPath = backupPath;

    final HostRecoveryReport report = await container
        .read(hostRecoveryControllerProvider.notifier)
        .restoreFromFile();

    expect(report.becameStoreHost, isTrue);
    final StoreConfigRepository repository = await container.read(
      storeConfigRepositoryProvider.future,
    );
    final StoreConfig config = await repository.load();
    expect(config.storeId, 'store-1');
    expect(config.deviceId, 'device-new-host');
    expect(config.topology, StoreTopology.hub);
    expect(config.role, StoreRole.storeHost);
    expect(config.isStoreHost, isTrue);
  });

  test('店主机加密备份：缺口令被拒绝，正确口令可恢复', () async {
    final fileService = _FakeBackupFileService();
    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.database.dispose);
    sourceStore.setMeta('store_id', 'store-1');
    sourceStore.setMeta('device_id', 'device-old-host');
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-old-host',
      type: 'stock.unit.created',
      payload: _productPayload(),
    );
    final exported = await HostRecoveryService(
      eventStore: sourceStore,
      fileService: fileService,
      storeConfigLoader: () async => _storeHostConfig(),
    ).exportHostBackup(passphrase: 'host-pass-1');

    expect(exported.encrypted, isTrue);
    expect(
      isEncryptedBackupContent(fileService.files[exported.filePath]!),
      isTrue,
    );

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('device_id', 'device-new-host');
    final service = HostRecoveryService(
      eventStore: targetStore,
      fileService: fileService,
    );
    fileService.nextImportPath = exported.filePath;

    await expectLater(
      service.restoreFromFile(),
      throwsA(
        predicate<HostRecoveryException>(
          (HostRecoveryException error) => error.message.contains('已加密'),
        ),
      ),
    );
    final report = await service.restoreFromFile(passphrase: 'host-pass-1');
    expect(report.complete, isTrue);
    expect(targetStore.count(), 1);
  });
}
