import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../../../app/ledger/ledger_providers.dart';
import '../../backup/application/host_recovery_controller.dart';
import '../../pairing/application/pairing_controller.dart';
import '../../pairing/data/mdns_peer_discovery_service.dart';
import '../../pairing/data/pairing_repository.dart';
import '../../store_identity/data/store_identity_service.dart';
import '../data/store_config_local_store.dart';
import '../data/store_config_repository.dart';
import '../data/store_host_discovery_service.dart';
import '../data/store_host_presence_server.dart';
import '../data/store_hub_reachability_probe.dart';

/// 店铺配置本地存储。
final storeConfigLocalStoreProvider = Provider<StoreConfigLocalStore>(
  (Ref ref) => FileStoreConfigLocalStore(),
);

/// 店铺配置仓储：店铺 ID 来自店铺身份服务，设备 ID 来自账本元数据。
final storeConfigRepositoryProvider = FutureProvider<StoreConfigRepository>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  final String deviceId = ensureDeviceId(eventStore);
  final StoreIdentity identity = StoreIdentityService().ensureInitialized(
    eventStore,
  );
  return StoreConfigRepository(
    localStore: ref.watch(storeConfigLocalStoreProvider),
    storeId: identity.storeId,
    deviceId: deviceId,
  );
});

/// 店主机发现服务：独立于配对页的发现服务，按角色过滤店主机。
final storeHostDiscoveryServiceProvider = Provider<StoreHostDiscoveryService>((
  Ref ref,
) {
  final MdnsPeerDiscoveryService delegate = MdnsPeerDiscoveryService(
    beaconPort: StoreHostDiscoveryService.hubBeaconPort,
  );
  final StoreHostDiscoveryService service = StoreHostDiscoveryService(
    delegate: delegate,
  );
  ref.onDispose(() {
    unawaited(delegate.dispose());
  });
  return service;
});

/// 店主机连接可达性探测。
final storeHubReachabilityProbeProvider = Provider<StoreHubReachabilityProbe>(
  (Ref ref) => const SocketStoreHubReachabilityProbe(),
);

/// 店主机在线应答服务。
final storeHostPresenceServerProvider = Provider<StoreHostPresenceServer>((
  Ref ref,
) {
  final SocketStoreHostPresenceServer server = SocketStoreHostPresenceServer();
  ref.onDispose(() {
    unawaited(server.stop());
  });
  return server;
});

/// 店主机角色页状态。
class StoreRoleState {
  const StoreRoleState({
    required this.config,
    required this.discoveredHosts,
    this.busy = false,
  });

  final StoreConfig config;

  /// 局域网中发现的店主机（按设备去重，最近发现优先）。
  final List<DiscoveredPeer> discoveredHosts;

  final bool busy;

  /// 当前店铺身份是否允许多机拓扑（local-store/未建店时禁止）。
  bool get multiDeviceAllowed =>
      StoreIdentity.isMultiDeviceAllowedStoreId(config.storeId);

  StoreRoleState copyWith({
    StoreConfig? config,
    List<DiscoveredPeer>? discoveredHosts,
    bool? busy,
  }) {
    return StoreRoleState(
      config: config ?? this.config,
      discoveredHosts: discoveredHosts ?? this.discoveredHosts,
      busy: busy ?? this.busy,
    );
  }
}

/// 店主机角色控制器：拓扑/角色切换、配置持久化与店主机发现。
class StoreRoleController extends AsyncNotifier<StoreRoleState> {
  StoreConfigRepository? _repository;
  StoreConfig? _config;
  DeviceIdentity? _identity;
  List<String> _addresses = const <String>[];
  StoreHostDiscoveryService? _discovery;
  StoreHostPresenceServer? _presenceServer;
  StreamSubscription<DiscoveredPeer>? _subscription;

  @override
  Future<StoreRoleState> build() async {
    final StoreConfigRepository repository = await ref.watch(
      storeConfigRepositoryProvider.future,
    );
    final PairingRepository pairingRepository = await ref.watch(
      pairingRepositoryProvider.future,
    );
    final PairingConfig pairingConfig = await pairingRepository.load();
    final StoreHostDiscoveryService discovery = ref.watch(
      storeHostDiscoveryServiceProvider,
    );
    final StoreHostPresenceServer presenceServer = ref.watch(
      storeHostPresenceServerProvider,
    );
    final List<String> addresses = await ref.watch(
      localAddressesProvider.future,
    );
    StoreConfig config = await repository.load();
    if (!StoreIdentity.isMultiDeviceAllowedStoreId(repository.storeId) &&
        config.topology != StoreTopology.standalone) {
      // 旧版 local-store 账本即使保存过多机配置也必须降级为单机档。
      config = config.withTopology(StoreTopology.standalone);
      await repository.save(config);
    }

    _repository = repository;
    _config = config;
    _identity = pairingConfig.identity;
    _addresses = addresses;
    _discovery = discovery;
    _presenceServer = presenceServer;
    _subscription = discovery.hosts.listen(_handleDiscoveredHost);
    ref.onDispose(() {
      unawaited(_subscription?.cancel());
      unawaited(discovery.stop());
      unawaited(presenceServer.stop());
    });
    await _syncDiscovery(config);
    return StoreRoleState(
      config: config,
      discoveredHosts: const <DiscoveredPeer>[],
    );
  }

  /// 切换店铺拓扑模式。
  Future<void> setTopology(StoreTopology topology) async {
    final StoreConfig? config = _config;
    if (config == null || config.topology == topology) {
      return;
    }
    if (topology != StoreTopology.standalone) {
      _assertMultiDeviceAllowed();
    }
    await _applyConfig(config.withTopology(topology));
  }

  /// 将本机切换为店主机（hub 拓扑 + store_host 角色）。
  Future<void> becomeStoreHost() async {
    final StoreConfig? config = _config;
    if (config == null || config.isStoreHost) {
      return;
    }
    _assertMultiDeviceAllowed();
    await _applyConfig(config.enableStoreHost());
  }

  /// 将本机切换为店主机档终端。
  Future<void> becomeTerminal() async {
    final StoreConfig? config = _config;
    if (config == null || config.isHubTerminal) {
      return;
    }
    _assertMultiDeviceAllowed();
    await _applyConfig(config.enableHubTerminal());
  }

  /// 连接并保存一台已发现的店主机。
  Future<StoreHubEndpoint> connectToStoreHost(DiscoveredPeer peer) async {
    final StoreConfig? config = _config;
    if (config == null) {
      throw StateError('店铺配置尚未加载完成');
    }
    _assertMultiDeviceAllowed();
    if (!peer.isStoreHost) {
      throw StateError('目标设备不是主收银机：${peer.displayName}');
    }
    final StoreHubEndpoint endpoint = StoreHubEndpoint(
      addresses: peer.addresses,
      deviceId: peer.deviceId,
      displayName: peer.displayName,
      publicKey: peer.publicKey,
    );
    await _ensureReachable(endpoint);
    final StoreConfig updated = config.isHubTerminal
        ? config.withHub(endpoint)
        : config.enableHubTerminal(hub: endpoint);
    await _applyConfig(updated);
    return endpoint;
  }

  /// 手动录入店主机地址并保存连接信息。
  Future<StoreHubEndpoint> connectToManualAddress(String rawAddress) async {
    final StoreConfig? config = _config;
    if (config == null) {
      throw StateError('店铺配置尚未加载完成');
    }
    _assertMultiDeviceAllowed();
    final ManualPeerAddress address = ManualPeerAddress.parse(rawAddress);
    final StoreHubEndpoint endpoint = StoreHubEndpoint(
      addresses: <String>[address.authority],
      displayName: address.authority,
    );
    await _ensureReachable(endpoint);
    final StoreConfig updated = config.isHubTerminal
        ? config.withHub(endpoint)
        : config.enableHubTerminal(hub: endpoint);
    await _applyConfig(updated);
    return endpoint;
  }

  /// 断开已保存的店主机连接（保持店主机档终端角色）。
  Future<void> disconnectHub() async {
    final StoreConfig? config = _config;
    if (config == null || config.hub == null) {
      return;
    }
    await _applyConfig(config.withoutHub());
  }

  /// 重新开始店主机发现。
  Future<void> refreshDiscovery() async {
    final StoreConfig? config = _config;
    if (config == null) {
      return;
    }
    await _syncDiscovery(config);
  }

  void _assertMultiDeviceAllowed() {
    final StoreConfigRepository? repository = _repository;
    if (repository == null) {
      throw StateError('店铺配置尚未加载完成');
    }
    StoreIdentity.assertMultiDeviceAllowedForStoreId(repository.storeId);
  }

  Future<void> _ensureReachable(StoreHubEndpoint endpoint) async {
    final StoreHubReachabilityProbe probe = ref.read(
      storeHubReachabilityProbeProvider,
    );
    final bool reachable = await probe.canConnect(endpoint);
    if (!reachable) {
      throw StateError(
        '无法连接主收银机：${endpoint.displayName ?? endpoint.addresses.first}',
      );
    }
  }

  Future<void> _applyConfig(StoreConfig config) async {
    final StoreRoleState? current = state.value;
    final StoreConfigRepository? repository = _repository;
    if (current == null || repository == null) {
      throw StateError('店铺配置尚未加载完成');
    }
    state = AsyncData(current.copyWith(busy: true));
    try {
      await repository.save(config);
      ref.invalidate(hostRecoveryStoreConfigProvider);
      _config = config;
      state = AsyncData(
        StoreRoleState(
          config: config,
          discoveredHosts: config.isHubTerminal
              ? current.discoveredHosts
              : const <DiscoveredPeer>[],
        ),
      );
      await _syncDiscovery(config);
    } catch (_) {
      state = AsyncData(current.copyWith(busy: false));
      rethrow;
    }
  }

  Future<void> _syncDiscovery(StoreConfig config) async {
    final StoreHostDiscoveryService? discovery = _discovery;
    final StoreHostPresenceServer? presenceServer = _presenceServer;
    final DeviceIdentity? identity = _identity;
    final StoreConfigRepository? repository = _repository;
    if (discovery == null || identity == null || repository == null) {
      return;
    }
    try {
      if (config.isStoreHost) {
        await presenceServer?.start(config: config);
      } else {
        await presenceServer?.stop();
      }
    } catch (_) {
      // 端口被占用等情况下不阻塞角色配置保存。
    }
    await discovery.stop();
    if (!config.isHubMode) {
      return;
    }
    try {
      await discovery.start(
        identity: identity,
        storeId: repository.storeId,
        addresses: _addresses,
        role: config.role,
      );
    } catch (_) {
      // 发现服务不可用时配置仍可保存，后续刷新可重试。
    }
  }

  void _handleDiscoveredHost(DiscoveredPeer peer) {
    final StoreConfig? config = _config;
    final StoreRoleState? current = state.value;
    if (config == null || current == null || !config.isHubTerminal) {
      return;
    }
    final List<DiscoveredPeer> hosts = <DiscoveredPeer>[
      peer,
      for (final DiscoveredPeer existing in current.discoveredHosts)
        if (existing.deviceId != peer.deviceId) existing,
    ];
    state = AsyncData(
      current.copyWith(
        discoveredHosts: List<DiscoveredPeer>.unmodifiable(hosts.take(20)),
      ),
    );
  }
}

final storeRoleControllerProvider =
    AsyncNotifierProvider<StoreRoleController, StoreRoleState>(
      StoreRoleController.new,
      retry: (int retryCount, Object error) => null,
    );
