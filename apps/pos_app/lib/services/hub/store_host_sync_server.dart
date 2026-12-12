import 'dart:convert';
import 'dart:io';

import 'package:ledger_core/ledger_core.dart';

import '../sync/websocket_sync_transport.dart';

/// 店主机同步服务端：在同步端口上向终端提供本机全量账本。
///
/// WebSocket 连接执行完整同步协议（事件批量、Ack、快照回拉与断点续传），
/// 普通 HTTP 请求返回店主机身份（`wpt-hub-presence`），供终端在连接前
/// 确认对端是同一店铺的店主机。
final class StoreHostSyncServer {
  StoreHostSyncServer({
    required SyncLedger ledger,
    this.port = ManualPeerAddress.defaultPort,
    this.sessionTimeout = const Duration(seconds: 30),
    this.snapshotPolicy = const SyncSnapshotPolicy(),
    this.registryLoader,
    this.identityKeyPair,
    this.advertisedRole = StoreRole.storeHost,
  }) : _ledger = ledger;

  final SyncLedger _ledger;

  /// 默认监听端口，与 [ManualPeerAddress.defaultPort] 保持一致。
  final int port;

  /// 单次同步会话的超时时间。
  final Duration sessionTimeout;

  /// 新终端或长时间落后的终端回拉快照的策略。
  final SyncSnapshotPolicy snapshotPolicy;

  /// 已配对设备注册表加载器；提供时强制校验对端 Hello 签名。
  final Future<PairingRegistry> Function()? registryLoader;

  /// 本机设备密钥对；提供时服务端 Hello 也会签名。
  final DeviceKeyPair? identityKeyPair;

  /// HTTP presence 广播的角色（店主机或对等设备）。
  final StoreRole advertisedRole;

  WebSocketSyncServer? _server;

  /// 当前是否正在监听。
  bool get isRunning => _server != null;

  /// 实际监听端口；未监听时为 0。
  int get actualPort => _server?.port ?? 0;

  /// 开始监听；重复调用时保持已有监听。
  Future<int> start({int? port}) async {
    final existing = _server;
    if (existing != null) {
      return existing.port;
    }
    final loader = registryLoader;
    final authenticator = loader == null
        ? null
        : _PairingRegistryAuthenticator(loader);
    final server = WebSocketSyncServer(
      sessionFactory: () => SyncServerSession(
        ledger: _ledger,
        timeout: sessionTimeout,
        snapshotPolicy: snapshotPolicy,
        authenticator: authenticator,
        authRequired: authenticator != null,
        identityKeyPair: identityKeyPair,
      ),
      httpHandler: _handleHttpRequest,
    );
    try {
      final boundPort = await server.start(port: port ?? this.port);
      _server = server;
      return boundPort;
    } on Object {
      await server.stop();
      rethrow;
    }
  }

  /// 停止监听并释放端口。
  Future<void> stop() async {
    final server = _server;
    _server = null;
    await server?.stop();
  }

  Future<void> _handleHttpRequest(HttpRequest request) async {
    request.response.headers.contentType = ContentType.json;
    request.response.write(
      jsonEncode(<String, Object?>{
        'protocol': 'wpt-hub-presence',
        'version': 1,
        'store_id': _ledger.storeId,
        'device_id': _ledger.deviceId,
        'role': advertisedRole.wireName,
        'sync': 'websocket',
      }),
    );
    await request.response.close();
  }
}

final class _PairingRegistryAuthenticator implements SyncAuthenticator {
  _PairingRegistryAuthenticator(this._loader);

  final Future<PairingRegistry> Function() _loader;

  @override
  Future<bool> isAuthorizedDevice(String deviceId, String publicKey) async {
    final registry = await _loader();
    final device = registry.find(deviceId);
    return device != null && device.publicKey == publicKey;
  }
}
