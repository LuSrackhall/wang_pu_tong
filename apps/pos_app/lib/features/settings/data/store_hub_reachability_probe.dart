import 'dart:io';

import 'package:ledger_core/ledger_core.dart';

/// 店主机连接可达性探测。
///
/// 终端在保存店主机连接信息前，先确认至少一个广播地址可建立 TCP 连接；
/// 后续细粒度握手与同步由店主机同步服务负责。
abstract interface class StoreHubReachabilityProbe {
  Future<bool> canConnect(
    StoreHubEndpoint endpoint, {
    Duration timeout = const Duration(seconds: 2),
  });
}

/// 基于 TCP Socket 的可达性探测实现。
final class SocketStoreHubReachabilityProbe
    implements StoreHubReachabilityProbe {
  const SocketStoreHubReachabilityProbe();

  @override
  Future<bool> canConnect(
    StoreHubEndpoint endpoint, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    for (final String rawAddress in endpoint.addresses) {
      final ManualPeerAddress address;
      try {
        address = ManualPeerAddress.parse(rawAddress);
      } on FormatException {
        continue;
      }
      Socket? socket;
      try {
        socket = await Socket.connect(
          address.host,
          address.port,
          timeout: timeout,
        );
        return true;
      } on SocketException {
        continue;
      } finally {
        socket?.destroy();
      }
    }
    return false;
  }
}
