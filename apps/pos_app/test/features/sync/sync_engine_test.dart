import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/sync/data/sync_engine.dart';
import 'package:pos_app/services/sync/sync_service.dart';
import 'package:pos_app/services/sync/sync_status_store.dart';

import 'sync_test_support.dart';

void main() {
  group('SyncEngine', () {
    test('同步成功后记录每台设备独立的新鲜状态', () async {
      final MemorySyncLedger server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final MemorySyncLedger client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      appendTestEvents(server, 2);
      final MemoryChannelPair pair = MemoryChannelPair();
      final Future<SyncServerOutcome> serverFuture = SyncServerSession(
        ledger: server,
        timeout: const Duration(seconds: 5),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(pair.server);
      final DateTime now = DateTime.utc(2026, 12, 13, 8);
      final SyncEngine engine = SyncEngine(
        ledger: client,
        verifyPeerIdentity: false,
        clock: () => now,
        connector: (SyncPeerAddress address) async => pair.client,
      );

      final SyncResult result = await engine.syncPeer(testPairedDevice());

      await serverFuture;
      expect(result.received, 2);
      expect(engine.statusFor('peer-1').lastSuccessAt, now);
      expect(engine.stateFor('peer-1', now: now), SyncLinkState.fresh);
      expect(engine.stateFor('peer-2', now: now), SyncLinkState.unknown);
    });

    test('首个地址不可达时按顺序回退到下一个地址', () async {
      final MemorySyncLedger server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final MemorySyncLedger client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      appendTestEvents(server, 1);
      final MemoryChannelPair pair = MemoryChannelPair();
      final Future<SyncServerOutcome> serverFuture = SyncServerSession(
        ledger: server,
        timeout: const Duration(seconds: 5),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(pair.server);
      final List<String> attempts = <String>[];
      final SyncEngine engine = SyncEngine(
        ledger: client,
        verifyPeerIdentity: false,
        connector: (SyncPeerAddress address) async {
          attempts.add('${address.host}:${address.port}');
          if (address.host == 'bad-host') {
            throw Exception('unreachable');
          }
          return pair.client;
        },
      );

      final SyncResult result = await engine.syncPeer(
        testPairedDevice(
          addresses: const <String>['bad-host:8765', '192.168.1.20:8765'],
        ),
      );

      await serverFuture;
      expect(result.received, 1);
      expect(attempts, <String>['bad-host:8765', '192.168.1.20:8765']);
    });

    test('全部地址失败后记录连接失败，恢复后重新变为新鲜', () async {
      final MemorySyncLedger server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final MemorySyncLedger client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      appendTestEvents(server, 1);
      final MemoryChannelPair pair = MemoryChannelPair();
      var fail = true;
      var now = DateTime.utc(2026, 12, 13, 8);
      final SyncEngine engine = SyncEngine(
        ledger: client,
        verifyPeerIdentity: false,
        clock: () => now,
        connector: (SyncPeerAddress address) async {
          if (fail) {
            throw Exception('offline');
          }
          return pair.client;
        },
      );

      await expectLater(
        engine.syncPeer(testPairedDevice()),
        throwsA(isA<SyncException>()),
      );
      final SyncPeerStatus failed = engine.statusFor('peer-1');
      expect(failed.consecutiveFailures, 1);
      expect(failed.lastError, contains('无法连接对端'));
      expect(engine.stateFor('peer-1', now: now), SyncLinkState.unreachable);

      fail = false;
      final Future<SyncServerOutcome> serverFuture = SyncServerSession(
        ledger: server,
        timeout: const Duration(seconds: 5),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(pair.server);
      await engine.syncPeer(testPairedDevice());
      await serverFuture;

      expect(engine.statusFor('peer-1').consecutiveFailures, 0);
      expect(engine.stateFor('peer-1', now: now), SyncLinkState.fresh);

      now = now.add(const Duration(minutes: 10));
      expect(engine.stateFor('peer-1', now: now), SyncLinkState.stale);
    });

    test('设备没有可用地址时记录失败', () async {
      final MemorySyncLedger client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final SyncEngine engine = SyncEngine(
        ledger: client,
        verifyPeerIdentity: false,
        connector: (SyncPeerAddress address) async =>
            throw Exception('should not connect'),
      );

      await expectLater(
        engine.syncPeer(testPairedDevice(addresses: const <String>[])),
        throwsA(isA<SyncException>()),
      );
      expect(engine.statusFor('peer-1').lastError, contains('设备没有可用同步地址'));
      expect(engine.stateFor('peer-1'), SyncLinkState.unreachable);
    });

    test('从本地存储恢复上次保存的对端同步状态', () async {
      final MemorySyncLedger client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final DateTime lastSuccess = DateTime.utc(2026, 12, 18, 8);
      final DateTime now = lastSuccess.add(const Duration(minutes: 1));
      final _MemorySyncStatusStore store = _MemorySyncStatusStore();
      await store.write(
        jsonEncode(<String, Object?>{
          'version': 1,
          'peers': <String, Object?>{
            'peer-1':
                (SyncPeerStatus(peerId: 'peer-1')
                      ..lastAttemptAt = lastSuccess
                      ..lastSuccessAt = lastSuccess)
                    .toJson(),
          },
        }),
      );
      final SyncEngine engine = SyncEngine(
        ledger: client,
        clock: () => now,
        statusStore: store,
      );

      await engine.restoreStatuses();

      expect(engine.statusFor('peer-1').lastSuccessAt, lastSuccess);
      expect(engine.stateFor('peer-1', now: now), SyncLinkState.fresh);
    });
  });
}

final class _MemorySyncStatusStore implements SyncStatusStore {
  String? content;

  @override
  Future<String?> read() async => content;

  @override
  Future<void> write(String content) async {
    this.content = content;
  }
}
