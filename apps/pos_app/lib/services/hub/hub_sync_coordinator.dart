import 'dart:async';
import 'dart:io';

import 'package:ledger_core/ledger_core.dart';

import '../sync/sync_service.dart';
import '../sync/sync_status_store.dart';
import 'hub_sync_client.dart';
import 'store_host_sync_server.dart';

/// 店主机档运行模式。
enum HubSyncMode {
  /// 未处于店主机档，或尚未加载配置。
  inactive,

  /// 本机是店主机：运行同步服务端，持有全量账本。
  storeHost,

  /// 本机是店主机档终端：只与配置的店主机同步。
  terminal,
}

/// 店主机同步运行时快照。
final class HubSyncStatus {
  const HubSyncStatus({
    required this.mode,
    this.config,
    this.serverRunning = false,
    this.serverPort = 0,
    this.syncing = false,
    this.lastResult,
    this.lastError,
    this.lastSyncedAt,
    this.peerStatus,
  });

  final HubSyncMode mode;

  final StoreConfig? config;

  /// 店主机服务端是否正在监听。
  final bool serverRunning;

  /// 店主机服务端实际监听端口；未监听时为 0。
  final int serverPort;

  /// 终端是否正在执行一次同步。
  final bool syncing;

  /// 终端最近一次成功同步的结果。
  final SyncResult? lastResult;

  /// 终端最近一次同步失败的错误；成功后清空。
  final String? lastError;

  /// 终端最近一次同步成功的时间。
  final DateTime? lastSyncedAt;

  /// 终端对店主机的链路状态。
  final SyncPeerStatus? peerStatus;
}

typedef HubSyncStatusListener = void Function(HubSyncStatus status);

/// 启动店主机服务端前的回调（用于让出同步端口）。
typedef HubBeforeServerStart = Future<void> Function();

/// 店主机档同步协调器：按当前店铺配置启动店主机服务端或终端同步。
///
/// 终端同步失败不会阻塞本地收银：收银事件先写入本地账本，协调器在店主机
/// 恢复可达后按 [syncInterval] 周期重试并补齐双向事件。
final class HubSyncCoordinator {
  HubSyncCoordinator({
    required SyncLedger ledger,
    StoreHostSyncServer? server,
    HubSyncClient? client,
    this.serverPort = ManualPeerAddress.defaultPort,
    this.syncInterval = const Duration(seconds: 30),
    DateTime Function()? clock,
    HubSyncStatusListener? onStatusChanged,
    HubBeforeServerStart? beforeServerStart,
    DeviceKeyPair? deviceKeyPair,
    Future<PairingRegistry> Function()? registryLoader,
    SyncStatusStore? statusStore,
  }) : _server =
           server ??
           StoreHostSyncServer(
             ledger: ledger,
             registryLoader: registryLoader,
             identityKeyPair: deviceKeyPair,
           ),
       _client =
           client ??
           HubSyncClient(
             ledger: ledger,
             deviceKeyPair: deviceKeyPair,
             statusStore: statusStore,
           ),
       _clock = clock ?? DateTime.now,
       _onStatusChanged = onStatusChanged,
       _beforeServerStart = beforeServerStart;

  final StoreHostSyncServer _server;
  final HubSyncClient _client;

  /// 店主机服务端默认监听端口。
  final int serverPort;

  /// 终端向店主机重试同步的周期。
  final Duration syncInterval;

  final DateTime Function() _clock;
  final HubSyncStatusListener? _onStatusChanged;
  final HubBeforeServerStart? _beforeServerStart;

  StoreConfig? _config;
  HubSyncStatus _status = const HubSyncStatus(mode: HubSyncMode.inactive);
  Timer? _syncTimer;
  bool _syncing = false;
  bool _disposed = false;
  int _generation = 0;
  Future<void> _serial = Future<void>.value();

  /// 当前运行时状态。
  HubSyncStatus get status => _status;

  /// 从本地存储恢复上次保存的店主机同步状态（应用启动时调用）。
  Future<void> restoreStatuses() => _client.restoreStatuses();

  /// 应用店铺配置：店主机启动服务端，终端启动周期同步，其他拓扑停用。
  Future<void> applyConfig(StoreConfig? config) {
    final generation = ++_generation;
    return _enqueue(() => _applyConfig(config, generation));
  }

  Future<void> _applyConfig(StoreConfig? config, int generation) async {
    if (_disposed || generation != _generation) {
      return;
    }
    _config = config;
    _syncTimer?.cancel();
    _syncTimer = null;

    if (config != null && config.isStoreHost) {
      await _startServer(config, generation);
      return;
    }

    await _server.stop();
    if (_disposed || generation != _generation) {
      return;
    }

    if (config != null && config.isHubTerminal) {
      _status = HubSyncStatus(
        mode: HubSyncMode.terminal,
        config: config,
        peerStatus: config.hub == null ? null : _client.statusFor(config.hub!),
      );
      _notify();
      if (config.hub == null) {
        return;
      }
      _syncTimer = Timer.periodic(
        syncInterval,
        (Timer timer) => unawaited(syncNow()),
      );
      await _syncNowInternal(generation);
      return;
    }

    _status = HubSyncStatus(mode: HubSyncMode.inactive, config: config);
    _notify();
  }

  /// 立即与店主机同步一次；失败只记录状态，不向调用方抛出。
  ///
  /// 返回 null 表示当前不是店主机档终端、店主机未配置或同步失败。
  Future<SyncResult?> syncNow() {
    final generation = _generation;
    return _enqueue(() => _syncNowInternal(generation));
  }

  Future<SyncResult?> _syncNowInternal(int generation) async {
    if (_disposed || generation != _generation) {
      return null;
    }
    final config = _config;
    final hub = config?.hub;
    if (config == null || !config.isHubTerminal || hub == null) {
      return null;
    }
    if (_syncing) {
      return null;
    }
    _syncing = true;
    _status = HubSyncStatus(
      mode: _status.mode,
      config: _status.config,
      serverRunning: _status.serverRunning,
      serverPort: _status.serverPort,
      syncing: true,
      lastResult: _status.lastResult,
      lastError: _status.lastError,
      lastSyncedAt: _status.lastSyncedAt,
      peerStatus: _status.peerStatus,
    );
    _notify();
    try {
      final result = await _client.syncHub(hub);
      if (!_disposed) {
        final bool success = result.complete && result.rejected.isEmpty;
        _status = HubSyncStatus(
          mode: _status.mode,
          config: _status.config,
          syncing: false,
          lastResult: result,
          lastError: success ? null : describeIncompleteSync(result),
          lastSyncedAt: success ? _clock() : _status.lastSyncedAt,
          peerStatus: _client.statusFor(hub),
        );
        _notify();
      }
      return result;
    } on Object catch (error) {
      if (!_disposed) {
        _status = HubSyncStatus(
          mode: _status.mode,
          config: _status.config,
          syncing: false,
          lastResult: _status.lastResult,
          lastError: error.toString(),
          lastSyncedAt: _status.lastSyncedAt,
          peerStatus: _client.statusFor(hub),
        );
        _notify();
      }
      return null;
    } finally {
      _syncing = false;
    }
  }

  /// 停止后台同步并释放店主机端口。
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _generation++;
    _syncTimer?.cancel();
    _syncTimer = null;
    await _server.stop();
  }

  Future<void> _startServer(StoreConfig config, int generation) async {
    Object? lastError;
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        await _beforeServerStart?.call();
        final int port = await _server.start(port: serverPort);
        if (_disposed || generation != _generation) {
          await _server.stop();
          return;
        }
        _status = HubSyncStatus(
          mode: HubSyncMode.storeHost,
          config: config,
          serverRunning: true,
          serverPort: port,
        );
        _notify();
        return;
      } on SocketException catch (error) {
        lastError = error;
        if (attempt == 4) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    throw lastError ?? StateError('无法启动主收银机同步服务');
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serial = _serial.then((_) async {
      try {
        completer.complete(await action());
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  void _notify() {
    _onStatusChanged?.call(_status);
  }
}
