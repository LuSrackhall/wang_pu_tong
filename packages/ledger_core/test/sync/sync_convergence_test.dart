import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import 'sync_test_support.dart';

void main() {
  test('多设备随机事件经多轮双向同步后收敛一致', () async {
    for (var seed = 0; seed < 20; seed++) {
      final random = DeterministicRandom(seed);
      final devices = <MemorySyncLedger>[
        for (var index = 0; index < 3; index++)
          MemorySyncLedger(storeId: 'store-1', deviceId: 'device-$index'),
      ];
      for (var deviceIndex = 0; deviceIndex < devices.length; deviceIndex++) {
        final count = 40 + random.nextInt(60);
        final events = <LedgerEvent>[
          for (var index = 0; index < count; index++)
            buildSettingsEvent(
              deviceId: 'device-$deviceIndex',
              seq: index + 1,
              order: seed * 100000 + deviceIndex * 10000 + index,
              key: 'sync.seed.$seed',
            ),
        ];
        devices[deviceIndex].appendBatch(events);
      }

      await _syncPair(devices[0], devices[1], batchSize: 17);
      await _syncPair(devices[1], devices[2], batchSize: 17);
      await _syncPair(devices[0], devices[1], batchSize: 17);
      await _syncPair(devices[2], devices[0], batchSize: 17);

      final expectedCount = devices[0].eventCount;
      final expectedVector = devices[0].currentVector();
      final expectedFingerprint = projectionFingerprint(devices[0]);
      for (final device in devices) {
        expect(device.eventCount, expectedCount, reason: 'seed $seed');
        expect(device.currentVector(), expectedVector, reason: 'seed $seed');
        expect(
          projectionFingerprint(device),
          expectedFingerprint,
          reason: 'seed $seed',
        );
      }
    }
  });
}

Future<void> _syncPair(
  MemorySyncLedger server,
  MemorySyncLedger client, {
  required int batchSize,
}) async {
  final pair = MemoryChannelPair();
  final serverFuture = SyncServerSession(
    ledger: server,
    batchSize: batchSize,
    timeout: const Duration(seconds: 10),
    snapshotPolicy: SyncSnapshotPolicy.disabled,
  ).serve(pair.server);
  final result = await SyncClient(
    ledger: client,
    batchSize: batchSize,
    timeout: const Duration(seconds: 10),
  ).sync(pair.client);
  await serverFuture;
  expect(result.complete, isTrue);
}
