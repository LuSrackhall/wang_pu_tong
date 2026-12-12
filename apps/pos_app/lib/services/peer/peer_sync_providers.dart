import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../../features/pairing/application/pairing_controller.dart';
import '../../features/pairing/data/pairing_repository.dart';
import '../../features/settings/application/store_role_controller.dart';
import '../../features/settings/data/store_config_repository.dart';
import '../../features/sync/application/sync_status_controller.dart';
import '../../features/sync/data/sync_engine.dart';
import '../hub/hub_sync_providers.dart';
import 'peer_sync_coordinator.dart';

/// 对等同步服务监听端口；测试可覆盖为 0 使用临时端口。
final peerSyncServerPortProvider = Provider<int>(
  (Ref ref) => ManualPeerAddress.defaultPort,
);

/// 同店多机档后台对等同步控制器。
class PeerSyncController extends AsyncNotifier<PeerSyncStatus> {
  PeerSyncCoordinator? _coordinator;
  StreamSubscription<StoreConfig>? _subscription;
  bool _active = true;
  bool _built = false;

  @override
  Future<PeerSyncStatus> build() async {
    _active = true;
    final StoreConfigRepository repository = await ref.watch(
      storeConfigRepositoryProvider.future,
    );
    final SyncLedger ledger = await ref.watch(hubSyncLedgerProvider.future);
    final SyncEngine engine = await ref.watch(syncEngineProvider.future);
    final PairingRepository pairingRepository = await ref.watch(
      pairingRepositoryProvider.future,
    );
    final PairingConfig pairingConfig = await pairingRepository.load();
    final int port = ref.watch(peerSyncServerPortProvider);
    final StoreConfig config = await repository.load();

    final coordinator = PeerSyncCoordinator(
      ledger: ledger,
      pairedDevices: () async =>
          (await pairingRepository.load()).registry.devices,
      engine: engine,
      serverPort: port,
      deviceKeyPair: pairingConfig.identity.keyPair,
      registryLoader: () async => (await pairingRepository.load()).registry,
      onStatusChanged: (PeerSyncStatus status) {
        if (_active && _built) {
          state = AsyncData(status);
        }
      },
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

    await coordinator.applyConfig(config);
    _built = true;
    return coordinator.status;
  }

  /// 手动触发一轮对等同步；失败结果保存在状态中。
  Future<void> syncNow() async {
    await _coordinator?.syncNow();
  }

  Future<void> _apply(
    PeerSyncCoordinator coordinator,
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

final peerSyncControllerProvider =
    AsyncNotifierProvider<PeerSyncController, PeerSyncStatus>(
      PeerSyncController.new,
      retry: (int retryCount, Object error) => null,
    );
