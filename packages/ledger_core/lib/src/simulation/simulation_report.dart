import 'network.dart';
import 'simulation_plan.dart';

/// 单条动作的执行结果。
enum OperationOutcome {
  applied('applied'),
  skippedDeviceDown('skipped_device_down'),
  skippedInvalid('skipped_invalid');

  const OperationOutcome(this.wireName);

  final String wireName;
}

/// 操作日志条目。
class OperationLogEntry {
  const OperationLogEntry({
    required this.timeMs,
    required this.deviceId,
    required this.kind,
    required this.outcome,
    this.eventId,
    this.detail,
  });

  final int timeMs;
  final String deviceId;

  /// 动作类型（计划动作的 wire name，或 `crash` / `recover` 生命周期事件）。
  final String kind;
  final OperationOutcome outcome;
  final String? eventId;
  final String? detail;

  Map<String, Object?> toJson() => <String, Object?>{
    'time_ms': timeMs,
    'device_id': deviceId,
    'kind': kind,
    'outcome': outcome.wireName,
    if (eventId != null) 'event_id': eventId,
    if (detail != null) 'detail': detail,
  };

  @override
  String toString() {
    final buffer = StringBuffer()
      ..write('t=${timeMs}ms ')
      ..write(deviceId)
      ..write(' ')
      ..write(kind)
      ..write(' ')
      ..write(outcome.wireName);
    if (eventId != null) {
      buffer.write(' event=$eventId');
    }
    if (detail != null) {
      buffer.write(' ($detail)');
    }
    return buffer.toString();
  }
}

/// 两台设备之间事件集合的差异。
class EventSetDifference {
  const EventSetDifference({
    required this.left,
    required this.right,
    required this.onlyInLeft,
    required this.onlyInRight,
  });

  final String left;
  final String right;
  final List<String> onlyInLeft;
  final List<String> onlyInRight;

  bool get isEmpty => onlyInLeft.isEmpty && onlyInRight.isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
    'left': left,
    'right': right,
    'only_in_left': onlyInLeft,
    'only_in_right': onlyInRight,
  };
}

/// 单台设备的最终事件集合摘要。
class DeviceEventSetSummary {
  const DeviceEventSetSummary({
    required this.deviceId,
    required this.eventCount,
    required this.vector,
    required this.contentHash,
  });

  final String deviceId;
  final int eventCount;
  final Map<String, int> vector;
  final String contentHash;

  Map<String, Object?> toJson() => <String, Object?>{
    'device_id': deviceId,
    'event_count': eventCount,
    'vector': vector,
    'event_set_hash': contentHash,
  };
}

/// 模拟过程中发现的不变量破坏。
class SimulationFailure {
  const SimulationFailure({
    required this.invariant,
    required this.message,
    this.details = const <String, Object?>{},
  });

  final String invariant;
  final String message;
  final Map<String, Object?> details;

  Map<String, Object?> toJson() => <String, Object?>{
    'invariant': invariant,
    'message': message,
    'details': details,
  };
}

/// 最小化后的失败场景。
class MinimalScenario {
  const MinimalScenario({
    required this.plan,
    required this.evaluations,
    required this.originalActionCount,
    required this.originalFaultCount,
  });

  final SimulationPlan plan;
  final int evaluations;
  final int originalActionCount;
  final int originalFaultCount;

  Map<String, Object?> toJson() => <String, Object?>{
    'plan': plan.toJson(),
    'evaluations': evaluations,
    'original_action_count': originalActionCount,
    'original_fault_count': originalFaultCount,
    'minimized_action_count': plan.actions.length,
    'minimized_fault_count': plan.faults.length,
  };
}

/// 模拟执行统计。
class SimulationStats {
  int plannedActions = 0;
  int executedActions = 0;
  int skippedActions = 0;
  int eventsCreated = 0;
  int eventsImported = 0;
  int duplicateEventsIgnored = 0;
  int syncSessionsStarted = 0;
  int syncSessionsCompleted = 0;
  int manualImports = 0;
  int duplicateImportRuns = 0;
  int convergenceRounds = 0;
  int duplicateImportProbeFirstInserted = 0;
  int duplicateImportProbeSecondInserted = 0;

  Map<String, Object?> toJson() => <String, Object?>{
    'planned_actions': plannedActions,
    'executed_actions': executedActions,
    'skipped_actions': skippedActions,
    'events_created': eventsCreated,
    'events_imported': eventsImported,
    'duplicate_events_ignored': duplicateEventsIgnored,
    'sync_sessions_started': syncSessionsStarted,
    'sync_sessions_completed': syncSessionsCompleted,
    'manual_imports': manualImports,
    'duplicate_import_runs': duplicateImportRuns,
    'convergence_rounds': convergenceRounds,
    'duplicate_import_probe_first_inserted': duplicateImportProbeFirstInserted,
    'duplicate_import_probe_second_inserted':
        duplicateImportProbeSecondInserted,
  };
}

/// 一次模拟运行的完整报告。
class SimulationReport {
  SimulationReport({
    required this.seed,
    required this.deviceCount,
    required this.durationMs,
    required this.stats,
    required this.networkStats,
    required this.devices,
    required this.preConvergenceDifferences,
    required this.postConvergenceDifferences,
    required this.operationLog,
    this.failure,
    this.minimalScenario,
  });

  final int seed;
  final int deviceCount;
  final int durationMs;
  final SimulationStats stats;
  final NetworkStats networkStats;
  final List<DeviceEventSetSummary> devices;
  final List<EventSetDifference> preConvergenceDifferences;
  final List<EventSetDifference> postConvergenceDifferences;
  final List<OperationLogEntry> operationLog;
  final SimulationFailure? failure;
  final MinimalScenario? minimalScenario;

  bool get passed => failure == null;

  SimulationReport withMinimalScenario(MinimalScenario? scenario) {
    return SimulationReport(
      seed: seed,
      deviceCount: deviceCount,
      durationMs: durationMs,
      stats: stats,
      networkStats: networkStats,
      devices: devices,
      preConvergenceDifferences: preConvergenceDifferences,
      postConvergenceDifferences: postConvergenceDifferences,
      operationLog: operationLog,
      failure: failure,
      minimalScenario: scenario,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'seed': seed,
    'passed': passed,
    'device_count': deviceCount,
    'duration_ms': durationMs,
    'stats': stats.toJson(),
    'network': networkStats.toJson(),
    'devices': devices.map((device) => device.toJson()).toList(growable: false),
    'pre_convergence_differences': preConvergenceDifferences
        .map((difference) => difference.toJson())
        .toList(growable: false),
    'post_convergence_differences': postConvergenceDifferences
        .map((difference) => difference.toJson())
        .toList(growable: false),
    'operation_log': operationLog
        .map((entry) => entry.toJson())
        .toList(growable: false),
    if (failure != null) 'failure': failure!.toJson(),
    if (minimalScenario != null) 'minimal_scenario': minimalScenario!.toJson(),
  };
}
