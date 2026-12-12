import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ledger_core/ledger_core.dart';

/// 店主机在线应答服务。
///
/// 店主机档下，店主机在同步端口（默认 8765）监听终端连接并在建立连接
/// 后立即回写本机的店铺/设备身份，供终端确认“可连接的是这家店的主机”。
/// 完整的事件同步由后续店主机同步服务接管该端口。
abstract interface class StoreHostPresenceServer {
  /// 开始监听；重复调用时保持已有监听。
  Future<void> start({
    required StoreConfig config,
    int port = ManualPeerAddress.defaultPort,
  });

  /// 停止监听并释放端口。
  Future<void> stop();

  /// 当前是否正在监听。
  bool get isRunning;

  /// 实际监听端口；未监听时为 0。
  int get port;
}

/// 基于 TCP ServerSocket 的在线应答实现。
final class SocketStoreHostPresenceServer implements StoreHostPresenceServer {
  ServerSocket? _server;
  StreamSubscription<Socket>? _subscription;

  @override
  bool get isRunning => _server != null;

  @override
  int get port => _server?.port ?? 0;

  @override
  Future<void> start({
    required StoreConfig config,
    int port = ManualPeerAddress.defaultPort,
  }) async {
    if (_server != null) {
      return;
    }
    final ServerSocket server = await ServerSocket.bind(
      InternetAddress.anyIPv4,
      port,
    );
    _server = server;
    _subscription = server.listen((Socket socket) {
      final String payload = jsonEncode(<String, Object?>{
        'protocol': 'wpt-hub-presence',
        'version': 1,
        'store_id': config.storeId,
        'device_id': config.deviceId,
        'role': config.role.wireName,
      });
      try {
        socket.write(payload);
      } finally {
        socket.destroy();
      }
    });
  }

  @override
  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    await _server?.close();
    _server = null;
  }
}
