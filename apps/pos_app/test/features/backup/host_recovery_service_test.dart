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

Map<String, Object?> _productPayload() => <String, Object?>{
  'product_id': 'product-1',
  'sku': 'SKU-1',
  'name': '可乐',
  'category': '饮料',
  'unit': '瓶',
  'initial_price': 3.5,
};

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
    type: 'product.created',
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
  ).exportHostBackup();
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

  test('非空其他店铺账本拒绝恢复且不切换店主机', () async {
    final fileService = _FakeBackupFileService();
    final backupPath = await _exportSourceBackup(fileService);

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('store_id', BackupService.placeholderStoreId);
    targetStore.setMeta('device_id', 'device-new-host');
    targetStore.appendNew(
      storeId: BackupService.placeholderStoreId,
      deviceId: 'device-new-host',
      type: 'product.created',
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
              error.message.contains('无法直接恢复') || error.message.contains('已有'),
        ),
      ),
    );
    expect(promoted, 0);
    expect(targetStore.count(), 1);
    expect(targetStore.meta('store_id'), BackupService.placeholderStoreId);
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
}
