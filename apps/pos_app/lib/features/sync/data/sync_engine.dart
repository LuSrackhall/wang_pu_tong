import 'dart:async';

import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/services/sync/sync_service.dart';
import 'package:pos_app/services/sync/sync_status_store.dart';
import 'package:pos_app/services/sync/websocket_sync_transport.dart';

/// 建立到单个对端地址的同步通道。
typedef SyncChannelConnector =
    Future<SyncMessageChannel> Function(SyncPeerAddress address);

/// 应用层同步引擎：把已配对设备解析为可用地址并驱动同步协议。
///
/// 链路状态按设备独立记录在 [SyncService] 中，不维护全局在线状态。
final class SyncEngine {
  SyncEngine({
    required SyncLedger ledger,
    SyncChannelConnector? connector,
    DateTime Function()? clock,
    Duration freshFor = const Duration(minutes: 5),
    DeviceKeyPair? deviceKeyPair,
    SyncStatusStore? statusStore,
    this.verifyPeerIdentity = true,
  }) : _clock = clock ?? DateTime.now,
       _service = SyncService(
         ledger: ledger,
         clock: clock,
         freshFor: freshFor,
         deviceKeyPair: deviceKeyPair,
         statusStore: statusStore,
       ),
       _connector = connector ?? const WebSocketSyncTransport().connect;

  final SyncService _service;
  final SyncChannelConnector _connector;
  final DateTime Function() _clock;

  /// 当前同步账本。
  SyncLedger get ledger => _service.ledger;

  /// 是否按 [PairedDevice] 的公钥校验对端 Hello 签名。
  final bool verifyPeerIdentity;

  /// 数据新鲜阈值：最近一次成功同步在该时长内视为新鲜。
  Duration get freshFor => _service.freshFor;

  DateTime now() => _clock();

  /// 指定设备的同步状态；未知设备返回初始状态。
  SyncPeerStatus statusFor(String deviceId) => _service.statusFor(deviceId);

  /// 指定设备当前的链路状态。
  SyncLinkState stateFor(String deviceId, {DateTime? now}) {
    return _service.stateFor(deviceId, now: now);
  }

  /// 从本地存储恢复上次保存的对端同步状态（应用启动时调用）。
  Future<void> restoreStatuses() => _service.restoreStatuses();

  /// 本端账本中按设备分组的已知事件序号缺口。
  Map<String, List<SyncSeqGap>> gapRanges() => _service.ledger.gapRanges();

  /// 与一台已配对设备执行一次同步。
  ///
  /// 按 [PairedDevice.addresses] 顺序尝试连接，第一个可达地址生效；
  /// 全部失败时抛出最后一次错误，并由 [SyncService] 记录失败状态。
  Future<SyncResult> syncPeer(PairedDevice device) {
    final List<SyncPeerAddress> addresses = <SyncPeerAddress>[];
    String? parseError;
    for (final String raw in device.addresses) {
      try {
        final ManualPeerAddress parsed = ManualPeerAddress.parse(raw);
        addresses.add(SyncPeerAddress(host: parsed.host, port: parsed.port));
      } on FormatException catch (error) {
        parseError = error.message;
      }
    }
    final SyncMessageChannel channel = _MultiAddressSyncChannel(
      addresses: addresses,
      connector: _connector,
      emptyMessage: parseError == null
          ? '设备没有可用同步地址'
          : '设备没有可用同步地址：$parseError',
    );
    return _service.syncWith(
      device.deviceId,
      channel,
      expectedPeerDeviceId: verifyPeerIdentity ? device.deviceId : null,
      expectedPeerPublicKey: verifyPeerIdentity ? device.publicKey : null,
    );
  }
}

/// 懒连接的同步通道：首个消息发送时才按地址顺序建立连接。
///
/// 这样连接失败会发生在 [SyncService.syncWith] 内部，链路状态能够记录
/// `last_attempt_at`、连续失败次数与错误信息。
final class _MultiAddressSyncChannel implements SyncMessageChannel {
  _MultiAddressSyncChannel({
    required List<SyncPeerAddress> addresses,
    required SyncChannelConnector connector,
    required String emptyMessage,
  }) : _addresses = addresses,
       _connector = connector,
       _emptyMessage = emptyMessage;

  final List<SyncPeerAddress> _addresses;
  final SyncChannelConnector _connector;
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
      '无法连接对端（已尝试 ${_addresses.length} 个地址）：$lastError',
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
