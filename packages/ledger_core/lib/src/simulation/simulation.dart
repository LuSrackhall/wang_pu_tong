import 'dart:convert';
import 'dart:math' as math;

import '../event.dart';
import 'deterministic_random.dart';
import 'event_id_generator.dart';
import 'network.dart';
import 'simulated_device.dart';
import 'simulated_ledger.dart';
import 'simulation_plan.dart';
import 'simulation_report.dart';
import 'simulation_scheduler.dart';
import 'virtual_clock.dart';

/// 故障注入钩子，仅用于测试失败场景的定位与最小化能力。
class SimulationHooks {
  const SimulationHooks({this.acceptImportedEvent});

  /// 返回 false 时，接收方拒绝该事件，用于复现数据丢失类失败。
  final bool Function(SimulatedDevice device, LedgerEvent event)?
  acceptImportedEvent;
}

/// 模拟运行选项。
class SimulationOptions {
  const SimulationOptions({
    this.hooks = const SimulationHooks(),
    this.minimizeFailures = true,
    this.maxMinimizationEvaluations = 250,
    this.maxConvergenceRounds = 10,
  });

  final SimulationHooks hooks;

  /// 失败时是否自动最小化场景。
  final bool minimizeFailures;

  /// 最小化过程最多执行多少次模拟。
  final int maxMinimizationEvaluations;

  /// 最终恢复阶段最多进行多少轮收敛同步。
  final int maxConvergenceRounds;
}

/// 确定性模拟器入口。
class SimulationRunner {
  SimulationRunner({this.options = const SimulationOptions()});

  final SimulationOptions options;

  /// 执行一次模拟；失败且开启最小化时附上最小复现场景。
  SimulationReport run(SimulationPlan plan) {
    final report = _execute(plan);
    final failure = report.failure;
    if (failure == null || !options.minimizeFailures) {
      return report;
    }
    return report.withMinimalScenario(_minimize(plan, failure));
  }

  /// 只执行一次模拟，不做失败最小化（最小化器内部使用）。
  SimulationReport _execute(SimulationPlan plan) {
    return _SimulationEngine(plan, options).run();
  }

  MinimalScenario _minimize(SimulationPlan original, SimulationFailure target) {
    var evaluations = 0;
    var actions = List<PlannedAction>.of(original.actions);
    var faults = List<PlannedFault>.of(original.faults);

    bool stillFails(
      List<PlannedAction> candidateActions,
      List<PlannedFault> candidateFaults,
    ) {
      if (evaluations >= options.maxMinimizationEvaluations) {
        return false;
      }
      evaluations++;
      final candidate = original.copyWith(
        actions: candidateActions,
        faults: candidateFaults,
      );
      final report = _execute(candidate);
      return report.failure != null &&
          report.failure!.invariant == target.invariant;
    }

    var chunk = math.max(1, actions.length ~/ 2);
    while (chunk >= 1 && evaluations < options.maxMinimizationEvaluations) {
      var index = 0;
      while (index < actions.length &&
          evaluations < options.maxMinimizationEvaluations) {
        final end = math.min(index + chunk, actions.length);
        final candidate = List<PlannedAction>.of(actions)
          ..removeRange(index, end);
        if (stillFails(candidate, faults)) {
          actions = candidate;
        } else {
          index = end;
        }
      }
      chunk = chunk ~/ 2;
    }

    var faultChunk = math.max(1, faults.length ~/ 2);
    while (faultChunk >= 1 &&
        evaluations < options.maxMinimizationEvaluations) {
      var index = 0;
      while (index < faults.length &&
          evaluations < options.maxMinimizationEvaluations) {
        final end = math.min(index + faultChunk, faults.length);
        final candidate = List<PlannedFault>.of(faults)
          ..removeRange(index, end);
        if (stillFails(actions, candidate)) {
          faults = candidate;
        } else {
          index = end;
        }
      }
      faultChunk = faultChunk ~/ 2;
    }

    final minimizedPlan = original.copyWith(actions: actions, faults: faults);
    if (!stillFails(actions, faults)) {
      return MinimalScenario(
        plan: original,
        evaluations: evaluations,
        originalActionCount: original.actions.length,
        originalFaultCount: original.faults.length,
      );
    }
    return MinimalScenario(
      plan: minimizedPlan,
      evaluations: evaluations,
      originalActionCount: original.actions.length,
      originalFaultCount: original.faults.length,
    );
  }
}

class _SimulationEngine {
  _SimulationEngine(this.plan, this.options) {
    for (var index = 0; index < plan.deviceIds.length; index++) {
      _devices.add(
        SimulatedDevice(
          deviceId: plan.deviceIds[index],
          storeId: plan.storeId,
          index: index,
          clock: clock,
        ),
      );
    }
    _deviceById = <String, SimulatedDevice>{
      for (final device in _devices) device.deviceId: device,
    };
    _network = VirtualNetwork(
      scheduler: scheduler,
      clock: clock,
      profile: plan.network,
      random: DeterministicRandom(mixSeed(plan.seed, 0x4E57)),
      isDeviceRunning: (deviceId) => _deviceById[deviceId]?.running ?? false,
      onMessage: _onMessage,
    );
    _network.setFaults(<NetworkFaultWindow>[
      for (final fault in plan.faults)
        if (fault.kind == PlannedFaultKind.partition ||
            fault.kind == PlannedFaultKind.isolation)
          NetworkFaultWindow(
            kind: fault.kind == PlannedFaultKind.partition
                ? NetworkFaultKind.partition
                : NetworkFaultKind.isolation,
            devices: fault.devices,
            startMs: fault.startMs,
            endMs: fault.endMs,
          ),
    ]);
  }

  final SimulationPlan plan;
  final SimulationOptions options;
  final VirtualClock clock = VirtualClock();
  late final SimulationScheduler scheduler = SimulationScheduler(clock: clock);
  late final List<SimulatedDevice> _devices = <SimulatedDevice>[];
  late final Map<String, SimulatedDevice> _deviceById;
  late final VirtualNetwork _network;
  late final DeterministicEventIdGenerator _idGenerator =
      DeterministicEventIdGenerator(seed: plan.seed);
  final List<OperationLogEntry> _operationLog = <OperationLogEntry>[];
  final SimulationStats _stats = SimulationStats();
  int _syncCounter = 0;

  SimulationReport run() {
    _scheduleCrashFaults();
    _scheduleActions();
    _drainScheduler();
    final preDifferences = _computeDifferences();
    _stats.convergenceRounds = _runConvergence();
    final postDifferences = _computeDifferences();
    final probe = _probeDuplicateImport();
    _stats.duplicateEventsIgnored = _devices.fold<int>(
      0,
      (sum, device) => sum + device.duplicateImportCount,
    );
    final failure = _checkInvariants(postDifferences, probe);
    return SimulationReport(
      seed: plan.seed,
      deviceCount: plan.deviceIds.length,
      durationMs: plan.durationMs,
      stats: _stats,
      networkStats: _network.stats,
      devices: _deviceSummaries(),
      preConvergenceDifferences: preDifferences,
      postConvergenceDifferences: postDifferences,
      operationLog: List<OperationLogEntry>.unmodifiable(_operationLog),
      failure: failure,
    );
  }

  void _scheduleCrashFaults() {
    for (final fault in plan.faults) {
      if (fault.kind != PlannedFaultKind.crash) {
        continue;
      }
      final device = _deviceById[fault.devices.first]!;
      scheduler.scheduleAt(fault.startMs, () {
        device.running = false;
        _recordRaw(
          fault.startMs,
          device.deviceId,
          'crash',
          OperationOutcome.applied,
        );
      });
      scheduler.scheduleAt(fault.endMs, () {
        device.running = true;
        _recordRaw(
          fault.endMs,
          device.deviceId,
          'recover',
          OperationOutcome.applied,
        );
      });
    }
  }

  void _scheduleActions() {
    _stats.plannedActions = plan.actions.length;
    for (final action in plan.actions) {
      scheduler.scheduleAt(action.timeMs, () => _executeAction(action));
    }
  }

  void _drainScheduler() {
    while (!scheduler.isEmpty) {
      final task = scheduler.popNext();
      clock.advanceTo(task.timeMs);
      task.task();
    }
  }

  void _executeAction(PlannedAction action) {
    final device = _deviceById[action.deviceId]!;
    if (!device.running) {
      _stats.skippedActions++;
      _record(action, OperationOutcome.skippedDeviceDown);
      return;
    }
    switch (action.kind) {
      case SimulationActionKind.sync:
        _executeSyncAction(action, device);
      case SimulationActionKind.manualImport:
        _executeManualImport(action, device);
      case SimulationActionKind.shiftOpen:
      case SimulationActionKind.shiftClose:
      case SimulationActionKind.productCreated:
      case SimulationActionKind.productUpdated:
      case SimulationActionKind.priceChanged:
      case SimulationActionKind.sale:
      case SimulationActionKind.returnSale:
      case SimulationActionKind.stockMove:
        _executeEventAction(action, device);
    }
  }

  void _executeEventAction(PlannedAction action, SimulatedDevice device) {
    final eventType = action.kind.eventType!;
    final event = device.appendEvent(
      type: eventType,
      payload: action.params,
      eventId: _idGenerator.next(
        timestamp: clock.now,
        deviceIndex: device.index,
      ),
    );
    _stats.eventsCreated++;
    _stats.executedActions++;
    _record(action, OperationOutcome.applied, eventId: event.eventId);
  }

  void _executeSyncAction(PlannedAction action, SimulatedDevice device) {
    final peerId = action.params['peer'];
    final peer = peerId is String ? _deviceById[peerId] : null;
    if (peer == null) {
      _stats.skippedActions++;
      _record(action, OperationOutcome.skippedInvalid, detail: 'missing peer');
      return;
    }
    final sessionId = 'sync-${_syncCounter++}';
    _stats.syncSessionsStarted++;
    _stats.executedActions++;
    _record(action, OperationOutcome.applied, detail: 'peer=$peerId');
    _network.send(
      from: device.deviceId,
      to: peer.deviceId,
      message: <String, Object?>{
        'type': 'sync.hello',
        'session_id': sessionId,
        'from_device': device.deviceId,
        'to_device': peer.deviceId,
        'vector': device.ledger.vector(),
      },
    );
  }

  void _executeManualImport(PlannedAction action, SimulatedDevice device) {
    final sourceId = action.params['source'];
    final source = sourceId is String ? _deviceById[sourceId] : null;
    if (source == null || !source.running) {
      _stats.skippedActions++;
      _record(
        action,
        OperationOutcome.skippedInvalid,
        detail: 'source unavailable',
      );
      return;
    }
    final events = source.ledger.allEvents();
    final inserted = device.importEvents(
      events,
      accept: options.hooks.acceptImportedEvent,
    );
    _stats.eventsImported += inserted;
    _stats.manualImports++;
    var detail = 'source=${source.deviceId} inserted=$inserted';
    if (action.params['duplicate'] == true) {
      _stats.duplicateImportRuns++;
      final duplicateInserted = device.importEvents(
        events,
        accept: options.hooks.acceptImportedEvent,
      );
      detail += ' duplicate_inserted=$duplicateInserted';
    }
    _stats.executedActions++;
    _record(action, OperationOutcome.applied, detail: detail);
  }

  void _onMessage(String from, String to, Map<String, Object?> message) {
    final type = message['type'];
    if (type == 'sync.hello') {
      _handleSyncHello(from, to, message);
    } else if (type == 'sync.events') {
      _handleSyncEvents(from, to, message);
    } else if (type == 'sync.done') {
      _stats.syncSessionsCompleted++;
    }
  }

  void _handleSyncHello(String from, String to, Map<String, Object?> message) {
    final target = _deviceById[to];
    if (target == null) {
      return;
    }
    final missing = target.ledger.eventsMissingFrom(
      _vectorFromJson(message['vector']),
    );
    _sendEvents(
      from: to,
      to: from,
      sessionId: _sessionId(message),
      events: missing,
      vector: target.ledger.vector(),
      finalMessage: false,
    );
  }

  void _handleSyncEvents(String from, String to, Map<String, Object?> message) {
    final target = _deviceById[to];
    if (target == null) {
      return;
    }
    final rawEvents = message['events'];
    if (rawEvents is! List) {
      return;
    }
    final inserted = target.importEvents(
      decodeEvents(rawEvents),
      accept: options.hooks.acceptImportedEvent,
    );
    _stats.eventsImported += inserted;
    if (message['final'] == true) {
      _network.send(
        from: to,
        to: from,
        message: <String, Object?>{
          'type': 'sync.done',
          'session_id': _sessionId(message),
          'from_device': to,
          'to_device': from,
        },
      );
      return;
    }
    final missing = target.ledger.eventsMissingFrom(
      _vectorFromJson(message['vector']),
    );
    _sendEvents(
      from: to,
      to: from,
      sessionId: _sessionId(message),
      events: missing,
      vector: target.ledger.vector(),
      finalMessage: true,
    );
  }

  void _sendEvents({
    required String from,
    required String to,
    required String sessionId,
    required List<LedgerEvent> events,
    required VersionVector vector,
    required bool finalMessage,
  }) {
    _network.send(
      from: from,
      to: to,
      message: <String, Object?>{
        'type': 'sync.events',
        'session_id': sessionId,
        'from_device': from,
        'to_device': to,
        'vector': vector,
        'events': events.map((event) => event.toJson()).toList(growable: false),
        'final': finalMessage,
      },
    );
  }

  String _sessionId(Map<String, Object?> message) {
    final value = message['session_id'];
    return value is String ? value : '';
  }

  VersionVector _vectorFromJson(Object? raw) {
    if (raw is! Map) {
      return <String, int>{};
    }
    final vector = <String, int>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is String && value is num) {
        vector[key] = value.toInt();
      }
    }
    return vector;
  }

  int _runConvergence() {
    for (final device in _devices) {
      device.running = true;
    }
    var rounds = 0;
    for (var round = 0; round < options.maxConvergenceRounds; round++) {
      rounds++;
      var changed = false;
      for (var leftIndex = 0; leftIndex < _devices.length; leftIndex++) {
        for (
          var rightIndex = leftIndex + 1;
          rightIndex < _devices.length;
          rightIndex++
        ) {
          final left = _devices[leftIndex];
          final right = _devices[rightIndex];
          final leftEvents = left.ledger.allEvents();
          final rightEvents = right.ledger.allEvents();
          final insertedLeft = left.importEvents(
            rightEvents,
            accept: options.hooks.acceptImportedEvent,
          );
          final insertedRight = right.importEvents(
            leftEvents,
            accept: options.hooks.acceptImportedEvent,
          );
          _stats.eventsImported += insertedLeft + insertedRight;
          if (insertedLeft + insertedRight > 0) {
            changed = true;
          }
        }
      }
      if (!changed) {
        break;
      }
    }
    return rounds;
  }

  List<EventSetDifference> _computeDifferences() {
    final differences = <EventSetDifference>[];
    final eventIds = <Set<String>>[
      for (final device in _devices) device.ledger.eventIds().toSet(),
    ];
    for (var leftIndex = 0; leftIndex < _devices.length; leftIndex++) {
      for (
        var rightIndex = leftIndex + 1;
        rightIndex < _devices.length;
        rightIndex++
      ) {
        final onlyInLeft =
            eventIds[leftIndex]
                .difference(eventIds[rightIndex])
                .toList(growable: false)
              ..sort();
        final onlyInRight =
            eventIds[rightIndex]
                .difference(eventIds[leftIndex])
                .toList(growable: false)
              ..sort();
        differences.add(
          EventSetDifference(
            left: _devices[leftIndex].deviceId,
            right: _devices[rightIndex].deviceId,
            onlyInLeft: onlyInLeft,
            onlyInRight: onlyInRight,
          ),
        );
      }
    }
    return differences;
  }

  List<DeviceEventSetSummary> _deviceSummaries() {
    return <DeviceEventSetSummary>[
      for (final device in _devices)
        DeviceEventSetSummary(
          deviceId: device.deviceId,
          eventCount: device.ledger.length,
          vector: device.ledger.vector(),
          contentHash: device.ledger.contentHash(),
        ),
    ];
  }

  _DuplicateImportProbe _probeDuplicateImport() {
    final reference = _devices.first.ledger.allEvents();
    final probe = SimulatedDevice(
      deviceId: 'recovery-probe',
      storeId: plan.storeId,
      index: 999,
      clock: clock,
    );
    final firstInserted = probe.importEvents(reference);
    final secondInserted = probe.importEvents(reference);
    _stats.duplicateImportProbeFirstInserted = firstInserted;
    _stats.duplicateImportProbeSecondInserted = secondInserted;
    return _DuplicateImportProbe(
      expectedEventCount: reference.length,
      firstInserted: firstInserted,
      secondInserted: secondInserted,
    );
  }

  SimulationFailure? _checkInvariants(
    List<EventSetDifference> differences,
    _DuplicateImportProbe probe,
  ) {
    final conflicts = <Map<String, Object?>>[];
    for (final device in _devices) {
      for (final conflict in device.ledger.conflicts) {
        conflicts.add(<String, Object?>{
          'device_id': device.deviceId,
          ...conflict.toJson(),
        });
      }
    }
    if (conflicts.isNotEmpty) {
      return SimulationFailure(
        invariant: 'sequence_conflict',
        message: '同一 (device_id, seq) 出现多个 event_id（首次冲突：${conflicts.first}）',
        details: <String, Object?>{'conflicts': conflicts},
      );
    }

    final union = <String, LedgerEvent>{};
    for (final device in _devices) {
      for (final event in device.ledger.allEvents()) {
        union[event.eventId] = event;
      }
    }
    final seqsByOrigin = <String, List<int>>{};
    for (final event in union.values) {
      seqsByOrigin.putIfAbsent(event.deviceId, () => <int>[]).add(event.seq);
    }
    for (final entry in seqsByOrigin.entries) {
      final seqs = entry.value..sort();
      for (var index = 0; index < seqs.length; index++) {
        if (seqs[index] != index + 1) {
          return SimulationFailure(
            invariant: 'sequence_gap',
            message:
                '设备 ${entry.key} 的本地 seq 不连续：期望 ${index + 1}，实际 ${seqs[index]}',
            details: <String, Object?>{'device_id': entry.key, 'seqs': seqs},
          );
        }
      }
    }

    final nonEmptyDifferences = differences
        .where((difference) => !difference.isEmpty)
        .toList(growable: false);
    if (nonEmptyDifferences.isNotEmpty) {
      return SimulationFailure(
        invariant: 'event_set_divergence',
        message: '最终收敛后仍有 ${nonEmptyDifferences.length} 对设备事件集合不一致',
        details: <String, Object?>{
          'differences': nonEmptyDifferences
              .map((difference) => difference.toJson())
              .toList(growable: false),
        },
      );
    }

    if (probe.firstInserted != probe.expectedEventCount ||
        probe.secondInserted != 0) {
      return SimulationFailure(
        invariant: 'duplicate_import_not_idempotent',
        message:
            '重复导入不幂等：首次=${probe.firstInserted}/${probe.expectedEventCount}，第二次=${probe.secondInserted}',
        details: <String, Object?>{
          'expected_event_count': probe.expectedEventCount,
          'first_inserted': probe.firstInserted,
          'second_inserted': probe.secondInserted,
        },
      );
    }

    return null;
  }

  void _record(
    PlannedAction action,
    OperationOutcome outcome, {
    String? eventId,
    String? detail,
  }) {
    _recordRaw(
      action.timeMs,
      action.deviceId,
      action.kind.wireName,
      outcome,
      eventId: eventId,
      detail: detail,
    );
  }

  void _recordRaw(
    int timeMs,
    String deviceId,
    String kind,
    OperationOutcome outcome, {
    String? eventId,
    String? detail,
  }) {
    _operationLog.add(
      OperationLogEntry(
        timeMs: timeMs,
        deviceId: deviceId,
        kind: kind,
        outcome: outcome,
        eventId: eventId,
        detail: detail,
      ),
    );
  }
}

class _DuplicateImportProbe {
  const _DuplicateImportProbe({
    required this.expectedEventCount,
    required this.firstInserted,
    required this.secondInserted,
  });

  final int expectedEventCount;
  final int firstInserted;
  final int secondInserted;
}

String encodeSimulationReport(SimulationReport report) =>
    const JsonEncoder.withIndent('  ').convert(report.toJson());
