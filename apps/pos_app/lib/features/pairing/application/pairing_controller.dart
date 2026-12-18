import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../../../app/ledger/ledger_providers.dart';
import '../../settings/application/store_role_controller.dart';
import '../../store_identity/application/store_identity_providers.dart';
import '../../store_identity/data/store_identity_service.dart';
import '../data/mdns_peer_discovery_service.dart';
import '../data/pairing_local_store.dart';
import '../data/pairing_repository.dart';
import '../data/pairing_secure_store.dart';
import '../data/peer_discovery_service.dart';

/// 配对资料本地存储：非 macOS 优先系统安全存储，并迁移旧版明文文件。
///
/// macOS 的 flutter_secure_storage legacy keychain 在无交互的 CI 会话里会
/// 弹出系统 keychain 授权对话框并永久阻塞（ad-hoc 构建每次签名身份都变），
/// 因此 macOS 改用 App Sandbox 容器内的文件存储。
final pairingLocalStoreProvider = Provider<PairingLocalStore>((Ref ref) {
  final FilePairingLocalStore fileStore = FilePairingLocalStore();
  if (defaultTargetPlatform == TargetPlatform.macOS) {
    return fileStore;
  }
  return SecurePairingLocalStore(
    secretStore: const FlutterPairingSecretStore(),
    legacyStore: fileStore,
  );
});

/// 本机可被对端尝试的局域网地址（同步默认端口 8765）。
final localAddressesProvider = FutureProvider<List<String>>((Ref ref) async {
  try {
    final List<NetworkInterface> interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    return <String>[
      for (final NetworkInterface interface in interfaces)
        for (final InternetAddress address in interface.addresses)
          '${address.address}:${ManualPeerAddress.defaultPort}',
    ];
  } on SocketException {
    return const <String>[];
  }
});

/// 配对配置仓储：设备身份复用账本的 device_id，店铺 ID 来自店铺身份服务。
final pairingRepositoryProvider = FutureProvider<PairingRepository>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  final String? deviceId = eventStore.meta('device_id');
  if (deviceId == null || deviceId.isEmpty) {
    throw StateError('账本缺少 device_id，无法建立设备身份');
  }
  final StoreIdentity identity = StoreIdentityService().ensureInitialized(
    eventStore,
  );
  return PairingRepository(
    localStore: ref.watch(pairingLocalStoreProvider),
    storeId: identity.storeId,
    ledgerDeviceId: deviceId,
    defaultDisplayName: _defaultDisplayName(),
  );
});

/// 局域网设备发现服务。
final peerDiscoveryServiceProvider = Provider<PeerDiscoveryService>((Ref ref) {
  final MdnsPeerDiscoveryService service = MdnsPeerDiscoveryService();
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

/// 配对页状态。
class PairingState {
  const PairingState({
    required this.identity,
    required this.invite,
    required this.pairedDevices,
    required this.discoveredPeers,
    this.busy = false,
  });

  final DeviceIdentity identity;
  final PairingInvite invite;
  final List<PairedDevice> pairedDevices;
  final List<DiscoveredPeer> discoveredPeers;
  final bool busy;

  /// 指定设备最近一次被发现的时间；未发现时返回 null。
  DateTime? lastSeenFor(String deviceId) {
    for (final DiscoveredPeer peer in discoveredPeers) {
      if (peer.deviceId == deviceId) {
        return peer.lastSeenAt;
      }
    }
    return null;
  }

  PairingState copyWith({
    DeviceIdentity? identity,
    PairingInvite? invite,
    List<PairedDevice>? pairedDevices,
    List<DiscoveredPeer>? discoveredPeers,
    bool? busy,
  }) {
    return PairingState(
      identity: identity ?? this.identity,
      invite: invite ?? this.invite,
      pairedDevices: pairedDevices ?? this.pairedDevices,
      discoveredPeers: discoveredPeers ?? this.discoveredPeers,
      busy: busy ?? this.busy,
    );
  }
}

/// 设备配对控制器：身份管理、二维码配对、解除配对与局域网发现。
class PairingController extends AsyncNotifier<PairingState> {
  PairingRepository? _repository;
  PairingConfig? _config;
  List<String> _addresses = const <String>[];
  PeerDiscoveryService? _discovery;
  StreamSubscription<DiscoveredPeer>? _peerSubscription;
  Timer? _persistTimer;
  PairingConfig? _pendingPersist;

  @override
  Future<PairingState> build() async {
    final PairingRepository repository = await ref.watch(
      pairingRepositoryProvider.future,
    );
    final PeerDiscoveryService discovery = ref.watch(
      peerDiscoveryServiceProvider,
    );
    final List<String> addresses = await ref.watch(
      localAddressesProvider.future,
    );
    final PairingConfig config = await repository.load();
    _repository = repository;
    _config = config;
    _addresses = addresses;
    _discovery = discovery;
    _peerSubscription = discovery.peers.listen(_handleDiscoveredPeer);
    ref.onDispose(() {
      unawaited(_peerSubscription?.cancel());
      _persistTimer?.cancel();
      unawaited(discovery.stop());
    });
    try {
      await discovery.start(
        identity: config.identity,
        storeId: repository.storeId,
        addresses: addresses,
      );
    } catch (_) {
      // 发现服务不可用时二维码配对仍然可用。
    }
    return _stateFrom(config);
  }

  /// 使用配对码完成一次配对。
  Future<PairedDevice> pairWithCode(String rawCode) async {
    final PairingConfig? config = _config;
    final PairingRepository? repository = _repository;
    final PairingState? current = state.value;
    if (config == null || repository == null || current == null) {
      throw StateError('配对信息尚未加载完成');
    }
    final PairingInvite invite = PairingInvite.parse(rawCode);
    await _adoptInviteStore(invite, config);
    invite.validate(
      localDeviceId: config.identity.deviceId,
      localStoreId: repository.storeId,
    );
    await invite.validateSignature();
    final PairedDevice device = PairedDevice(
      deviceId: invite.deviceId,
      displayName: invite.deviceName,
      publicKey: invite.publicKey,
      storeId: invite.storeId,
      addresses: invite.addresses,
      pairedAt: DateTime.now().toUtc(),
    );
    final PairingState latest = state.value ?? current;
    state = AsyncData(latest.copyWith(busy: true));
    try {
      config.registry.pair(device);
      await repository.save(config);
      state = AsyncData(
        latest.copyWith(pairedDevices: config.registry.devices, busy: false),
      );
      return device;
    } catch (_) {
      state = AsyncData(latest.copyWith(busy: false));
      rethrow;
    }
  }

  /// 配对前对齐店铺身份：空账本允许加入邀请方店铺；历史 local-store
  /// 账本禁止配对；不同真实店铺由 [PairingInvite.validate] 拒绝。
  Future<void> _adoptInviteStore(
    PairingInvite invite,
    PairingConfig config,
  ) async {
    final PairingRepository? repository = _repository;
    if (repository == null) {
      return;
    }
    if (!StoreIdentity.isMultiDeviceAllowedStoreId(invite.storeId)) {
      throw StoreIdentityException(
        '对方店铺身份无效（$legacyStoreIdPlaceholder 占位），请对方先创建店铺',
      );
    }
    final bool localReal = StoreIdentity.isMultiDeviceAllowedStoreId(
      repository.storeId,
    );
    if (localReal && repository.storeId == invite.storeId) {
      return;
    }
    final eventStore = await ref.read(eventStoreProvider.future);
    if (eventStore.count() > 0) {
      if (!localReal) {
        throw StoreIdentityException(
          '当前账本为历史 local-store 数据，不能进行设备配对；请先导出备份并创建店铺',
        );
      }
      return;
    }
    final StoreIdentityService service = ref.read(storeIdentityServiceProvider);
    service.ensureInitialized(eventStore);
    final StoreIdentity identity = service.joinStore(invite.storeId);
    repository.adoptStoreId(identity.storeId);
    final PairingState? current = state.value;
    if (current != null) {
      state = AsyncData(
        current.copyWith(invite: await _createInvite(config.identity)),
      );
    }
    final PeerDiscoveryService? discovery = _discovery;
    if (discovery != null) {
      try {
        await discovery.stop();
        await discovery.start(
          identity: config.identity,
          storeId: identity.storeId,
          addresses: _addresses,
        );
      } catch (_) {
        // 发现服务不可用时不影响配对完成，后续刷新可重试。
      }
    }
    ref.invalidate(storeIdentityProvider);
    ref.invalidate(storeConfigRepositoryProvider);
  }

  /// 解除与指定设备的配对。
  Future<void> unpair(String deviceId) async {
    final PairingConfig? config = _config;
    final PairingRepository? repository = _repository;
    final PairingState? current = state.value;
    if (config == null || repository == null || current == null) {
      return;
    }
    if (!config.registry.unpair(deviceId)) {
      return;
    }
    await repository.save(config);
    state = AsyncData(
      current.copyWith(
        pairedDevices: config.registry.devices,
        discoveredPeers: <DiscoveredPeer>[
          for (final DiscoveredPeer peer in current.discoveredPeers)
            if (peer.deviceId != deviceId) peer,
        ],
      ),
    );
  }

  /// 修改本机显示名称并刷新配对码。
  Future<void> renameDevice(String displayName) async {
    final String trimmed = displayName.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(displayName, 'displayName', '不能为空');
    }
    final PairingConfig? config = _config;
    final PairingRepository? repository = _repository;
    final PairingState? current = state.value;
    if (config == null || repository == null || current == null) {
      return;
    }
    final PairingConfig updated = config.copyWith(
      identity: config.identity.copyWith(displayName: trimmed),
    );
    await repository.save(updated);
    _config = updated;
    state = AsyncData(
      current.copyWith(
        identity: updated.identity,
        invite: await _createInvite(updated.identity),
      ),
    );
  }

  /// 重新生成配对码（新 nonce 与有效期）。
  Future<void> refreshInvite() async {
    final PairingState? current = state.value;
    final PairingConfig? config = _config;
    if (current == null || config == null) {
      return;
    }
    state = AsyncData(
      current.copyWith(invite: await _createInvite(config.identity)),
    );
  }

  /// 为已配对设备手工设置 IP 兜底地址。
  Future<void> setManualAddress(String deviceId, String rawAddress) async {
    final ManualPeerAddress address = ManualPeerAddress.parse(rawAddress);
    final PairingConfig? config = _config;
    final PairingRepository? repository = _repository;
    final PairingState? current = state.value;
    if (config == null || repository == null || current == null) {
      return;
    }
    final PairedDevice? existing = config.registry.find(deviceId);
    if (existing == null) {
      throw StateError('设备尚未配对：$deviceId');
    }
    final List<String> addresses = <String>[
      address.authority,
      for (final String value in existing.addresses)
        if (value != address.authority) value,
    ];
    config.registry.update(deviceId, addresses: addresses);
    await repository.save(config);
    state = AsyncData(current.copyWith(pairedDevices: config.registry.devices));
  }

  void _handleDiscoveredPeer(DiscoveredPeer peer) {
    final PairingConfig? config = _config;
    final PairingState? current = state.value;
    if (config == null || current == null) {
      return;
    }
    final List<DiscoveredPeer> peers = <DiscoveredPeer>[
      peer,
      for (final DiscoveredPeer existing in current.discoveredPeers)
        if (existing.deviceId != peer.deviceId) existing,
    ];
    final PairedDevice? paired = config.registry.find(peer.deviceId);
    var addressesChanged = false;
    if (paired != null) {
      final List<String> addresses = <String>[
        ...peer.addresses,
        for (final String value in paired.addresses)
          if (!peer.addresses.contains(value)) value,
      ];
      addressesChanged = !_sameAddresses(paired.addresses, addresses);
      config.registry.update(
        peer.deviceId,
        lastSeenAt: peer.lastSeenAt,
        addresses: addresses,
      );
    }
    state = AsyncData(
      current.copyWith(
        discoveredPeers: peers,
        pairedDevices: config.registry.devices,
      ),
    );
    if (addressesChanged) {
      _schedulePersist(config);
    }
  }

  /// 发现服务上报的地址变化后防抖写盘，保证重启后仍能使用最近地址。
  void _schedulePersist(PairingConfig config) {
    _pendingPersist = config;
    if (_persistTimer?.isActive ?? false) {
      return;
    }
    _persistTimer = Timer(const Duration(milliseconds: 300), () {
      final PairingConfig? pending = _pendingPersist;
      final PairingRepository? repository = _repository;
      _pendingPersist = null;
      if (pending != null && repository != null) {
        unawaited(repository.save(pending));
      }
    });
  }

  static bool _sameAddresses(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) {
        return false;
      }
    }
    return true;
  }

  Future<PairingState> _stateFrom(PairingConfig config) async {
    return PairingState(
      identity: config.identity,
      invite: await _createInvite(config.identity),
      pairedDevices: config.registry.devices,
      discoveredPeers: const <DiscoveredPeer>[],
    );
  }

  Future<PairingInvite> _createInvite(DeviceIdentity identity) {
    final PairingRepository? repository = _repository;
    if (repository == null) {
      throw StateError('配对信息尚未加载完成');
    }
    return PairingInvite.createSigned(
      identity: identity,
      storeId: repository.storeId,
      addresses: _addresses,
    );
  }
}

final pairingControllerProvider =
    AsyncNotifierProvider<PairingController, PairingState>(
      PairingController.new,
      retry: (int retryCount, Object error) => null,
    );

String _defaultDisplayName() {
  final String hostname = Platform.localHostname.trim();
  if (hostname.isEmpty) {
    return '本机设备';
  }
  return hostname;
}
