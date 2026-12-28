import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/pairing/application/pairing_controller.dart';
import 'package:pos_app/features/pairing/data/pairing_repository.dart';
import 'package:pos_app/features/stock/application/stock_controller.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/services/sync/sqlite_sync_ledger.dart';
import 'package:pos_app/services/sync/sync_service.dart';
import 'package:pos_app/services/sync/sync_status_store.dart';

import '../data/sync_engine.dart';

/// 同步状态本地存储；测试可覆盖为内存实现。
final syncStatusStoreProvider = Provider<SyncStatusStore>(
  (Ref ref) => FileSyncStatusStore(),
);

/// 生产环境同步引擎：SQLite 账本 + WebSocket 传输。
final syncEngineProvider = FutureProvider<SyncEngine>((Ref ref) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  final PairingRepository pairingRepository = await ref.watch(
    pairingRepositoryProvider.future,
  );
  final PairingConfig pairingConfig = await pairingRepository.load();
  final SyncStatusStore statusStore = ref.watch(syncStatusStoreProvider);
  final SqliteProjectionStore projectionStore = await ref.watch(
    projectionStoreProvider.future,
  );
  final SyncEngine engine = SyncEngine(
    ledger: SqliteSyncLedger(
      eventStore: eventStore,
      projectionStore: projectionStore,
      onProjectionChanged: () {
        if (!ref.mounted) return;
        ref.invalidate(stockProvider);
        ref.invalidate(stockUnitsProvider);
        ref.invalidate(stockUnitPairsProvider);
        ref.invalidate(allStockUnitsProvider);
        ref.invalidate(allStockUnitPairsProvider);
      },
    ),
    deviceKeyPair: pairingConfig.identity.keyPair,
    statusStore: statusStore,
  );
  await engine.restoreStatuses();
  return engine;
});

/// 当前已配对设备列表。
final syncPairedDevicesProvider = FutureProvider<List<PairedDevice>>((
  Ref ref,
) async {
  final PairingState pairing = await ref.watch(
    pairingControllerProvider.future,
  );
  return pairing.pairedDevices;
});

/// 单台对端的展示快照。
final class SyncPeerView {
  const SyncPeerView({
    required this.device,
    required this.linkState,
    required this.lastAttemptAt,
    required this.lastSuccessAt,
    required this.consecutiveFailures,
    required this.lastError,
    required this.sinceLastSuccess,
    this.missingPeerEvents = 0,
    this.rejected = const <SyncRejectedEvent>[],
    this.syncGaps = const <SyncSeqGap>[],
  });

  final PairedDevice device;
  final SyncLinkState linkState;
  final DateTime? lastAttemptAt;
  final DateTime? lastSuccessAt;
  final int consecutiveFailures;
  final String? lastError;

  /// 距最近一次成功同步的时长；从未成功时为 null。
  final Duration? sinceLastSuccess;

  /// 最近一次不完整同步的缺口事件数。
  final int missingPeerEvents;

  /// 最近一次同步被拒绝的事件明细。
  final List<SyncRejectedEvent> rejected;

  /// 本端账本中该设备已知的事件序号缺口。
  final List<SyncSeqGap> syncGaps;
}

/// 一次“同步全部设备”的结果汇总。
final class SyncAllSummary {
  const SyncAllSummary({
    required this.success,
    required this.incomplete,
    required this.failed,
  });

  final int success;
  final int incomplete;
  final int failed;
}

/// 同步状态页数据：每台设备独立的状态集合。
final class SyncStatusState {
  const SyncStatusState({
    required this.peers,
    required this.syncingPeerIds,
    required this.now,
    required this.freshFor,
  });

  final List<SyncPeerView> peers;
  final Set<String> syncingPeerIds;
  final DateTime now;
  final Duration freshFor;

  bool isSyncing(String deviceId) => syncingPeerIds.contains(deviceId);

  SyncStatusState withSyncing(Set<String> ids) {
    return SyncStatusState(
      peers: peers,
      syncingPeerIds: ids,
      now: now,
      freshFor: freshFor,
    );
  }
}

/// 同步状态控制器：组合配对设备与同步引擎状态，并驱动手动同步。
class SyncStatusController extends AsyncNotifier<SyncStatusState> {
  static const Duration refreshInterval = Duration(seconds: 30);

  SyncEngine? _engine;
  List<PairedDevice> _devices = const <PairedDevice>[];
  Timer? _refreshTimer;

  @override
  Future<SyncStatusState> build() async {
    final SyncEngine engine = await ref.watch(syncEngineProvider.future);
    final List<PairedDevice> devices = await ref.watch(
      syncPairedDevicesProvider.future,
    );
    _engine = engine;
    _devices = devices;
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(
      refreshInterval,
      (Timer timer) => _refresh(),
    );
    ref.onDispose(() {
      _refreshTimer?.cancel();
      _refreshTimer = null;
    });
    return _compose(engine, devices, const <String>{});
  }

  /// 手动触发单台设备的同步；返回 null 表示未能同步（原因见状态）。
  Future<SyncResult?> syncPeer(String deviceId) async {
    final SyncEngine? engine = _engine;
    final SyncStatusState? current = state.value;
    if (engine == null || current == null) {
      return null;
    }
    if (current.isSyncing(deviceId)) {
      return null;
    }
    SyncPeerView? view;
    for (final SyncPeerView peer in current.peers) {
      if (peer.device.deviceId == deviceId) {
        view = peer;
        break;
      }
    }
    if (view == null) {
      return null;
    }
    state = AsyncData(
      current.withSyncing(<String>{...current.syncingPeerIds, deviceId}),
    );
    try {
      return await engine.syncPeer(view.device);
    } on Object {
      return null;
    } finally {
      final SyncStatusState? latest = state.value;
      if (latest != null) {
        state = AsyncData(
          _compose(engine, _devices, <String>{
            for (final String id in latest.syncingPeerIds)
              if (id != deviceId) id,
          }),
        );
      }
    }
  }

  /// 依次同步全部已配对设备，并按结果汇总成功/不完整/失败台数。
  Future<SyncAllSummary> syncAll() async {
    final SyncStatusState? current = state.value;
    if (current == null) {
      return const SyncAllSummary(success: 0, incomplete: 0, failed: 0);
    }
    var success = 0;
    var incomplete = 0;
    var failed = 0;
    for (final SyncPeerView peer in current.peers) {
      final SyncResult? result = await syncPeer(peer.device.deviceId);
      if (result == null) {
        failed++;
      } else if (result.complete && result.rejected.isEmpty) {
        success++;
      } else {
        incomplete++;
      }
    }
    return SyncAllSummary(
      success: success,
      incomplete: incomplete,
      failed: failed,
    );
  }

  void _refresh() {
    final SyncEngine? engine = _engine;
    final SyncStatusState? current = state.value;
    if (engine == null || current == null) {
      return;
    }
    state = AsyncData(_compose(engine, _devices, current.syncingPeerIds));
  }

  SyncStatusState _compose(
    SyncEngine engine,
    List<PairedDevice> devices,
    Set<String> syncingPeerIds,
  ) {
    final DateTime now = engine.now();
    final Map<String, List<SyncSeqGap>> gapRanges = engine.gapRanges();
    return SyncStatusState(
      peers: <SyncPeerView>[
        for (final PairedDevice device in devices)
          _viewFor(engine, device, now, gapRanges[device.deviceId]),
      ],
      syncingPeerIds: Set<String>.unmodifiable(syncingPeerIds),
      now: now,
      freshFor: engine.freshFor,
    );
  }

  SyncPeerView _viewFor(
    SyncEngine engine,
    PairedDevice device,
    DateTime now,
    List<SyncSeqGap>? syncGaps,
  ) {
    final SyncPeerStatus status = engine.statusFor(device.deviceId);
    final DateTime? lastSuccessAt = status.lastSuccessAt;
    return SyncPeerView(
      device: device,
      linkState: status.stateAt(now: now, freshFor: engine.freshFor),
      lastAttemptAt: status.lastAttemptAt,
      lastSuccessAt: lastSuccessAt,
      consecutiveFailures: status.consecutiveFailures,
      lastError: status.lastError,
      missingPeerEvents: status.lastMissingPeerEvents,
      rejected: status.lastRejected,
      syncGaps: syncGaps ?? const <SyncSeqGap>[],
      sinceLastSuccess: lastSuccessAt == null
          ? null
          : now.difference(lastSuccessAt),
    );
  }
}

final syncStatusControllerProvider =
    AsyncNotifierProvider<SyncStatusController, SyncStatusState>(
      SyncStatusController.new,
    );
