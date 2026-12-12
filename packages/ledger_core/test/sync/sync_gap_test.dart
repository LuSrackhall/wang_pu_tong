import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import 'sync_test_support.dart';

void main() {
  group('seq 缺口模型与补拉', () {
    test('时间范围导入造成缺口后与完整店主机同步补齐', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      appendSettingsEvents(server, 300, deviceId: 'device-a');
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );

      final range = server.events
          .where((event) => event.deviceId == 'device-a')
          .where((event) => event.seq >= 100 && event.seq <= 200)
          .toList(growable: false);
      expect(range, hasLength(101));
      client.appendBatch(range);

      expect(client.currentVector()['device-a'], 200);
      expect(client.contiguousVector()['device-a'], 0);
      expect(client.gapRanges()['device-a'], <SyncSeqGap>[
        const SyncSeqGap(deviceId: 'device-a', startSeq: 1, endSeq: 99),
      ]);

      final pair = MemoryChannelPair();
      final serverFuture = SyncServerSession(
        ledger: server,
        batchSize: 50,
        timeout: const Duration(seconds: 10),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(pair.server);
      final result = await SyncClient(
        ledger: client,
        batchSize: 50,
        timeout: const Duration(seconds: 10),
      ).sync(pair.client);
      await serverFuture;

      expect(result.received, 199);
      expect(result.missingPeerEvents, 0);
      expect(result.missingRanges, isEmpty);
      expect(result.complete, isTrue);
      expect(client.eventCount, 300);
      expect(client.contiguousVector()['device-a'], 300);
      expect(client.gapRanges(), isEmpty);
      expect(
        client.projection.appliedEventCount,
        server.projection.appliedEventCount,
      );
    });

    test('乱序批次先高后低最终连续且中间缺口准确', () {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      appendSettingsEvents(server, 200, deviceId: 'device-a');
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final high = server.events
          .where((event) => event.seq >= 151)
          .toList(growable: false);
      final low = server.events
          .where((event) => event.seq <= 150)
          .toList(growable: false);

      client.appendBatch(high);
      expect(client.contiguousVector()['device-a'], 0);
      expect(client.gapRanges()['device-a'], <SyncSeqGap>[
        const SyncSeqGap(deviceId: 'device-a', startSeq: 1, endSeq: 150),
      ]);
      final missingBefore = client.gapRanges()['device-a']!.fold<int>(
        0,
        (sum, gap) => sum + gap.length,
      );
      expect(missingBefore, 150);

      client.appendBatch(low);
      expect(client.contiguousVector()['device-a'], 200);
      expect(client.gapRanges(), isEmpty);
      expect(client.eventCount, 200);
    });

    test('补拉的低 seq 事件进入 LedgerProjection', () {
      final high = buildSettingsEvent(deviceId: 'device-a', seq: 2, order: 2);
      final low = buildSettingsEvent(deviceId: 'device-a', seq: 1, order: 1);
      final projection = LedgerProjection()..apply(high);
      expect(projection.appliedEventCount, 1);
      expect(projection.hasApplied(low.eventId), isFalse);

      projection.apply(low);
      expect(projection.appliedEventCount, 2);
      expect(projection.hasApplied(low.eventId), isTrue);
      expect(projection.versionVector['device-a'], 2);
    });

    test('MemorySyncLedger eventsInRanges 返回缺口事件', () {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      appendSettingsEvents(server, 20, deviceId: 'device-a');
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      client.appendBatch(
        server.events.where((event) => event.seq >= 10).toList(),
      );
      final events = server.eventsInRanges(client.gapRanges());
      expect(
        events.map((event) => event.seq),
        List<int>.generate(9, (i) => i + 1),
      );
    });
  });
}
