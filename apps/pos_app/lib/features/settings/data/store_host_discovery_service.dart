import 'package:ledger_core/ledger_core.dart';

import '../../pairing/data/peer_discovery_service.dart';

/// 店主机发现服务：复用局域网设备发现，仅输出角色为店主机的设备。
///
/// 店主机档下，店主机以 [StoreRole.storeHost] 广播自身；终端据此过滤
/// 出可连接的店主机。发现层不建立业务同步连接，只提供可尝试的地址。
class StoreHostDiscoveryService {
  StoreHostDiscoveryService({required PeerDiscoveryService delegate})
    : _delegate = delegate;

  /// 店主机发现专用的 UDP 组播端口。
  ///
  /// 与设备配对使用的主端口错开，避免两个发现服务在同一设备上同时
  /// 运行时争抢同一个套接字。
  static const int hubBeaconPort = PeerAnnouncement.defaultPort + 1;

  final PeerDiscoveryService _delegate;

  /// 持续输出发现的店主机。
  Stream<DiscoveredPeer> get hosts =>
      _delegate.peers.where((DiscoveredPeer peer) => peer.isStoreHost);

  /// 开始发现并以 [role] 广播本机。
  Future<void> start({
    required DeviceIdentity identity,
    required String storeId,
    required List<String> addresses,
    required StoreRole role,
  }) {
    return _delegate.start(
      identity: identity,
      storeId: storeId,
      addresses: addresses,
      role: role,
    );
  }

  /// 停止发现并释放资源。
  Future<void> stop() => _delegate.stop();
}
