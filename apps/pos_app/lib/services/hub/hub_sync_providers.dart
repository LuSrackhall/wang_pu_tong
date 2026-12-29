import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../app/ledger/ledger_providers.dart';
import '../../features/pairing/application/pairing_controller.dart';
import '../../features/pairing/data/pairing_repository.dart';
import '../../features/settings/application/store_role_controller.dart';
import '../../features/settings/data/store_config_repository.dart';
import '../../features/stock/application/stock_controller.dart';
import '../../features/stock/data/stock_repository_provider.dart';
import '../sync/server_authoritative_sync_ledger.dart';
import '../sync/sqlite_sync_ledger.dart';
import '../sync/sync_status_store.dart';
import 'hub_sync_client.dart';
import 'hub_sync_coordinator.dart';

/// 店主机服务端账本：投影派生量只走事件账本，避免与客户端共享投影表互串。
final hubSyncLedgerProvider = FutureProvider<SyncLedger>((Ref ref) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  final projectionStore = await ref.watch(projectionStoreProvider.future);
  return ServerAuthoritativeSyncLedger(
    eventStore: eventStore,
    delegate: SqliteSyncLedger(
      eventStore: eventStore,
      projectionStore: projectionStore,
    ),
  );
});

/// 店主机档终端侧客户端账本：与业务仓储共享同一个投影存储实例。
final hubSyncClientLedgerProvider = FutureProvider<SyncLedger>((Ref ref) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  final projectionStore = await ref.watch(projectionStoreProvider.future);
  return SqliteSyncLedger(
    eventStore: eventStore,
    projectionStore: projectionStore,
    onProjectionChanged: () {
      if (!ref.mounted) return;
      ref.invalidate(stockProvider);
      ref.read(stockProvider.notifier).build();
      ref.invalidate(stockUnitsProvider);
      ref.invalidate(stockUnitPairsProvider);
      ref.invalidate(allStockUnitsProvider);
      ref.invalidate(allStockUnitPairsProvider);
    },
  );
});

/// 店主机服务端监听端口；测试可覆盖为 0 使用临时端口。
final hubSyncServerPortProvider = Provider<int>(
  (Ref ref) => ManualPeerAddress.defaultPort,
);

/// 店主机同步状态本地存储；测试可覆盖为内存实现。
final hubSyncStatusStoreProvider = Provider<SyncStatusStore>(
  (Ref ref) => FileSyncStatusStore(relativePath: 'sync/hub_sync_status.json'),
);

/// 店主机档后台同步控制器。
class HubSyncController extends AsyncNotifier<HubSyncStatus> {
  HubSyncCoordinator? _coordinator;
  StreamSubscription<StoreConfig>? _subscription;
  bool _active = true;
  bool _built = false;

  @override
  Future<HubSyncStatus> build() async {
    _active = true;
    final StoreConfigRepository repository = await ref.watch(
      storeConfigRepositoryProvider.future,
    );
    final SyncLedger ledger = await ref.watch(hubSyncLedgerProvider.future);
    final SyncLedger clientLedger = await ref.watch(
      hubSyncClientLedgerProvider.future,
    );
    final int port = ref.watch(hubSyncServerPortProvider);
    final presenceServer = ref.watch(storeHostPresenceServerProvider);
    final PairingRepository pairingRepository = await ref.watch(
      pairingRepositoryProvider.future,
    );
    final PairingConfig pairingConfig = await pairingRepository.load();
    final StoreConfig config = await repository.load();
    final SyncStatusStore statusStore = ref.watch(hubSyncStatusStoreProvider);

    final coordinator = HubSyncCoordinator(
      ledger: ledger,
      serverPort: port,
      deviceKeyPair: pairingConfig.identity.keyPair,
      registryLoader: () async => (await pairingRepository.load()).registry,
      onStatusChanged: (HubSyncStatus status) {
        if (_active && _built) {
          state = AsyncData(status);
        }
      },
      beforeServerStart: presenceServer.stop,
      statusStore: statusStore,
      client: HubSyncClient(
        ledger: clientLedger,
        deviceKeyPair: pairingConfig.identity.keyPair,
        statusStore: statusStore,
      ),
    );
    _coordinator = coordinator;
    _subscription = repository.changes.listen((StoreConfig config) {
      unawaited(_apply(coordinator, config));
    });
    ref.onDispose(() {
      _active = false;
      unawaited(_subscription?.cancel());
      _subscription = null;
      unawaited(coordinator.dispose());
    });

    await coordinator.restoreStatuses();
    await coordinator.applyConfig(config);
    _built = true;
    return coordinator.status;
  }

  /// 手动触发一次店主机同步；失败结果保存在状态中。
  Future<SyncResult?> syncNow() async {
    return _coordinator?.syncNow();
  }

  Future<void> _apply(
    HubSyncCoordinator coordinator,
    StoreConfig config,
  ) async {
    try {
      await coordinator.applyConfig(config);
    } on Object catch (error, stackTrace) {
      if (_active) {
        state = AsyncError(error, stackTrace);
      }
    }
  }
}

final hubSyncControllerProvider =
    AsyncNotifierProvider<HubSyncController, HubSyncStatus>(
      HubSyncController.new,
      retry: (int retryCount, Object error) => null,
    );
