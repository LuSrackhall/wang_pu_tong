import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/settings/data/store_host_discovery_service.dart';

import '../pairing/pairing_test_support.dart';

void main() {
  test('仅输出角色为店主机的发现结果', () async {
    final FakePeerDiscoveryService delegate = FakePeerDiscoveryService();
    addTearDown(delegate.dispose);
    final StoreHostDiscoveryService service = StoreHostDiscoveryService(
      delegate: delegate,
    );
    final List<DiscoveredPeer> hosts = <DiscoveredPeer>[];
    final subscription = service.hosts.listen(hosts.add);
    addTearDown(subscription.cancel);

    delegate.emit(
      DiscoveredPeer(
        deviceId: 'terminal-1',
        displayName: '收银终端',
        storeId: 'store-1',
        addresses: const <String>['192.168.1.10:8765'],
        source: PeerDiscoverySource.beacon,
        lastSeenAt: DateTime.utc(2026, 12, 13),
      ),
    );
    delegate.emit(
      DiscoveredPeer(
        deviceId: 'host-1',
        displayName: '店主机',
        storeId: 'store-1',
        addresses: const <String>['192.168.1.20:8765'],
        source: PeerDiscoverySource.beacon,
        lastSeenAt: DateTime.utc(2026, 12, 13),
        role: StoreRole.storeHost,
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(hosts.map((DiscoveredPeer peer) => peer.deviceId), <String>[
      'host-1',
    ]);
  });

  test('启动时按给定角色广播本机', () async {
    final FakePeerDiscoveryService delegate = FakePeerDiscoveryService();
    addTearDown(delegate.dispose);
    final StoreHostDiscoveryService service = StoreHostDiscoveryService(
      delegate: delegate,
    );
    final DeviceIdentity identity = await DeviceIdentity.create(
      deviceId: 'device-a',
      displayName: '本机',
    );

    await service.start(
      identity: identity,
      storeId: 'store-1',
      addresses: const <String>['192.168.1.10:8765'],
      role: StoreRole.storeHost,
    );

    expect(delegate.started, isTrue);
    expect(delegate.lastRole, StoreRole.storeHost);
  });
}
