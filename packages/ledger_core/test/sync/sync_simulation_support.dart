import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';

import 'sync_test_support.dart';

/// 同步会话的传输故障模式。
enum SyncTransportFaultMode {
  /// 不注入任何传输故障。
  none,

  /// 按确定性随机为每个会话注入断线与乱序/重复投递。
  deterministicRandom,

  /// 所有会话都注入批次乱序与事件重复。
  reorder,

  /// 所有会话都在前几次接收后断线。
  disconnect,
}

/// 单个模拟设备的同步状态。
final class SyncSimulationDevice {
  SyncSimulationDevice({
    required this.deviceId,
    required this.storeId,
    required this.index,
    required this.clock,
  }) : ledger = MemorySyncLedger(storeId: storeId, deviceId: deviceId);

  final String deviceId;
  final String storeId;
  final int index;
  final VirtualClock clock;
  final MemorySyncLedger ledger;

  bool snapshotRestored = false;
}

/// 拒绝导入事件时返回 true 表示丢弃该事件。
typedef SyncEventFilter =
    bool Function(SyncSimulationDevice device, LedgerEvent event);

/// 同步模拟运行参数。
final class SyncSimulationOptions {
  const SyncSimulationOptions({
    this.batchSize = 17,
    this.maxConvergenceRounds = 8,
    this.faultMode = SyncTransportFaultMode.deterministicRandom,
    this.snapshotPolicy = SyncSnapshotPolicy.disabled,
    this.rejectImportedEvent,
  });

  final int batchSize;
  final int maxConvergenceRounds;
  final SyncTransportFaultMode faultMode;
  final SyncSnapshotPolicy snapshotPolicy;
  final SyncEventFilter? rejectImportedEvent;
}

/// 同步模拟统计。
final class SyncSimulationStats {
  int plannedActions = 0;
  int executedActions = 0;
  int skippedActions = 0;
  int eventsCreated = 0;
  int eventsImported = 0;
  int syncSessionsStarted = 0;
  int syncSessionsCompleted = 0;
  int syncSessionsFailed = 0;
  int syncSessionsIncomplete = 0;
  int syncSkippedOffline = 0;
  int injectedTransportFailures = 0;
  int reorderedSessions = 0;
  int duplicateEvents = 0;
  int manualImports = 0;
  int duplicateImportRuns = 0;
  int duplicateImportInserted = 0;
  int convergenceRounds = 0;
  int snapshotsApplied = 0;

  Map<String, Object?> toJson() => <String, Object?>{
    'planned_actions': plannedActions,
    'executed_actions': executedActions,
    'skipped_actions': skippedActions,
    'events_created': eventsCreated,
    'events_imported': eventsImported,
    'sync_sessions_started': syncSessionsStarted,
    'sync_sessions_completed': syncSessionsCompleted,
    'sync_sessions_failed': syncSessionsFailed,
    'sync_sessions_incomplete': syncSessionsIncomplete,
    'sync_skipped_offline': syncSkippedOffline,
    'injected_transport_failures': injectedTransportFailures,
    'reordered_sessions': reorderedSessions,
    'duplicate_events': duplicateEvents,
    'manual_imports': manualImports,
    'duplicate_import_runs': duplicateImportRuns,
    'duplicate_import_inserted': duplicateImportInserted,
    'convergence_rounds': convergenceRounds,
    'snapshots_applied': snapshotsApplied,
  };
}

/// 单台设备的账目核对摘要。
final class SyncDeviceReconciliation {
  const SyncDeviceReconciliation({
    required this.deviceId,
    required this.eventCount,
    required this.vector,
    required this.eventSetFingerprint,
    required this.projectionFingerprint,
    required this.sales,
    required this.stockLevels,
  });

  final String deviceId;
  final int eventCount;
  final Map<String, int> vector;
  final String eventSetFingerprint;
  final String projectionFingerprint;
  final SalesSummary sales;
  final Map<String, num> stockLevels;

  Map<String, Object?> toJson() => <String, Object?>{
    'device_id': deviceId,
    'event_count': eventCount,
    'vector': vector,
    'event_set_fingerprint': eventSetFingerprint,
    'projection_fingerprint': projectionFingerprint,
    'sales': <String, Object?>{
      'gross_sales': sales.grossSales.toYuan(),
      'returns_total': sales.returnsTotal.toYuan(),
      'voids_total': sales.voidsTotal.toYuan(),
      'net_sales': sales.netSales.toYuan(),
      'sale_count': sales.saleCount,
      'return_count': sales.returnCount,
      'void_count': sales.voidCount,
      'payment_totals': <String, Object?>{
        for (final entry in sales.paymentTotals.entries)
          entry.key: entry.value.toYuan(),
      },
    },
    'stock_levels': stockLevels,
  };
}

/// 两台设备之间的账目差异。
final class SyncDeviceDifference {
  const SyncDeviceDifference({
    required this.left,
    required this.right,
    required this.onlyInLeft,
    required this.onlyInRight,
    required this.projectionMatches,
    required this.vectorMatches,
  });

  final String left;
  final String right;
  final List<String> onlyInLeft;
  final List<String> onlyInRight;
  final bool projectionMatches;
  final bool vectorMatches;

  bool get isEmpty =>
      onlyInLeft.isEmpty &&
      onlyInRight.isEmpty &&
      projectionMatches &&
      vectorMatches;

  Map<String, Object?> toJson() => <String, Object?>{
    'left': left,
    'right': right,
    'only_in_left': onlyInLeft,
    'only_in_right': onlyInRight,
    'projection_matches': projectionMatches,
    'vector_matches': vectorMatches,
  };
}

/// 同步模拟的不变量失败。
final class SyncSimulationFailure {
  const SyncSimulationFailure({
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

/// 一次同步模拟的完整报告，包含账目核对与失败复现信息。
final class SyncSimulationReport {
  SyncSimulationReport({
    required this.plan,
    required this.stats,
    required this.devices,
    required this.differences,
    this.failure,
  });

  final SimulationPlan plan;
  final SyncSimulationStats stats;
  final List<SyncDeviceReconciliation> devices;
  final List<SyncDeviceDifference> differences;
  final SyncSimulationFailure? failure;

  int get seed => plan.seed;

  int get deviceCount => plan.deviceIds.length;

  bool get passed => failure == null;

  /// 账目核对是否无差异。
  bool get reconciliationPassed =>
      differences.every((difference) => difference.isEmpty);

  Map<String, Object?> toJson() => <String, Object?>{
    'seed': seed,
    'device_count': deviceCount,
    'passed': passed,
    'stats': stats.toJson(),
    'reconciliation': <String, Object?>{
      'passed': reconciliationPassed,
      'devices': devices
          .map((device) => device.toJson())
          .toList(growable: false),
      'differences': differences
          .map((difference) => difference.toJson())
          .toList(growable: false),
    },
    if (failure != null) 'failure': failure!.toJson(),
    'reproduction': <String, Object?>{'seed': seed, 'plan': plan.toJson()},
  };
}

/// 把同步模拟报告编码为 JSON。
String encodeSyncSimulationReport(SyncSimulationReport report) =>
    const JsonEncoder.withIndent('  ').convert(report.toJson());

/// 基于真实同步协议与确定性模拟器的多设备同步运行器。
///
/// 设备使用 [MemorySyncLedger] 作为事件账本，业务事件按 [SimulationPlan]
/// 的确定性动作生成；同步动作通过 [SyncClient]/[SyncServerSession] 执行，
/// 并与虚拟时钟、分区/隔离/崩溃故障窗口对齐。结束后执行全量收敛同步并
/// 输出账目核对报告。
final class SyncSimulationRunner {
  SyncSimulationRunner({this.options = const SyncSimulationOptions()});

  final SyncSimulationOptions options;

  Future<SyncSimulationReport> run(SimulationPlan plan) async {
    final clock = VirtualClock();
    final random = DeterministicRandom(mixSeed(plan.seed, 0x53594D31));
    final idGenerator = DeterministicEventIdGenerator(seed: plan.seed);
    final devices = <SyncSimulationDevice>[
      for (var index = 0; index < plan.deviceIds.length; index++)
        SyncSimulationDevice(
          deviceId: plan.deviceIds[index],
          storeId: plan.storeId,
          index: index,
          clock: clock,
        ),
    ];
    final deviceById = <String, SyncSimulationDevice>{
      for (final device in devices) device.deviceId: device,
    };
    final syncLedgers = <String, SyncLedger>{
      for (final device in devices)
        device.deviceId: _FilteringSyncLedger(
          device,
          options.rejectImportedEvent,
        ),
    };
    final stats = SyncSimulationStats()..plannedActions = plan.actions.length;
    var sessionCounter = 0;

    for (final action in plan.actions) {
      clock.advanceTo(action.timeMs);
      final device = deviceById[action.deviceId];
      if (device == null) {
        stats.skippedActions++;
        continue;
      }
      if (!_isDeviceRunning(plan, device.deviceId, action.timeMs)) {
        stats.skippedActions++;
        continue;
      }
      switch (action.kind) {
        case SimulationActionKind.sync:
          final peerId = action.params['peer'];
          final peer = peerId is String ? deviceById[peerId] : null;
          if (peer == null ||
              !_isDeviceRunning(plan, peer.deviceId, action.timeMs)) {
            stats.skippedActions++;
            continue;
          }
          if (_isBlocked(plan, device.deviceId, peer.deviceId, action.timeMs)) {
            stats.syncSkippedOffline++;
            continue;
          }
          await _runSyncSession(
            server: peer,
            client: device,
            serverLedger: syncLedgers[peer.deviceId]!,
            clientLedger: syncLedgers[device.deviceId]!,
            random: random,
            sessionId: 'sync-sim-${plan.seed}-${sessionCounter++}',
            stats: stats,
            allowFaultInjection: true,
            snapshotPolicy: options.snapshotPolicy,
          );
          stats.executedActions++;
        case SimulationActionKind.manualImport:
          final sourceId = action.params['source'];
          final source = sourceId is String ? deviceById[sourceId] : null;
          if (source == null ||
              !_isDeviceRunning(plan, source.deviceId, action.timeMs)) {
            stats.skippedActions++;
            continue;
          }
          final events = source.ledger.events;
          stats.eventsImported += _importEvents(
            device,
            events,
            options.rejectImportedEvent,
          );
          stats.manualImports++;
          if (action.params['duplicate'] == true) {
            stats.duplicateImportRuns++;
            stats.duplicateImportInserted += _importEvents(
              device,
              events,
              options.rejectImportedEvent,
            );
          }
          stats.executedActions++;
        case SimulationActionKind.shiftOpen:
        case SimulationActionKind.shiftClose:
        case SimulationActionKind.productCreated:
        case SimulationActionKind.productUpdated:
        case SimulationActionKind.priceChanged:
        case SimulationActionKind.sale:
        case SimulationActionKind.returnSale:
        case SimulationActionKind.stockMove:
          _appendLocalEvent(device, action, idGenerator);
          stats.eventsCreated++;
          stats.executedActions++;
      }
    }

    final preDifferences = _computeDifferences(devices);
    stats.convergenceRounds = await _runConvergence(
      devices: devices,
      syncLedgers: syncLedgers,
      random: random,
      sessionCounterStart: sessionCounter,
      stats: stats,
    );
    final differences = _computeDifferences(devices);
    final failure = _checkInvariants(
      plan: plan,
      devices: devices,
      stats: stats,
      preDifferences: preDifferences,
      differences: differences,
    );
    return SyncSimulationReport(
      plan: plan,
      stats: stats,
      devices: <SyncDeviceReconciliation>[
        for (final device in devices) _summarizeDevice(device),
      ],
      differences: differences,
      failure: failure,
    );
  }

  void _appendLocalEvent(
    SyncSimulationDevice device,
    PlannedAction action,
    DeterministicEventIdGenerator idGenerator,
  ) {
    final type = action.kind.eventType;
    if (type == null) {
      throw StateError('action ${action.kind.wireName} is not an event action');
    }
    final now = device.clock.now;
    final sequence = (device.ledger.currentVector()[device.deviceId] ?? 0) + 1;
    final event = LedgerEvent.create(
      storeId: device.storeId,
      deviceId: device.deviceId,
      seq: sequence,
      type: type,
      payload: action.params,
      eventId: idGenerator.next(timestamp: now, deviceIndex: device.index),
      hlc: Hlc.now(
        deviceId: device.deviceId,
        previous: device.ledger.currentHlcWatermark(),
        now: now,
      ),
      now: now,
    );
    device.ledger.appendBatch(<LedgerEvent>[event]);
  }

  int _importEvents(
    SyncSimulationDevice target,
    Iterable<LedgerEvent> events,
    SyncEventFilter? reject,
  ) {
    var inserted = 0;
    for (final event in events) {
      if (reject != null && reject(target, event)) {
        continue;
      }
      inserted += target.ledger.appendBatch(<LedgerEvent>[event]);
    }
    return inserted;
  }

  Future<void> _runSyncSession({
    required SyncSimulationDevice server,
    required SyncSimulationDevice client,
    required SyncLedger serverLedger,
    required SyncLedger clientLedger,
    required DeterministicRandom random,
    required String sessionId,
    required SyncSimulationStats stats,
    required bool allowFaultInjection,
    required SyncSnapshotPolicy snapshotPolicy,
  }) async {
    stats.syncSessionsStarted++;
    final pair = MemoryChannelPair();
    final serverFuture = SyncServerSession(
      ledger: serverLedger,
      batchSize: options.batchSize,
      timeout: const Duration(seconds: 10),
      snapshotPolicy: snapshotPolicy,
    ).serve(pair.server);

    SyncMessageChannel channel = pair.client;
    var injectedFailure = false;
    var injectedReorder = false;
    if (allowFaultInjection &&
        options.faultMode != SyncTransportFaultMode.none) {
      final mode = _resolveFaultMode(options.faultMode, random);
      switch (mode) {
        case SyncTransportFaultMode.disconnect:
          channel = FailAfterReceiveChannel(
            channel,
            failAfter: 1 + random.nextInt(4),
          );
          injectedFailure = true;
        case SyncTransportFaultMode.reorder:
          channel = ReorderingReceiveChannel(channel);
          injectedReorder = true;
        case SyncTransportFaultMode.none:
        case SyncTransportFaultMode.deterministicRandom:
          break;
      }
    }
    if (injectedFailure) {
      stats.injectedTransportFailures++;
    }
    if (injectedReorder) {
      stats.reorderedSessions++;
    }

    try {
      final result = await SyncClient(
        ledger: clientLedger,
        batchSize: options.batchSize,
        timeout: const Duration(seconds: 10),
        sessionIdFactory: () => sessionId,
      ).sync(channel);
      stats.syncSessionsCompleted++;
      if (!result.complete) {
        stats.syncSessionsIncomplete++;
      }
      stats.eventsImported += result.received;
      stats.duplicateEvents += result.duplicateEvents;
      if (result.snapshotApplied) {
        stats.snapshotsApplied++;
      }
    } on SyncException {
      stats.syncSessionsFailed++;
    } finally {
      await serverFuture;
    }
  }

  SyncTransportFaultMode _resolveFaultMode(
    SyncTransportFaultMode configured,
    DeterministicRandom random,
  ) {
    if (configured != SyncTransportFaultMode.deterministicRandom) {
      return configured;
    }
    final roll = random.nextDouble();
    if (roll < 0.2) {
      return SyncTransportFaultMode.disconnect;
    }
    if (roll < 0.4) {
      return SyncTransportFaultMode.reorder;
    }
    return SyncTransportFaultMode.none;
  }

  Future<int> _runConvergence({
    required List<SyncSimulationDevice> devices,
    required Map<String, SyncLedger> syncLedgers,
    required DeterministicRandom random,
    required int sessionCounterStart,
    required SyncSimulationStats stats,
  }) async {
    var sessions = sessionCounterStart;
    var rounds = 0;
    for (var round = 0; round < options.maxConvergenceRounds; round++) {
      rounds++;
      final before = <Map<String, int>>[
        for (final device in devices)
          Map<String, int>.from(device.ledger.currentVector()),
      ];
      for (var leftIndex = 0; leftIndex < devices.length; leftIndex++) {
        for (
          var rightIndex = leftIndex + 1;
          rightIndex < devices.length;
          rightIndex++
        ) {
          await _runSyncSession(
            server: devices[rightIndex],
            client: devices[leftIndex],
            serverLedger: syncLedgers[devices[rightIndex].deviceId]!,
            clientLedger: syncLedgers[devices[leftIndex].deviceId]!,
            random: random,
            sessionId:
                'sync-converge-${devices[leftIndex].deviceId}'
                '-${devices[rightIndex].deviceId}-${sessions++}',
            stats: stats,
            allowFaultInjection: false,
            snapshotPolicy: SyncSnapshotPolicy.disabled,
          );
        }
      }
      var changed = false;
      for (var index = 0; index < devices.length; index++) {
        final after = devices[index].ledger.currentVector();
        if (!_mapEquals(before[index], after)) {
          changed = true;
          break;
        }
      }
      if (!changed) {
        break;
      }
    }
    return rounds;
  }

  List<SyncDeviceDifference> _computeDifferences(
    List<SyncSimulationDevice> devices,
  ) {
    final summaries = <String, SyncDeviceReconciliation>{
      for (final device in devices) device.deviceId: _summarizeDevice(device),
    };
    final differences = <SyncDeviceDifference>[];
    for (var leftIndex = 0; leftIndex < devices.length; leftIndex++) {
      for (
        var rightIndex = leftIndex + 1;
        rightIndex < devices.length;
        rightIndex++
      ) {
        final left = devices[leftIndex];
        final right = devices[rightIndex];
        final leftIds = left.ledger.events
            .map((event) => event.eventId)
            .toSet();
        final rightIds = right.ledger.events
            .map((event) => event.eventId)
            .toSet();
        final onlyInLeft = leftIds.difference(rightIds).toList()..sort();
        final onlyInRight = rightIds.difference(leftIds).toList()..sort();
        final leftSummary = summaries[left.deviceId]!;
        final rightSummary = summaries[right.deviceId]!;
        differences.add(
          SyncDeviceDifference(
            left: left.deviceId,
            right: right.deviceId,
            onlyInLeft: onlyInLeft,
            onlyInRight: onlyInRight,
            projectionMatches:
                leftSummary.projectionFingerprint ==
                rightSummary.projectionFingerprint,
            vectorMatches: _mapEquals(
              left.ledger.currentVector(),
              right.ledger.currentVector(),
            ),
          ),
        );
      }
    }
    return differences;
  }

  SyncDeviceReconciliation _summarizeDevice(SyncSimulationDevice device) {
    // 账目核对以全量事件重建为准；MemorySyncLedger 的缓存投影在增量
    // 追加多轮批次后可能与全量重放存在差异。快照恢复的设备没有完整
    // 事件历史，只能使用快照基线投影。
    final projection = device.snapshotRestored
        ? device.ledger.projection
        : LedgerProjection.rebuild(device.ledger.events);
    return SyncDeviceReconciliation(
      deviceId: device.deviceId,
      eventCount: device.ledger.eventCount,
      vector: Map<String, int>.unmodifiable(device.ledger.currentVector()),
      eventSetFingerprint: _eventSetFingerprint(device.ledger.events),
      projectionFingerprint: projection.snapshot().contentHash,
      sales: projection.sales.summary,
      stockLevels: Map<String, num>.unmodifiable(
        projection.inventory.stockLevels,
      ),
    );
  }

  SyncSimulationFailure? _checkInvariants({
    required SimulationPlan plan,
    required List<SyncSimulationDevice> devices,
    required SyncSimulationStats stats,
    required List<SyncDeviceDifference> preDifferences,
    required List<SyncDeviceDifference> differences,
  }) {
    final conflicts = <Map<String, Object?>>[
      for (final device in devices)
        for (final conflict in device.ledger.conflicts)
          <String, Object?>{'device_id': device.deviceId, ...conflict.toJson()},
    ];
    if (conflicts.isNotEmpty) {
      return SyncSimulationFailure(
        invariant: 'sequence_conflict',
        message: '同一 (device_id, seq) 出现多个 event_id（首次冲突：${conflicts.first}）',
        details: <String, Object?>{'conflicts': conflicts},
      );
    }

    final union = <String, LedgerEvent>{};
    for (final device in devices) {
      for (final event in device.ledger.events) {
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
          return SyncSimulationFailure(
            invariant: 'sequence_gap',
            message:
                '设备 ${entry.key} 的本地 seq 不连续：期望 ${index + 1}，实际 ${seqs[index]}',
            details: <String, Object?>{'device_id': entry.key, 'seqs': seqs},
          );
        }
      }
    }

    final projectionDivergences = differences
        .where((difference) => !difference.projectionMatches)
        .toList(growable: false);
    if (stats.syncSessionsIncomplete > 0) {
      return SyncSimulationFailure(
        invariant: 'incomplete_sync',
        message: '${stats.syncSessionsIncomplete} 个同步会话未能完整拉取对端事件',
        details: <String, Object?>{
          'incomplete_sessions': stats.syncSessionsIncomplete,
          'seed': plan.seed,
        },
      );
    }
    if (projectionDivergences.isNotEmpty) {
      return SyncSimulationFailure(
        invariant: 'ledger_divergence',
        message: '最终收敛后仍有 ${projectionDivergences.length} 对设备账目投影不一致',
        details: <String, Object?>{
          'differences': projectionDivergences
              .map((difference) => difference.toJson())
              .toList(growable: false),
          'pre_convergence_differences': preDifferences
              .map((difference) => difference.toJson())
              .toList(growable: false),
        },
      );
    }

    if (stats.snapshotsApplied == 0) {
      final eventSetDivergences = differences
          .where(
            (difference) =>
                difference.onlyInLeft.isNotEmpty ||
                difference.onlyInRight.isNotEmpty,
          )
          .toList(growable: false);
      if (eventSetDivergences.isNotEmpty) {
        return SyncSimulationFailure(
          invariant: 'event_set_divergence',
          message: '最终收敛后仍有 ${eventSetDivergences.length} 对设备事件集合不一致',
          details: <String, Object?>{
            'differences': eventSetDivergences
                .map((difference) => difference.toJson())
                .toList(growable: false),
            'seed': plan.seed,
          },
        );
      }
    }

    if (stats.duplicateImportInserted != 0) {
      return SyncSimulationFailure(
        invariant: 'duplicate_import_not_idempotent',
        message: '重复导入不幂等：第二次导入新增 ${stats.duplicateImportInserted} 条事件',
        details: <String, Object?>{
          'duplicate_import_inserted': stats.duplicateImportInserted,
        },
      );
    }
    return null;
  }
}

/// 包装 [SyncLedger]，按故障注入过滤远端事件。
final class _FilteringSyncLedger implements SyncLedger {
  _FilteringSyncLedger(this.device, this.reject);

  final SyncSimulationDevice device;
  final SyncEventFilter? reject;

  @override
  String get storeId => device.ledger.storeId;

  @override
  String get deviceId => device.ledger.deviceId;

  @override
  VersionVector currentVector() => device.ledger.currentVector();

  @override
  VersionVector contiguousVector() => device.ledger.contiguousVector();

  @override
  Map<String, List<SyncSeqGap>> gapRanges() => device.ledger.gapRanges();

  @override
  Hlc? currentHlcWatermark() => device.ledger.currentHlcWatermark();

  @override
  List<LedgerEvent> eventsAfter(VersionVector vector, {int limit = 500}) =>
      device.ledger.eventsAfter(vector, limit: limit);

  @override
  List<LedgerEvent> eventsInRanges(
    Map<String, List<SyncSeqGap>> ranges, {
    int limit = 500,
  }) => device.ledger.eventsInRanges(ranges, limit: limit);

  @override
  int appendBatch(Iterable<LedgerEvent> events) {
    final reject = this.reject;
    if (reject == null) {
      return device.ledger.appendBatch(events);
    }
    var inserted = 0;
    for (final event in events) {
      if (reject(device, event)) {
        continue;
      }
      inserted += device.ledger.appendBatch(<LedgerEvent>[event]);
    }
    return inserted;
  }

  @override
  LedgerProjectionSnapshot? latestSnapshot() => device.ledger.latestSnapshot();

  @override
  void restoreSnapshot(LedgerProjectionSnapshot snapshot) {
    device.snapshotRestored = true;
    device.ledger.restoreSnapshot(snapshot);
  }
}

bool _isDeviceRunning(SimulationPlan plan, String deviceId, int timeMs) {
  for (final fault in plan.faults) {
    if (fault.kind != PlannedFaultKind.crash) {
      continue;
    }
    if (fault.devices.contains(deviceId) &&
        timeMs >= fault.startMs &&
        timeMs < fault.endMs) {
      return false;
    }
  }
  return true;
}

bool _isBlocked(SimulationPlan plan, String left, String right, int timeMs) {
  for (final fault in plan.faults) {
    if (timeMs < fault.startMs || timeMs >= fault.endMs) {
      continue;
    }
    switch (fault.kind) {
      case PlannedFaultKind.partition:
        if (fault.devices.length == 2 &&
            ((fault.devices[0] == left && fault.devices[1] == right) ||
                (fault.devices[0] == right && fault.devices[1] == left))) {
          return true;
        }
      case PlannedFaultKind.isolation:
        if (fault.devices.contains(left) || fault.devices.contains(right)) {
          return true;
        }
      case PlannedFaultKind.crash:
        continue;
    }
  }
  return false;
}

bool _mapEquals(Map<String, int> left, Map<String, int> right) {
  if (left.length != right.length) {
    return false;
  }
  for (final entry in left.entries) {
    if (right[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

String _eventSetFingerprint(Iterable<LedgerEvent> events) {
  final entries = <String>[
    for (final event in events)
      '${event.eventId}|${event.deviceId}|${event.seq}|${event.type}',
  ]..sort();
  var hash = 0x811C9DC5;
  for (final entry in entries) {
    for (final codeUnit in entry.codeUnits) {
      hash ^= codeUnit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    hash ^= 0x1F;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}
