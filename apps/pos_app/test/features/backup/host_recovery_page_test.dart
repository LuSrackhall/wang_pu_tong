import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/backup/application/host_recovery_controller.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';
import 'package:pos_app/features/backup/data/host_recovery_service.dart';
import 'package:pos_app/features/backup/host_recovery_page.dart';
import 'package:pos_app/features/pairing/application/pairing_controller.dart';
import 'package:pos_app/features/pairing/data/pairing_repository.dart';
import 'package:pos_app/features/settings/application/store_role_controller.dart';
import 'package:pos_app/features/settings/data/store_host_discovery_service.dart';

import '../pairing/pairing_test_support.dart';
import '../settings/store_role_test_support.dart';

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
  int pickImportFileCalls = 0;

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
  Future<String?> pickImportFile() async {
    pickImportFileCalls++;
    return nextImportPath;
  }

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
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('host-recovery-ledger-state')),
          )
          .data,
      contains('当前账本非空'),
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('host-recovery-restore')),
          )
          .onPressed,
      isNull,
    );
    expect(
      find.byKey(
        const ValueKey<String>('host-recovery-restore-disabled-reason'),
      ),
      findsOneWidget,
    );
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

  testWidgets('非空账本进入页面：状态提示可见、host-recovery-restore 不可点及原因', (
    WidgetTester tester,
  ) async {
    final fileService = _FakeBackupFileService();
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: <String, Object?>{
        'movement_id': 'movement-0',
        'stock_unit_id': 'product-1',
        'direction': 'in',
        'qty': 1,
        'reason': 'test',
        'reference': 'ref-0',
      },
    );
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

    final Text ledgerState = tester.widget<Text>(
      find.byKey(const ValueKey<String>('host-recovery-ledger-state')),
    );
    expect(ledgerState.data, contains('当前账本非空'));
    final FilledButton restoreButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('host-recovery-restore')),
    );
    expect(restoreButton.onPressed, isNull);
    final Text disabledReason = tester.widget<Text>(
      find.byKey(
        const ValueKey<String>('host-recovery-restore-disabled-reason'),
      ),
    );
    expect(disabledReason.data, contains('当前账本非空，不符合换机恢复条件'));
    expect(disabledReason.data, contains('换机恢复只能在空账本的新设备上执行'));
    expect(fileService.pickImportFileCalls, 0);
    expect(
      find.byKey(const ValueKey<String>('host-recovery-error')),
      findsNothing,
    );
  });

  testWidgets('空账本：状态提示为符合恢复条件且按钮可点', (WidgetTester tester) async {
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

    final Text ledgerState = tester.widget<Text>(
      find.byKey(const ValueKey<String>('host-recovery-ledger-state')),
    );
    expect(ledgerState.data, contains('当前账本为空'));
    expect(ledgerState.data, contains('符合换机恢复条件'));
    final FilledButton restoreButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('host-recovery-restore')),
    );
    expect(restoreButton.onPressed, isNotNull);
    expect(
      find.byKey(
        const ValueKey<String>('host-recovery-restore-disabled-reason'),
      ),
      findsNothing,
    );
  });

  testWidgets('账本状态加载中：显示正在检查当前账本状态…且恢复按钮禁用', (WidgetTester tester) async {
    final fileService = _FakeBackupFileService();
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    final service = HostRecoveryService(
      eventStore: store,
      fileService: fileService,
      storeConfigLoader: () async => _terminalConfig(),
    );
    final Completer<HostRecoveryService> serviceCompleter =
        Completer<HostRecoveryService>();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hostRecoveryServiceProvider.overrideWith(
            (Ref ref) => serviceCompleter.future,
          ),
          hostRecoveryStoreConfigProvider.overrideWith(
            (Ref ref) async => _terminalConfig(),
          ),
        ],
        child: const MaterialApp(home: HostRecoveryPage()),
      ),
    );
    await tester.pump();

    final Text ledgerState = tester.widget<Text>(
      find.byKey(const ValueKey<String>('host-recovery-ledger-state')),
    );
    expect(ledgerState.data, '正在检查当前账本状态…');
    final FilledButton restoreButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('host-recovery-restore')),
    );
    expect(restoreButton.onPressed, isNull);

    serviceCompleter.complete(service);
    await tester.pumpAndSettle();
  });

  testWidgets('账本状态读取失败：显示可读禁用原因且恢复按钮禁用', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hostRecoveryServiceProvider.overrideWith(
            (Ref ref) async => throw StateError('账本状态读取失败'),
          ),
          hostRecoveryStoreConfigProvider.overrideWith(
            (Ref ref) async => _terminalConfig(),
          ),
        ],
        child: const MaterialApp(home: HostRecoveryPage()),
      ),
    );
    await tester.pumpAndSettle();

    final Text ledgerState = tester.widget<Text>(
      find.byKey(const ValueKey<String>('host-recovery-ledger-state')),
    );
    expect(ledgerState.data, '正在检查当前账本状态…');
    final FilledButton restoreButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('host-recovery-restore')),
    );
    expect(restoreButton.onPressed, isNull);
    expect(
      find.byKey(
        const ValueKey<String>('host-recovery-restore-disabled-reason'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('无法读取当前账本状态'), findsOneWidget);
  });

  testWidgets('设为店主机后返回店主机备份页导出可点（不手工 invalidate）', (
    WidgetTester tester,
  ) async {
    final SqliteEventStore store = SqliteEventStore(
      openInMemoryLedgerDatabase(),
    );
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final InMemoryStoreConfigLocalStore configLocalStore =
        InMemoryStoreConfigLocalStore();
    final PairingRepository pairingRepository = PairingRepository(
      localStore: InMemoryPairingLocalStore(),
      storeId: 'store-1',
      ledgerDeviceId: 'device-a',
      defaultDisplayName: '测试设备',
    );
    final FakePeerDiscoveryService discovery = FakePeerDiscoveryService();
    addTearDown(discovery.dispose);
    final FakeStoreHostPresenceServer presenceServer =
        FakeStoreHostPresenceServer();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          storeConfigLocalStoreProvider.overrideWithValue(configLocalStore),
          pairingRepositoryProvider.overrideWith(
            (Ref ref) async => pairingRepository,
          ),
          localAddressesProvider.overrideWith(
            (Ref ref) async => <String>['192.168.1.10:8765'],
          ),
          storeHostDiscoveryServiceProvider.overrideWithValue(
            StoreHostDiscoveryService(delegate: discovery),
          ),
          storeHostPresenceServerProvider.overrideWithValue(presenceServer),
        ],
        child: const MaterialApp(home: HostRecoveryPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(
        const ValueKey<String>('host-recovery-export-disabled-reason'),
      ),
      findsOneWidget,
    );
    final FilledButton disabledExportButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('host-recovery-export')),
    );
    expect(disabledExportButton.onPressed, isNull);

    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byType(HostRecoveryPage)),
      listen: false,
    );
    final NavigatorState navigator = tester.state<NavigatorState>(
      find.byType(Navigator),
    );
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Center(child: Text('店主机角色'))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await container.read(storeRoleControllerProvider.future);
    await container
        .read(storeRoleControllerProvider.notifier)
        .becomeStoreHost();
    await tester.pumpAndSettle();

    navigator.pop();
    await tester.pumpAndSettle();

    expect(
      find.byKey(
        const ValueKey<String>('host-recovery-export-disabled-reason'),
      ),
      findsNothing,
    );
    final FilledButton exportButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('host-recovery-export')),
    );
    expect(exportButton.onPressed, isNotNull);
  });
}
