import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('SimulationPlanGenerator', () {
    test('同一 seed 生成完全相同的计划', () {
      final first = SimulationPlanGenerator.generate(seed: 99);
      final second = SimulationPlanGenerator.generate(seed: 99);
      expect(jsonEncode(first.toJson()), jsonEncode(second.toJson()));
    });

    test('设备数量始终在 2..5', () {
      for (var seed = 1; seed <= 60; seed++) {
        final plan = SimulationPlanGenerator.generate(seed: seed);
        expect(plan.deviceIds.length, inInclusiveRange(2, 5));
      }
    });

    test('可指定设备数量与时长', () {
      final plan = SimulationPlanGenerator.generate(
        seed: 5,
        deviceCount: 5,
        durationMs: 12000,
      );
      expect(plan.deviceIds.length, 5);
      expect(plan.durationMs, 12000);
      expect(
        plan.actions.every(
          (action) => action.timeMs >= 0 && action.timeMs <= 12000,
        ),
        isTrue,
      );
    });

    test('计划始终包含分区/隔离、手工导入与重复导入场景', () {
      for (var seed = 1; seed <= 30; seed++) {
        final plan = SimulationPlanGenerator.generate(seed: seed);
        expect(
          plan.faults.any(
            (fault) =>
                fault.kind == PlannedFaultKind.partition ||
                fault.kind == PlannedFaultKind.isolation,
          ),
          isTrue,
          reason: 'seed=$seed 缺少网络分区故障',
        );
        final manualImports = plan.actions
            .where((action) => action.kind == SimulationActionKind.manualImport)
            .toList(growable: false);
        expect(manualImports, isNotEmpty, reason: 'seed=$seed 缺少手工导入');
        expect(
          manualImports.any((action) => action.params['duplicate'] == true),
          isTrue,
          reason: 'seed=$seed 缺少重复导入场景',
        );
      }
    });

    test('计划 JSON 往返一致', () {
      final plan = SimulationPlanGenerator.generate(seed: 17);
      final decoded = SimulationPlan.fromJson(
        Map<String, Object?>.from(jsonDecode(jsonEncode(plan.toJson())) as Map),
      );
      expect(jsonEncode(decoded.toJson()), jsonEncode(plan.toJson()));
    });
  });
}
