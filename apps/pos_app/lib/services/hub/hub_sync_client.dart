import 'dart:async';

import 'package:ledger_core/ledger_core.dart';

import '../sync/sync_service.dart';
import '../sync/sync_status_store.dart';
import '../sync/websocket_sync_transport.dart';

/// 建立到单个店主机地址的同步通道。
typedef HubSyncChannelConnector =
    Future<SyncMessageChannel> Function(SyncPeerAddress address);

/// 店主机档终端同步客户端：只与配置的店主机同步。
///
/// 终端本地的收银事件始终先写入本地账本，[syncHub] 只负责与店主机交换
/// 数据；店主机不可达时抛出 [SyncException]，本地账本不受影响。
final class HubSyncClient {
  HubSyncClient({
    required SyncLedger ledger,
    HubSyncChannelConnector? connector,
    DateTime Function()? clock,
    Duration freshFor = const Duration(minutes: 5),
    DeviceKeyPair? deviceKeyPair,
    SyncStatusStore? statusStore,
  }) : _service = SyncService(
         ledger: ledger,
         clock: clock,
         freshFor: freshFor,
         deviceKeyPair: deviceKeyPair,
         statusStore: statusStore,
       ),
       _connector = connector ?? const WebSocketSyncTransport().connect;

  final SyncService _service;
  final HubSyncChannelConnector _connector;

  /// 店主机在对端状态中的标识：优先设备 ID，手动地址退回首个地址。
  String peerIdFor(StoreHubEndpoint hub) {
    return hub.deviceId ?? hub.addresses.first;
  }

  /// 指定店主机的链路状态。
  SyncPeerStatus statusFor(StoreHubEndpoint hub) {
    return _service.statusFor(peerIdFor(hub));
  }

  /// 从本地存储恢复上次保存的店主机同步状态（应用启动时调用）。
  Future<void> restoreStatuses() => _service.restoreStatuses();

  /// 与店主机执行一次完整同步。
  ///
  /// 依次尝试店主机保存的地址，首个可连接地址生效；全部失败时抛出最后
  /// 一个错误，并由 [SyncService] 记录连续失败次数与错误信息。
  Future<SyncResult> syncHub(StoreHubEndpoint hub) {
    final addresses = <SyncPeerAddress>[];
    String? parseError;
    for (final String raw in hub.addresses) {
      try {
        final ManualPeerAddress parsed = ManualPeerAddress.parse(raw);
        addresses.add(SyncPeerAddress(host: parsed.host, port: parsed.port));
      } on FormatException catch (error) {
        parseError = error.message;
      }
    }
    final channel = _MultiAddressSyncChannel(
      addresses: addresses,
      connector: _connector,
      emptyMessage: parseError == null
          ? '主收银机没有可用同步地址'
          : '主收银机没有可用同步地址：$parseError',
    );
    return _service.syncWith(
      peerIdFor(hub),
      channel,
      expectedPeerDeviceId: hub.deviceId,
      expectedPeerPublicKey: hub.publicKey,
    );
  }
}

/// 懒连接的同步通道：首次收发时按地址顺序建立连接。
///
/// 延迟到 [SyncService.syncWith] 内部才连接，连接失败才能被记录为链路
/// 状态，而不是在构建通道时直接抛出。
final class _MultiAddressSyncChannel implements SyncMessageChannel {
  _MultiAddressSyncChannel({
    required List<SyncPeerAddress> addresses,
    required HubSyncChannelConnector connector,
    required String emptyMessage,
  }) : _addresses = addresses,
       _connector = connector,
       _emptyMessage = emptyMessage;

  final List<SyncPeerAddress> _addresses;
  final HubSyncChannelConnector _connector;
  final String _emptyMessage;

  Future<SyncMessageChannel>? _opening;
  SyncMessageChannel? _channel;

  Future<SyncMessageChannel> _ensureOpen() {
    return _opening ??= _open();
  }

  Future<SyncMessageChannel> _open() async {
    if (_addresses.isEmpty) {
      throw SyncException(SyncErrorCode.transportClosed, _emptyMessage);
    }
    Object? lastError;
    for (final SyncPeerAddress address in _addresses) {
      try {
        final SyncMessageChannel channel = await _connector(address);
        _channel = channel;
        return channel;
      } on Object catch (error) {
        lastError = error;
      }
    }
    throw SyncException(
      SyncErrorCode.transportClosed,
      '无法连接主收银机（已尝试 ${_addresses.length} 个地址）：$lastError',
    );
  }

  @override
  Future<void> send(Map<String, Object?> message) async {
    final SyncMessageChannel channel = await _ensureOpen();
    await channel.send(message);
  }

  @override
  Future<Map<String, Object?>> receive({Duration? timeout}) async {
    final SyncMessageChannel channel = await _ensureOpen();
    return channel.receive(timeout: timeout);
  }

  @override
  Future<void> close() async {
    final SyncMessageChannel? channel = _channel;
    if (channel != null) {
      await channel.close();
    }
  }
}
