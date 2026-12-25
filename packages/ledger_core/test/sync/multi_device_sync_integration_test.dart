import 'dart:convert';
import 'dart:io';

import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import 'sync_simulation_support.dart';
import 'sync_test_support.dart';

void main() {
  group('多设备同步集成', () {
    test('同一 seed 的同步模拟报告完全一致', () async {
      final plan = SimulationPlanGenerator.generate(
        seed: 21,
        deviceCount: 3,
        durationMs: 12000,
      );
      final first = await SyncSimulationRunner().run(plan);
      final second = await SyncSimulationRunner().run(plan);
      expect(jsonEncode(first.toJson()), jsonEncode(second.toJson()));
    });

    test('2～3 台设备多 seed 场景全部收敛且账目核对无差异', () async {
      final seedCount =
          int.tryParse(Platform.environment['GC_SYNC_SIM_SEEDS'] ?? '') ?? 30;
      expect(seedCount, greaterThan(0));

      var sawOfflineSkip = false;
      var sawCrashSkip = false;
      var sawManualImport = false;
      var sawDuplicateImport = false;
      var sawTransportFailure = false;
      var sawReorderedSession = false;
      var sawDuplicateEvents = false;

      for (var seed = 1; seed <= seedCount; seed++) {
        final deviceCount = seed.isEven ? 2 : 3;
        final plan = SimulationPlanGenerator.generate(
          seed: seed,
          deviceCount: deviceCount,
          durationMs: 12000,
        );
        final report = await SyncSimulationRunner().run(plan);
        printOnFailure(encodeSyncSimulationReport(report));
        expect(report.passed, isTrue, reason: _failureReason(report));
        expect(
          report.reconciliationPassed,
          isTrue,
          reason: 'seed=$seed 账目核对存在差异：${_failureReason(report)}',
        );
        expect(report.deviceCount, deviceCount, reason: 'seed=$seed');
        expect(
          report.stats.syncSessionsStarted,
          greaterThan(0),
          reason: 'seed=$seed 没有任何同步会话',
        );
        expect(
          report.stats.syncSessionsCompleted,
          greaterThan(0),
          reason: 'seed=$seed 没有成功完成的同步会话',
        );
        for (final device in report.devices) {
          expect(device.eventCount, greaterThan(0), reason: 'seed=$seed');
        }
        expect(
          report.devices.map((device) => device.sales.netSales).toSet(),
          hasLength(1),
          reason: 'seed=$seed 各设备净销售额不一致',
        );
        expect(
          report.devices.map((device) => device.eventCount).toSet(),
          hasLength(1),
          reason: 'seed=$seed 各设备事件数不一致',
        );

        sawOfflineSkip |= report.stats.syncSkippedOffline > 0;
        sawCrashSkip |= report.stats.skippedActions > 0;
        sawManualImport |= report.stats.manualImports > 0;
        sawDuplicateImport |= report.stats.duplicateImportRuns > 0;
        sawTransportFailure |= report.stats.injectedTransportFailures > 0;
        sawReorderedSession |= report.stats.reorderedSessions > 0;
        sawDuplicateEvents |= report.stats.duplicateEvents > 0;
      }

      expect(sawOfflineSkip, isTrue, reason: '多 seed 场景未覆盖断网导致的同步跳过');
      expect(sawCrashSkip, isTrue, reason: '多 seed 场景未覆盖崩溃导致的动作跳过');
      expect(sawManualImport, isTrue, reason: '多 seed 场景未覆盖手工导入');
      expect(sawDuplicateImport, isTrue, reason: '多 seed 场景未覆盖重复导入');
      expect(sawTransportFailure, isTrue, reason: '多 seed 场景未覆盖传输断线');
      expect(sawReorderedSession, isTrue, reason: '多 seed 场景未覆盖乱序投递');
      expect(sawDuplicateEvents, isTrue, reason: '多 seed 场景未覆盖重复事件');
    });

    test('断网窗口内同步被跳过，恢复后账目一致', () async {
      final base = SimulationPlanGenerator.generate(
        seed: 12,
        deviceCount: 3,
        durationMs: 10000,
      );
      final plan = base.copyWith(
        faults: <PlannedFault>[
          const PlannedFault(
            sequence: 0,
            kind: PlannedFaultKind.isolation,
            devices: <String>['device-02'],
            startMs: 0,
            endMs: 6000,
          ),
        ],
      );
      final report = await SyncSimulationRunner(
        options: const SyncSimulationOptions(
          faultMode: SyncTransportFaultMode.none,
        ),
      ).run(plan);

      expect(report.stats.syncSkippedOffline, greaterThan(0));
      expect(report.passed, isTrue, reason: _failureReason(report));
      expect(
        report.reconciliationPassed,
        isTrue,
        reason: _failureReason(report),
      );
      expect(
        report.devices.map((device) => device.eventCount).toSet(),
        hasLength(1),
      );
    });

    test('乱序与重复投递下仍收敛且重复事件被幂等忽略', () async {
      final plan = SimulationPlanGenerator.generate(
        seed: 13,
        deviceCount: 3,
        durationMs: 10000,
      );
      final report = await SyncSimulationRunner(
        options: const SyncSimulationOptions(
          faultMode: SyncTransportFaultMode.reorder,
        ),
      ).run(plan);

      expect(report.stats.reorderedSessions, greaterThan(0));
      expect(report.stats.duplicateEvents, greaterThan(0));
      expect(report.stats.syncSessionsFailed, 0);
      expect(report.passed, isTrue, reason: _failureReason(report));
      expect(
        report.reconciliationPassed,
        isTrue,
        reason: _failureReason(report),
      );
      for (final device in report.devices) {
        expect(device.eventCount, report.devices.first.eventCount);
        expect(device.vector, report.devices.first.vector);
      }
    });

    test('手工导入重复执行保持幂等', () async {
      final plan = SimulationPlanGenerator.generate(
        seed: 14,
        deviceCount: 2,
        durationMs: 8000,
      );
      final report = await SyncSimulationRunner(
        options: const SyncSimulationOptions(
          faultMode: SyncTransportFaultMode.none,
        ),
      ).run(plan);

      expect(report.stats.manualImports, greaterThan(0));
      expect(report.stats.duplicateImportRuns, greaterThan(0));
      expect(report.stats.duplicateImportInserted, 0);
      expect(report.passed, isTrue, reason: _failureReason(report));
    });

    test('崩溃窗口内动作被跳过，恢复后同步收敛', () async {
      final base = SimulationPlanGenerator.generate(
        seed: 15,
        deviceCount: 3,
        durationMs: 10000,
      );
      final plan = base.copyWith(
        faults: <PlannedFault>[
          const PlannedFault(
            sequence: 0,
            kind: PlannedFaultKind.crash,
            devices: <String>['device-01'],
            startMs: 1500,
            endMs: 6000,
          ),
        ],
      );
      final report = await SyncSimulationRunner(
        options: const SyncSimulationOptions(
          faultMode: SyncTransportFaultMode.none,
        ),
      ).run(plan);

      expect(report.stats.skippedActions, greaterThan(0));
      expect(report.passed, isTrue, reason: _failureReason(report));
      expect(
        report.reconciliationPassed,
        isTrue,
        reason: _failureReason(report),
      );
    });

    test('同步中途断线后按版本向量断点续传并收敛', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'device-01',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'device-02',
      );
      appendSettingsEvents(server, 120, deviceId: 'device-01');

      final failedPair = MemoryChannelPair();
      final failedServer = SyncServerSession(
        ledger: server,
        batchSize: 10,
        timeout: const Duration(seconds: 10),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(failedPair.server);
      await expectLater(
        SyncClient(
          ledger: client,
          batchSize: 10,
          timeout: const Duration(seconds: 10),
        ).sync(FailAfterReceiveChannel(failedPair.client, failAfter: 3)),
        throwsA(isA<SyncException>()),
      );
      await failedServer;
      expect(client.eventCount, lessThan(120));

      final resumePair = MemoryChannelPair();
      final resumeServer = SyncServerSession(
        ledger: server,
        batchSize: 10,
        timeout: const Duration(seconds: 10),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(resumePair.server);
      final result = await SyncClient(
        ledger: client,
        batchSize: 10,
        timeout: const Duration(seconds: 10),
      ).sync(resumePair.client);
      await resumeServer;

      expect(result.complete, isTrue);
      expect(client.eventCount, 120);
      expect(client.currentVector(), server.currentVector());
      expect(projectionFingerprint(client), projectionFingerprint(server));
    });

    test('空设备通过快照回拉恢复投影', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'device-01',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'device-02',
      );
      appendSettingsEvents(server, 60, deviceId: 'device-01');

      final pair = MemoryChannelPair();
      final serverFuture = SyncServerSession(
        ledger: server,
        batchSize: 10,
        timeout: const Duration(seconds: 10),
      ).serve(pair.server);
      final result = await SyncClient(
        ledger: client,
        batchSize: 10,
        timeout: const Duration(seconds: 10),
      ).sync(pair.client);
      await serverFuture;

      expect(result.snapshotApplied, isTrue);
      expect(result.complete, isTrue);
      expect(client.currentVector(), server.currentVector());
      expect(projectionFingerprint(client), projectionFingerprint(server));
    });

    test('失败场景报告保留 seed 与可复现计划', () async {
      const seed = 23;
      final plan = SimulationPlanGenerator.generate(
        seed: seed,
        deviceCount: 2,
        durationMs: 8000,
      );
      final options = SyncSimulationOptions(
        faultMode: SyncTransportFaultMode.none,
        rejectImportedEvent: (device, event) =>
            event.deviceId != 'device-02' || device.deviceId == 'device-02',
      );
      final report = await SyncSimulationRunner(options: options).run(plan);

      expect(report.passed, isFalse);
      expect(report.failure, isNotNull);
      final json = report.toJson();
      final reproduction = json['reproduction']! as Map<String, Object?>;
      expect(reproduction['seed'], seed);
      final planJson = reproduction['plan']! as Map<String, Object?>;
      final decoded = SimulationPlan.fromJson(
        Map<String, Object?>.from(
          jsonDecode(jsonEncode(planJson)) as Map<Object?, Object?>,
        ),
      );
      expect(decoded.seed, seed);
      expect(decoded.deviceIds, plan.deviceIds);

      final replay = await SyncSimulationRunner(options: options).run(decoded);
      expect(replay.passed, isFalse);
      expect(replay.failure!.invariant, report.failure!.invariant);
    });

    test('多设备乱序同步后墓碑与目录一致', () async {
      final first = MemorySyncLedger(storeId: 'store-1', deviceId: 'device-01');
      final second = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'device-02',
      );

      final createdA = buildStockUnitCreatedEvent(
        deviceId: 'device-01',
        seq: 1,
        order: 1,
        stockUnitId: 'su-a',
        barcode: '6900000000002',
      );
      final deletedA = buildStockUnitDeletedEvent(
        deviceId: 'device-01',
        seq: 2,
        order: 2,
        stockUnitId: 'su-a',
      );
      final createdB = buildStockUnitCreatedEvent(
        deviceId: 'device-02',
        seq: 1,
        order: 3,
        stockUnitId: 'su-b',
        barcode: '6900000000002',
      );
      first.appendBatch(<LedgerEvent>[createdA, deletedA]);
      second.appendBatch(<LedgerEvent>[createdB]);

      final pair = MemoryChannelPair();
      final serverFuture = SyncServerSession(
        ledger: first,
        batchSize: 1,
        timeout: const Duration(seconds: 10),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      ).serve(pair.server);
      final result = await SyncClient(
        ledger: second,
        batchSize: 1,
        timeout: const Duration(seconds: 10),
      ).sync(ReorderingReceiveChannel(pair.client));
      await serverFuture;

      expect(result.complete, isTrue);
      for (final ledger in <MemorySyncLedger>[first, second]) {
        expect(ledger.projection.stockUnits.isDeleted('su-a'), isTrue);
        expect(ledger.projection.stockUnits.stockUnit('su-a'), isNull);
        expect(ledger.projection.stockUnits.stockUnit('su-b'), isNotNull);
      }
      expect(projectionFingerprint(first), projectionFingerprint(second));
    });

    test('旧端解码器注入：unsupportedEventType 拒收后目标端目录不被部分污染', () {
      final created = buildStockUnitCreatedEvent(
        deviceId: 'device-01',
        seq: 1,
        order: 1,
        stockUnitId: 'su-1',
      );
      final deleted = buildStockUnitDeletedEvent(
        deviceId: 'device-01',
        seq: 2,
        order: 2,
        stockUnitId: 'su-1',
      );

      final result = validateIncomingEvents(
        <Map<String, Object?>>[created.toJson(), deleted.toJson()],
        storeId: 'store-1',
        decodeEvent: decodeAsLegacyPeer,
      );

      expect(result.accepted.map((event) => event.eventId), <String>[
        created.eventId,
      ]);
      expect(result.rejected, hasLength(1));
      expect(
        result.rejected.single.code,
        SyncErrorCode.unsupportedEventType.wireName,
      );

      final projection = LedgerProjection.rebuild(result.accepted);
      expect(projection.stockUnits.stockUnit('su-1'), isNotNull);
      expect(projection.stockUnits.isDeleted('su-1'), isFalse);
      expect(projection.stockUnits.deletedStockUnits, isEmpty);
    });
  });
}

LedgerEvent decodeAsLegacyPeer(Map<String, Object?> raw) {
  if (raw['type'] == 'stock.unit.deleted') {
    throw UnknownEventTypeException('stock.unit.deleted');
  }
  return LedgerEvent.fromJson(raw);
}

String _failureReason(SyncSimulationReport report) {
  final failure = report.failure;
  final buffer = StringBuffer('seed=${report.seed}');
  if (failure != null) {
    buffer.write(' invariant=${failure.invariant} ${failure.message}');
    buffer.write(
      ' reproduction=${jsonEncode(report.toJson()['reproduction'])}',
    );
  }
  final differences = report.differences
      .where((difference) => !difference.isEmpty)
      .toList(growable: false);
  if (differences.isNotEmpty) {
    buffer.write(
      ' differences=${jsonEncode(differences.map((d) => d.toJson()).toList())}',
    );
  }
  return buffer.toString();
}
