import 'package:flutter/foundation.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';

/// Drives the two-device LAN sync UI and the 1000-event benchmark.
class SyncController extends ChangeNotifier {
  SyncController({required SqliteEventStore store}) : _store = store;

  final SqliteEventStore _store;

  SpikeSyncServer? _server;
  bool _busy = false;
  String _status = '同步服务未启动';
  String _addresses = '';
  SyncResult? _lastResult;
  Duration? _lastBenchmarkDuration;
  int _lastBenchmarkCount = 0;

  bool get serverRunning => _server?.isRunning ?? false;

  bool get busy => _busy;

  String get status => _status;

  String get addresses => _addresses;

  SyncResult? get lastResult => _lastResult;

  Duration? get lastBenchmarkDuration => _lastBenchmarkDuration;

  int get lastBenchmarkCount => _lastBenchmarkCount;

  Future<void> startServer({int port = 8765}) async {
    if (_server != null) {
      return;
    }
    _setBusy(true, '正在启动同步服务…');
    try {
      final server = SpikeSyncServer(store: _store);
      await server.start(port: port);
      _server = server;
      final addresses = await SpikeSyncServer.localAddresses();
      _addresses = addresses.isEmpty ? '未发现局域网 IPv4 地址' : addresses.join(' / ');
      _status = '同步服务已启动，端口 $port';
    } on Object catch (error) {
      _status = '启动失败：$error';
    } finally {
      _setBusy(false);
    }
  }

  Future<void> stopServer() async {
    _setBusy(true, '正在停止同步服务…');
    try {
      await _server?.stop();
      _server = null;
      _status = '同步服务已停止';
    } on Object catch (error) {
      _status = '停止失败：$error';
    } finally {
      _setBusy(false);
    }
  }

  Future<void> syncFrom(String host) async {
    if (_busy) {
      return;
    }
    _setBusy(true, '正在与 $host 同步…');
    try {
      final result = await SpikeSyncClient(store: _store).sync(host: host);
      _lastResult = result;
      _status =
          '同步完成：接收 ${result.received} 条，发送 ${result.sent} 条，'
          '重复 ${result.duplicates} 条，用时 ${result.duration.inMilliseconds} ms';
    } on Object catch (error) {
      _status = '同步失败：$error';
    } finally {
      _setBusy(false);
    }
  }

  Future<void> generateBenchmarkEvents({int count = 1000}) async {
    if (_busy) {
      return;
    }
    _setBusy(true, '正在生成 $count 条基准事件…');
    try {
      final storeId = _store.meta('store_id') ?? 'spike-store';
      final deviceId = _store.meta('device_id') ?? 'unknown-device';
      final startSeq = _store.nextSeq(deviceId);
      final events = <StoredEvent>[
        for (var index = 0; index < count; index++)
          StoredEvent.create(
            storeId: storeId,
            deviceId: deviceId,
            seq: startSeq + index,
            type: 'spike.bench',
            payload: <String, Object?>{'index': index, 'source': 'benchmark'},
          ),
      ];
      final stopwatch = Stopwatch()..start();
      final inserted = _store.appendBatch(events);
      stopwatch.stop();
      _lastBenchmarkDuration = stopwatch.elapsed;
      _lastBenchmarkCount = inserted;
      _status =
          '已生成 $inserted 条基准事件，用时 '
          '${stopwatch.elapsedMilliseconds} ms';
    } on Object catch (error) {
      _status = '生成失败：$error';
    } finally {
      _setBusy(false);
    }
  }

  Future<void> shutdown() async {
    await _server?.stop();
    _server = null;
  }

  void _setBusy(bool value, [String? status]) {
    _busy = value;
    if (status != null) {
      _status = status;
    }
    notifyListeners();
  }
}
