import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/sync/application/sync_status_controller.dart';
import 'package:pos_app/features/sync/data/sync_engine.dart';
import 'package:pos_app/services/sync/sync_service.dart';

import 'sync_test_support.dart';

void main() {
  group('SyncStatusController', () {
    late MemorySyncLedger server;
    late MemorySyncLedger client;
    late MemoryChannelPair peerOnePair;
    late MemoryChannelPair peerTwoPair;
    late SyncEngine engine;
    late ProviderContainer container;
    late DateTime now;

    setUp(() {
      server = MemorySyncLedger(storeId: 'store-1', deviceId: 'server-device');
      client = MemorySyncLedger(storeId: 'store-1', deviceId: 'client-device');
      appendTestEvents(server, 2);
      peerOnePair = MemoryChannelPair();
      peerTwoPair = MemoryChannelPair();
      now = DateTime.utc(2026, 12, 13, 8);
      engine = SyncEngine(
        ledger: client,
        verifyPeerIdentity: false,
        clock: () => now,
        connector: (SyncPeerAddress address) async {
          return switch (address.host) {
            '192.168.1.21' => peerOnePair.client,
            '192.168.1.22' => peerTwoPair.client,
            _ => throw Exception('offline'),
          };
        },
      );
      container = ProviderContainer(
        overrides: [
          syncEngineProvider.overrideWith((Ref ref) async => engine),
          syncPairedDevicesProvider.overrideWith(
            (Ref ref) async => <PairedDevice>[
              testPairedDevice(
                deviceId: 'peer-1',
                displayName: '收银副机',
                addresses: const <String>['192.168.1.21:8765'],
              ),
              testPairedDevice(
                deviceId: 'peer-2',
                displayName: '仓库平板',
                addresses: const <String>['192.168.1.223:8765'],
              ),
            ],
          ),
        ],
      );
    });

    tearDown(() {
      container.dispose();
    });

    test('每台对端独立记录同步状态', () async {
      final Future<SyncServerOutcome> serverFuture = SyncServerSession(
        ledger: server,
        timeout: const Duration(seconds: 5),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(peerOnePair.server);

      final SyncStatusState initial = await container.read(
        syncStatusControllerProvider.future,
      );
      expect(initial.peers, hasLength(2));
      expect(initial.peers[0].linkState, SyncLinkState.unknown);
      expect(initial.peers[1].linkState, SyncLinkState.unknown);

      final SyncResult? result = await container
          .read(syncStatusControllerProvider.notifier)
          .syncPeer('peer-1');
      await serverFuture;
      expect(result, isNotNull);
      expect(result!.received, 2);

      final SyncStatusState afterPeerOne = container
          .read(syncStatusControllerProvider)
          .requireValue;
      expect(afterPeerOne.peers[0].linkState, SyncLinkState.fresh);
      expect(afterPeerOne.peers[1].linkState, SyncLinkState.unknown);

      final SyncResult? failed = await container
          .read(syncStatusControllerProvider.notifier)
          .syncPeer('peer-2');
      expect(failed, isNull);
      final SyncStatusState afterPeerTwo = container
          .read(syncStatusControllerProvider)
          .requireValue;
      expect(afterPeerTwo.peers[0].linkState, SyncLinkState.fresh);
      expect(afterPeerTwo.peers[1].linkState, SyncLinkState.unreachable);
      expect(afterPeerTwo.peers[1].consecutiveFailures, 1);
    });

    test('时间推进后新鲜状态变为过期', () async {
      final Future<SyncServerOutcome> serverFuture = SyncServerSession(
        ledger: server,
        timeout: const Duration(seconds: 5),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(peerOnePair.server);
      await container.read(syncStatusControllerProvider.future);
      await container
          .read(syncStatusControllerProvider.notifier)
          .syncPeer('peer-1');
      await serverFuture;

      final SyncStatusState fresh = container
          .read(syncStatusControllerProvider)
          .requireValue;
      expect(fresh.peers[0].linkState, SyncLinkState.fresh);

      now = now.add(const Duration(minutes: 6));
      container.invalidate(syncStatusControllerProvider);
      final SyncStatusState stale = await container.read(
        syncStatusControllerProvider.future,
      );
      expect(stale.peers[0].linkState, SyncLinkState.stale);
      expect(stale.peers[0].sinceLastSuccess, const Duration(minutes: 6));
    });
  });
}
