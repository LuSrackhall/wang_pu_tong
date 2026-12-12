import 'dart:async';
import 'dart:io';

import 'package:ledger_core/ledger_core.dart';

import '../../features/sync/data/sync_engine.dart';
import '../hub/store_host_sync_server.dart';

/// 对等同步运行时快照。
final class PeerSyncStatus {
  const PeerSyncStatus({
    required this.running,
    this.port = 0,
    this.syncing = false,
    this.lastPassAt,
    this.peers = const <String>[],
    this.lastError,
  });

  /// 是否作为对等节点监听同步端口。
  final bool running;

  /// 实际监听端口；未监听时为 0。
  final int port;

  /// 是否正在执行一轮对等同步。
  final bool syncing;

  /// 最近一轮同步完成时间。
  final DateTime? lastPassAt;

  /// 参与本轮同步的已配对设备 ID。
  final List<String> peers;

  /// 最近一轮同步中的错误摘要；全部成功时为 null。
  final String? lastError;
}

typedef PeerSyncStatusListener = void Function(PeerSyncStatus status);

/// 同店多机档（peer topology）对等同步协调器。
///
/// 在 [StoreTopology.peer] 下启动 [StoreHostSyncServer]（共享同一
/// [SyncLedger]，端口 8765）并对每台同店已配对设备执行周期双向同步；
/// 其他拓扑下停止监听与定时器。所有配置切换与同步轮次串行执行，快速
/// 切换拓扑时旧回调不会覆盖新状态。
final class PeerSyncCoordinator {
  PeerSyncCoordinator({
    required SyncLedger ledger,
    required Future<List<PairedDevice>> Function() pairedDevices,
    StoreHostSyncServer? server,
    SyncEngine? engine,
    this.serverPort = ManualPeerAddress.defaultPort,
    this.syncInterval = const Duration(seconds: 30),
    DateTime Function()? clock,
    PeerSyncStatusListener? onStatusChanged,
    DeviceKeyPair? deviceKeyPair,
    Future<PairingRegistry> Function()? registryLoader,
  }) : _pairedDevices = pairedDevices,
       _server =
           server ??
           StoreHostSyncServer(
             ledger: ledger,
             advertisedRole: StoreRole.terminal,
             registryLoader: registryLoader,
             identityKeyPair: deviceKeyPair,
           ),
       _engine =
           engine ?? SyncEngine(ledger: ledger, deviceKeyPair: deviceKeyPair),
       _clock = clock ?? DateTime.now,
       _onStatusChanged = onStatusChanged;

  final Future<List<PairedDevice>> Function() _pairedDevices;
  final StoreHostSyncServer _server;
  final SyncEngine _engine;

  /// 对等同步端口，默认 8765。
  final int serverPort;

  /// 周期同步间隔。
  final Duration syncInterval;

  final DateTime Function() _clock;
  final PeerSyncStatusListener? _onStatusChanged;

  PeerSyncStatus _status = const PeerSyncStatus(running: false);
  StoreConfig? _config;
  Timer? _timer;
  bool _syncing = false;
  bool _disposed = false;
  int _generation = 0;
  Future<void> _serial = Future<void>.value();

  /// 当前运行时状态。
  PeerSyncStatus get status => _status;

  /// 应用店铺配置：peer 拓扑启动监听与周期同步，其他拓扑停止。
  Future<void> applyConfig(StoreConfig? config) {
    final generation = ++_generation;
    return _enqueue(() async {
      if (_disposed || generation != _generation) {
        return;
      }
      _config = config;
      _timer?.cancel();
      _timer = null;
      await _server.stop();
      if (config == null || config.topology != StoreTopology.peer) {
        _status = PeerSyncStatus(
          running: false,
          lastPassAt: _status.lastPassAt,
        );
        _notify();
        return;
      }
      Object? lastError;
      var port = 0;
      for (var attempt = 0; attempt < 5; attempt++) {
        try {
          port = await _server.start(port: serverPort);
          lastError = null;
          break;
        } on SocketException catch (error) {
          lastError = error;
          if (attempt == 4) {
            rethrow;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      if (lastError != null) {
        throw lastError;
      }
      if (_disposed || generation != _generation) {
        await _server.stop();
        return;
      }
      _status = PeerSyncStatus(
        running: true,
        port: port,
        lastPassAt: _status.lastPassAt,
        peers: _status.peers,
      );
      _notify();
      _timer = Timer.periodic(
        syncInterval,
        (Timer timer) => unawaited(syncNow()),
      );
      await _runSyncPass(generation);
    });
  }

  /// 立即执行一轮对等同步；失败只记录状态，不向调用方抛出。
  Future<void> syncNow() {
    final generation = _generation;
    return _enqueue(() async {
      if (_disposed || generation != _generation) {
        return;
      }
      await _runSyncPass(generation);
    });
  }

  Future<void> _runSyncPass(int generation) async {
    final config = _config;
    if (_disposed ||
        generation != _generation ||
        config == null ||
        config.topology != StoreTopology.peer ||
        _syncing ||
        !_server.isRunning) {
      return;
    }
    _syncing = true;
    final peers = <String>[];
    final errors = <String>[];
    _status = PeerSyncStatus(
      running: _status.running,
      port: _status.port,
      syncing: true,
      lastPassAt: _status.lastPassAt,
      peers: _status.peers,
      lastError: _status.lastError,
    );
    _notify();
    try {
      final devices = await _pairedDevices();
      for (final device in devices) {
        if (_disposed || generation != _generation) {
          return;
        }
        if (device.storeId != config.storeId) {
          continue;
        }
        peers.add(device.deviceId);
        try {
          await _engine.syncPeer(device);
        } on Object catch (error) {
          errors.add('${device.displayName}: $error');
        }
      }
      if (_disposed || generation != _generation) {
        return;
      }
      _status = PeerSyncStatus(
        running: _status.running,
        port: _status.port,
        syncing: false,
        lastPassAt: _clock(),
        peers: List<String>.unmodifiable(peers),
        lastError: errors.isEmpty ? null : errors.join('；'),
      );
      _notify();
    } finally {
      _syncing = false;
    }
  }

  /// 停止监听与定时器。
  Future<void> dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _timer = null;
    return _server.stop();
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
