import 'dart:async';

import 'package:ledger_core/ledger_core.dart';

/// 局域网设备发现服务接口。
///
/// 生产实现同时使用 mDNS 浏览与 UDP 组播信标；测试可注入内存实现。
abstract class PeerDiscoveryService {
  /// 持续输出发现的设备（按设备 ID 去重由上层负责）。
  Stream<DiscoveredPeer> get peers;

  /// 开始发现；`addresses` 为本机可被对端尝试的 `host:port` 列表。
  Future<void> start({
    required DeviceIdentity identity,
    required String storeId,
    required List<String> addresses,
  });

  /// 停止发现并释放资源。
  Future<void> stop();
}

/// 测试与离线场景使用的空实现。
class NoopPeerDiscoveryService implements PeerDiscoveryService {
  const NoopPeerDiscoveryService();

  @override
  Stream<DiscoveredPeer> get peers => const Stream<DiscoveredPeer>.empty();

  @override
  Future<void> start({
    required DeviceIdentity identity,
    required String storeId,
    required List<String> addresses,
  }) async {}

  @override
  Future<void> stop() async {}
}
