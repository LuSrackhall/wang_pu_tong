// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/pairing/application/pairing_controller.dart';
import 'package:pos_app/features/pairing/data/pairing_repository.dart';
import 'package:pos_app/features/pairing/pairing_scan_page.dart';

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

  void enlargeView(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('扫码成功后完成配对并返回', (WidgetTester tester) async {
    enlargeView(tester);
    final DeviceIdentity peerIdentity = await DeviceIdentity.create(
      deviceId: 'peer-device',
      displayName: '收银副机',
    );
    final PairingInvite invite = await PairingInvite.createSigned(
      identity: peerIdentity,
      storeId: 'store-1',
      addresses: const <String>['192.168.1.20:8765'],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pairingRepositoryProvider.overrideWith((Ref ref) async => repository),
          peerDiscoveryServiceProvider.overrideWithValue(discovery),
          localAddressesProvider.overrideWith(
            (Ref ref) async => <String>['192.168.1.10:8765'],
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: FilledButton(
                  key: const ValueKey<String>('open-scan'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => PairingScanPage(
                        scannerBuilder:
                            (
                              BuildContext context,
                              ValueChanged<String> onCode,
                            ) {
                              return FilledButton(
                                key: const ValueKey<String>('fake-scanner'),
                                onPressed: () => onCode(invite.encode()),
                                child: const Text('模拟扫描'),
                              );
                            },
                      ),
                    ),
                  ),
                  child: const Text('打开扫码页'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-scan')));
    await tester.pumpAndSettle();
    expect(find.text('扫码配对'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('fake-scanner')));
    await tester.pumpAndSettle();

    expect(find.text('已与 收银副机 配对'), findsOneWidget);
    expect(find.text('扫码配对'), findsNothing);
    final PairingConfig persisted = await repository.load();
    expect(persisted.registry.find('peer-device'), isNotNull);
  });

  testWidgets('手工粘贴配对码也可完成配对', (WidgetTester tester) async {
    enlargeView(tester);
    final DeviceIdentity peerIdentity = await DeviceIdentity.create(
      deviceId: 'peer-device',
      displayName: '收银副机',
    );
    final PairingInvite invite = await PairingInvite.createSigned(
      identity: peerIdentity,
      storeId: 'store-1',
      addresses: const <String>[],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pairingRepositoryProvider.overrideWith((Ref ref) async => repository),
          peerDiscoveryServiceProvider.overrideWithValue(discovery),
          localAddressesProvider.overrideWith((Ref ref) async => <String>[]),
        ],
        child: const MaterialApp(home: PairingScanPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('pairing-manual-code')),
      invite.encode(),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('pairing-manual-submit')),
    );
    await tester.pumpAndSettle();

    expect(find.text('已与 收银副机 配对'), findsOneWidget);
  });
}
