// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/pairing/application/pairing_controller.dart';
import 'package:pos_app/features/pairing/data/pairing_repository.dart';
import 'package:pos_app/features/settings/application/store_role_controller.dart';
import 'package:pos_app/features/settings/data/store_config_repository.dart';
import 'package:pos_app/features/settings/data/store_host_discovery_service.dart';
import 'package:pos_app/features/settings/hub_role_page.dart';

import '../pairing/pairing_test_support.dart';
import 'store_role_test_support.dart';

void main() {
  late InMemoryStoreConfigLocalStore configLocalStore;
  late StoreConfigRepository configRepository;
  late FakePeerDiscoveryService discovery;
  late FakeStoreHubReachabilityProbe probe;
  late FakeStoreHostPresenceServer presenceServer;
  late PairingRepository pairingRepository;

  setUp(() {
    configLocalStore = InMemoryStoreConfigLocalStore();
    configRepository = StoreConfigRepository(
      localStore: configLocalStore,
      storeId: 'store-1',
      deviceId: 'device-local',
    );
    discovery = FakePeerDiscoveryService();
    probe = FakeStoreHubReachabilityProbe();
    presenceServer = FakeStoreHostPresenceServer();
    pairingRepository = PairingRepository(
      localStore: InMemoryPairingLocalStore(),
      storeId: 'store-1',
      ledgerDeviceId: 'device-local',
      defaultDisplayName: '测试设备',
    );
  });

  tearDown(() async {
    await discovery.dispose();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storeConfigRepositoryProvider.overrideWith(
            (Ref ref) async => configRepository,
          ),
          pairingRepositoryProvider.overrideWith(
            (Ref ref) async => pairingRepository,
          ),
          localAddressesProvider.overrideWith(
            (Ref ref) async => <String>['192.168.1.10:8765'],
          ),
          storeHostDiscoveryServiceProvider.overrideWithValue(
            StoreHostDiscoveryService(delegate: discovery),
          ),
          storeHubReachabilityProbeProvider.overrideWithValue(probe),
          storeHostPresenceServerProvider.overrideWithValue(presenceServer),
        ],
        child: const MaterialApp(home: HubRolePage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('默认显示单机档终端配置', (WidgetTester tester) async {
    await pumpPage(tester);

    expect(find.text('店主机角色'), findsOneWidget);
    expect(find.text('当前角色：终端'), findsOneWidget);
    expect(find.textContaining('拓扑：单机档'), findsOneWidget);
    expect(find.textContaining('店铺：store-1'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('hub-multi-device-blocked')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey<String>('hub-role-card')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('hub-discovery-card')),
      findsNothing,
    );
  });

  testWidgets('local-store 占位身份禁用多机拓扑并显示原因', (WidgetTester tester) async {
    configRepository = StoreConfigRepository(
      localStore: configLocalStore,
      storeId: 'local-store',
      deviceId: 'device-local',
    );
    pairingRepository = PairingRepository(
      localStore: InMemoryPairingLocalStore(),
      storeId: 'local-store',
      ledgerDeviceId: 'device-local',
      defaultDisplayName: '测试设备',
    );
    await pumpPage(tester);

    expect(
      find.byKey(const ValueKey<String>('hub-multi-device-blocked')),
      findsOneWidget,
    );
    await tester.tap(find.text('同店多机档'));
    await tester.pumpAndSettle();
    expect(find.textContaining('拓扑：单机档'), findsOneWidget);
    expect((await configRepository.load()).topology, StoreTopology.standalone);
  });

  testWidgets('可将本机切换为店主机并持久化角色', (WidgetTester tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('店主机档'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('hub-role-card')), findsOneWidget);
    expect(find.text('当前角色：终端'), findsOneWidget);
    expect(discovery.lastRole, StoreRole.terminal);

    await tester.tap(
      find.byKey(const ValueKey<String>('hub-store-host-switch')),
    );
    await tester.pumpAndSettle();

    expect(find.text('当前角色：店主机'), findsOneWidget);
    expect(find.text('本机已设为店主机'), findsOneWidget);
    expect(discovery.lastRole, StoreRole.storeHost);
    expect(presenceServer.running, isTrue);
    expect(presenceServer.lastConfig?.isStoreHost, isTrue);
    expect(
      find.byKey(const ValueKey<String>('hub-host-broadcast')),
      findsOneWidget,
    );

    final StoreConfig saved = await configRepository.load();
    expect(saved.topology, StoreTopology.hub);
    expect(saved.role, StoreRole.storeHost);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('hub-store-host-switch')),
    );
    await tester.pumpAndSettle();

    expect(find.text('当前角色：终端'), findsOneWidget);
    expect(find.text('本机已切换为终端'), findsOneWidget);
    expect(discovery.lastRole, StoreRole.terminal);
    expect(presenceServer.running, isFalse);
  });

  testWidgets('终端可发现并连接店主机', (WidgetTester tester) async {
    await pumpPage(tester);
    await tester.tap(find.text('店主机档'));
    await tester.pumpAndSettle();

    discovery.emit(
      DiscoveredPeer(
        deviceId: 'device-host',
        displayName: '收银主机',
        storeId: 'store-1',
        addresses: const <String>['192.168.1.20:8765'],
        source: PeerDiscoverySource.beacon,
        lastSeenAt: DateTime.utc(2026, 12, 13, 3, 0, 0),
        publicKey: 'host-public-key',
        role: StoreRole.storeHost,
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('hub-host-device-host')),
      findsOneWidget,
    );
    expect(find.text('收银主机'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('hub-connect-device-host')),
    );
    await tester.pumpAndSettle();

    expect(find.text('已连接店主机：收银主机'), findsWidgets);
    expect(find.byKey(const ValueKey<String>('hub-connected')), findsOneWidget);
    expect(probe.probed, hasLength(1));
    expect(probe.probed.single.deviceId, 'device-host');
    expect(probe.probed.single.publicKey, 'host-public-key');

    final StoreConfig saved = await configRepository.load();
    expect(saved.isHubTerminal, isTrue);
    expect(saved.hub?.deviceId, 'device-host');
    expect(saved.hub?.addresses, <String>['192.168.1.20:8765']);

    await tester.tap(find.byKey(const ValueKey<String>('hub-disconnect')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('hub-connected')), findsNothing);
    expect((await configRepository.load()).hub, isNull);
  });

  testWidgets('手动添加店主机地址可连接', (WidgetTester tester) async {
    await pumpPage(tester);
    await tester.tap(find.text('店主机档'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('hub-manual-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('hub-manual-address')),
      '192.168.1.30:8765',
    );
    await tester.tap(find.byKey(const ValueKey<String>('hub-manual-submit')));
    await tester.pumpAndSettle();

    expect(find.text('已连接店主机：192.168.1.30:8765'), findsWidgets);
    final StoreConfig saved = await configRepository.load();
    expect(saved.hub?.addresses, <String>['192.168.1.30:8765']);
    expect(saved.hub?.deviceId, isNull);
  });

  testWidgets('店主机连接不可达时不保存配置', (WidgetTester tester) async {
    probe.reachable = false;
    await pumpPage(tester);
    await tester.tap(find.text('店主机档'));
    await tester.pumpAndSettle();

    discovery.emit(
      DiscoveredPeer(
        deviceId: 'device-host',
        displayName: '收银主机',
        storeId: 'store-1',
        addresses: const <String>['192.168.1.20:8765'],
        source: PeerDiscoverySource.beacon,
        lastSeenAt: DateTime.utc(2026, 12, 13, 3, 0, 0),
        role: StoreRole.storeHost,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('hub-connect-device-host')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('连接失败'), findsOneWidget);
    final StoreConfig saved = await configRepository.load();
    expect(saved.hub, isNull);
  });
}
