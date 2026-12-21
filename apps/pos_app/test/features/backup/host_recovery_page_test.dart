// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/backup/application/host_recovery_controller.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';
import 'package:pos_app/features/backup/data/host_recovery_service.dart';
import 'package:pos_app/features/backup/host_recovery_page.dart';

StoreConfig _storeHostConfig({String deviceId = 'device-old-host'}) =>
    StoreConfig(
      storeId: 'store-1',
      deviceId: deviceId,
      topology: StoreTopology.hub,
      role: StoreRole.storeHost,
    );

StoreConfig _terminalConfig({String deviceId = 'device-a'}) =>
    StoreConfig.initial(storeId: 'store-1', deviceId: deviceId);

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

void main() {
  testWidgets('店主机备份页：导出、恢复报告与接管提示渲染', (WidgetTester tester) async {
    final fileService = _FakeBackupFileService();
    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.database.dispose);
    sourceStore.setMeta('store_id', 'store-1');
    sourceStore.setMeta('device_id', 'device-old-host');
    for (var index = 0; index < 2; index++) {
      sourceStore.appendNew(
        storeId: 'store-1',
        deviceId: 'device-old-host',
        type: 'stock.moved',
        payload: <String, Object?>{
          'movement_id': 'movement-$index',
          'stock_unit_id': 'product-1',
          'direction': 'in',
          'qty': index + 1,
          'reason': 'test',
          'reference': 'ref-$index',
        },
      );
    }
    final sourceService = HostRecoveryService(
      eventStore: sourceStore,
      fileService: fileService,
      storeConfigLoader: () async => _storeHostConfig(),
    );
    final BackupExportResult exported = await sourceService.exportHostBackup();

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('device_id', 'device-new-host');
    final targetService = HostRecoveryService(
      eventStore: targetStore,
      fileService: fileService,
      promoteToStoreHost: () async {},
    );
    fileService.nextImportPath = exported.filePath;

    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey<String>('source-scope'),
        overrides: [
          hostRecoveryServiceProvider.overrideWith(
            (Ref ref) async => sourceService,
          ),
          hostRecoveryStoreConfigProvider.overrideWith(
            (Ref ref) async => _storeHostConfig(),
          ),
        ],
        child: const MaterialApp(home: HostRecoveryPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('店主机备份与换机恢复'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('host-recovery-export')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'host-pass-1',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('host-recovery-export-result')),
      findsOneWidget,
    );
    expect(find.textContaining('已导出 2 条事件'), findsOneWidget);
    fileService.nextImportPath = fileService.files.keys.last;

    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey<String>('target-scope'),
        overrides: [
          hostRecoveryServiceProvider.overrideWith(
            (Ref ref) async => targetService,
          ),
          hostRecoveryStoreConfigProvider.overrideWith(
            (Ref ref) async => _terminalConfig(deviceId: 'device-new-host'),
          ),
        ],
        child: const MaterialApp(home: HostRecoveryPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('host-recovery-restore')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'host-pass-1',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('host-recovery-report')),
      findsOneWidget,
    );
    expect(find.textContaining('校验：内容一致 2/2'), findsOneWidget);
    expect(find.textContaining('备份类型：全量备份'), findsOneWidget);
    expect(find.textContaining('店铺 ID 一致'), findsOneWidget);
    expect(find.textContaining('版本向量 完整'), findsOneWidget);
    expect(find.textContaining('导入：新增 2'), findsOneWidget);
    expect(find.textContaining('本机已切换为店主机并开始广播'), findsOneWidget);
  });

  testWidgets('非店主机禁用导出并显示原因', (WidgetTester tester) async {
    final fileService = _FakeBackupFileService();
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final service = HostRecoveryService(
      eventStore: store,
      fileService: fileService,
      storeConfigLoader: () async => _terminalConfig(),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hostRecoveryServiceProvider.overrideWith((Ref ref) async => service),
          hostRecoveryStoreConfigProvider.overrideWith(
            (Ref ref) async => _terminalConfig(),
          ),
        ],
        child: const MaterialApp(home: HostRecoveryPage()),
      ),
    );
    await tester.pumpAndSettle();

    final FilledButton exportButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('host-recovery-export')),
    );
    expect(exportButton.onPressed, isNull);
    expect(
      find.byKey(
        const ValueKey<String>('host-recovery-export-disabled-reason'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('仅店主机可以导出换机备份'), findsOneWidget);
    expect(find.textContaining('换机恢复只能在空账本的新设备上执行'), findsOneWidget);
  });
}
