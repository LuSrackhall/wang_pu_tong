import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('SimulationRunner', () {
    test('同一 seed 的报告完全一致', () {
      final runner = SimulationRunner();
      final plan = SimulationPlanGenerator.generate(seed: 42);
      final first = runner.run(plan);
      final second = runner.run(plan);
      expect(jsonEncode(first.toJson()), jsonEncode(second.toJson()));
    });

    test('多个 seed 全部收敛且事件集合一致', () {
      for (var seed = 1; seed <= 10; seed++) {
        final plan = SimulationPlanGenerator.generate(seed: seed);
        final report = SimulationRunner().run(plan);
        expect(
          report.passed,
          isTrue,
          reason: 'seed=$seed 失败：${report.failure}',
        );
        expect(report.deviceCount, inInclusiveRange(2, 5));
        expect(
          report.postConvergenceDifferences.every(
            (difference) => difference.isEmpty,
          ),
          isTrue,
          reason: 'seed=$seed 收敛后仍有差异',
        );
        expect(
          report.devices.map((device) => device.eventCount).toSet(),
          hasLength(1),
          reason: 'seed=$seed 各设备事件数不同',
        );
      }
    });

    test('运行覆盖分区、崩溃、丢包、重复与手工导入', () {
      var sawPartition = false;
      var sawIsolation = false;
      var sawCrash = false;
      var sawManualImport = false;
      var sawDuplicateImport = false;
      for (var seed = 1; seed <= 30; seed++) {
        final plan = SimulationPlanGenerator.generate(seed: seed);
        for (final fault in plan.faults) {
          if (fault.kind == PlannedFaultKind.partition) {
            sawPartition = true;
          }
          if (fault.kind == PlannedFaultKind.isolation) {
            sawIsolation = true;
          }
          if (fault.kind == PlannedFaultKind.crash) {
            sawCrash = true;
          }
        }
        for (final action in plan.actions) {
          if (action.kind == SimulationActionKind.manualImport) {
            sawManualImport = true;
            if (action.params['duplicate'] == true) {
              sawDuplicateImport = true;
            }
          }
        }
      }
      expect(sawPartition, isTrue);
      expect(sawIsolation, isTrue);
      expect(sawCrash, isTrue);
      expect(sawManualImport, isTrue);
      expect(sawDuplicateImport, isTrue);
    });

    test('失败场景会输出可复现的最小化方案', () {
      final hooks = SimulationHooks(
        acceptImportedEvent: (device, event) =>
            event.deviceId != 'device-02' || device.deviceId == 'device-02',
      );
      final runner = SimulationRunner(options: SimulationOptions(hooks: hooks));
      final plan = SimulationPlanGenerator.generate(
        seed: 7,
        deviceCount: 2,
        durationMs: 15000,
      );
      final report = runner.run(plan);
      expect(report.failure, isNotNull);
      expect(report.failure!.invariant, 'event_set_divergence');
      expect(report.minimalScenario, isNotNull);
      final minimal = report.minimalScenario!;
      expect(minimal.plan.actions.length, lessThan(plan.actions.length));
      expect(minimal.evaluations, greaterThan(0));

      final replay = SimulationRunner(
        options: SimulationOptions(hooks: hooks, minimizeFailures: false),
      ).run(minimal.plan);
      expect(replay.failure, isNotNull);
      expect(replay.failure!.invariant, report.failure!.invariant);
    });

    test('重复导入探针证明导入幂等', () {
      final plan = SimulationPlanGenerator.generate(seed: 3);
      final report = SimulationRunner().run(plan);
      final expected = report.devices.first.eventCount;
      expect(report.stats.duplicateImportProbeFirstInserted, expected);
      expect(report.stats.duplicateImportProbeSecondInserted, 0);
    });

    test('报告汇总各设备的重复导入次数', () {
      final plan = SimulationPlanGenerator.generate(seed: 3);
      final report = SimulationRunner().run(plan);
      final statsJson = report.toJson()['stats'] as Map<String, Object?>;

      expect(report.stats.duplicateEventsIgnored, greaterThan(0));
      expect(
        statsJson['duplicate_events_ignored'],
        report.stats.duplicateEventsIgnored,
      );
    });

    test('短跑 100 个 seed 全部通过', () {
      final stopwatch = Stopwatch()..start();
      for (var seed = 1; seed <= 100; seed++) {
        final plan = SimulationPlanGenerator.generate(seed: seed);
        final report = SimulationRunner().run(plan);
        expect(report.passed, isTrue, reason: 'seed=$seed 失败');
      }
      stopwatch.stop();
      expect(stopwatch.elapsed.inMinutes, lessThan(5));
    });
  });
}
