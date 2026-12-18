// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/pairing/application/pairing_controller.dart';
import 'package:pos_app/features/pairing/data/pairing_repository.dart';
import 'package:pos_app/features/pairing/pairing_page.dart';

import 'pairing_test_support.dart';

void main() {
  late InMemoryPairingLocalStore localStore;
  late FakePeerDiscoveryService discovery;
  late PairingRepository repository;

  setUp(() {
    localStore = InMemoryPairingLocalStore();
    discovery = FakePeerDiscoveryService();
    repository = PairingRepository(
      localStore: localStore,
      storeId: 'store-1',
      ledgerDeviceId: 'ledger-device',
      defaultDisplayName: '测试设备',
    );
  });

  tearDown(() async {
    await discovery.dispose();
  });

  Future<PairingInvite> peerInvite() async {
    final DeviceIdentity identity = await DeviceIdentity.create(
      deviceId: 'peer-device',
      displayName: '收银副机',
    );
    return PairingInvite.createSigned(
      identity: identity,
      storeId: 'store-1',
      addresses: const <String>['192.168.1.20:8765'],
    );
  }

  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pairingRepositoryProvider.overrideWith((Ref ref) async => repository),
          peerDiscoveryServiceProvider.overrideWithValue(discovery),
          localAddressesProvider.overrideWith(
            (Ref ref) async => <String>['192.168.1.10:8765'],
          ),
        ],
        child: const MaterialApp(home: PairingPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('配对页展示本机身份与配对二维码', (WidgetTester tester) async {
    await pumpPage(tester);

    expect(find.text('设备配对'), findsOneWidget);
    expect(find.text('测试设备'), findsOneWidget);
    expect(find.text('我的配对二维码'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('pairing-qr')), findsOneWidget);
    expect(find.text('尚未配对任何设备'), findsOneWidget);
    expect(find.text('暂未发现其他设备，请确认两台设备在同一局域网'), findsOneWidget);
  });

  testWidgets('输入配对码完成配对并可解除', (WidgetTester tester) async {
    await pumpPage(tester);
    final PairingInvite invite = await peerInvite();

    await tester.tap(find.byKey(const ValueKey<String>('pairing-enter-code')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('pairing-code-input')),
      invite.encode(),
    );
    await tester.tap(find.byKey(const ValueKey<String>('pairing-code-submit')));
    await tester.pumpAndSettle();

    expect(find.text('已与 收银副机 配对'), findsOneWidget);
    expect(find.text('收银副机'), findsWidgets);
    expect(find.text('尚未配对任何设备'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('pairing-device-peer-device')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('pairing-unpair-peer-device')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('pairing-unpair-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.text('尚未配对任何设备'), findsOneWidget);
  });

  testWidgets('无效配对码显示错误提示', (WidgetTester tester) async {
    await pumpPage(tester);

    await tester.tap(find.byKey(const ValueKey<String>('pairing-enter-code')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('pairing-code-input')),
      'not-a-code',
    );
    await tester.tap(find.byKey(const ValueKey<String>('pairing-code-submit')));
    await tester.pumpAndSettle();

    expect(find.text('不是有效的旺铺通配对码'), findsOneWidget);
  });

  testWidgets('展示局域网发现的设备并标记配对状态', (WidgetTester tester) async {
    await pumpPage(tester);
    discovery.emit(
      DiscoveredPeer(
        deviceId: 'peer-device',
        displayName: '收银副机',
        storeId: 'store-1',
        addresses: const <String>['192.168.1.20:8765'],
        source: PeerDiscoverySource.beacon,
        lastSeenAt: DateTime.utc(2026, 12, 13, 3, 0, 0),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('pairing-discovered-peer-device')),
      findsOneWidget,
    );
    expect(find.text('未配对'), findsOneWidget);
  });
}
