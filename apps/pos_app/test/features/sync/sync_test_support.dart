import 'dart:async';

import 'package:ledger_core/ledger_core.dart';

/// 构造测试用已配对设备。
PairedDevice testPairedDevice({
  String deviceId = 'peer-1',
  String displayName = '收银副机',
  List<String> addresses = const <String>['192.168.1.20:8765'],
}) {
  return PairedDevice(
    deviceId: deviceId,
    displayName: displayName,
    publicKey: 'test-public-key-$deviceId',
    storeId: 'store-1',
    addresses: addresses,
    pairedAt: DateTime.utc(2026, 1, 1),
  );
}

/// 向内存账本追加测试事件。
void appendTestEvents(MemorySyncLedger ledger, int count) {
  ledger.appendBatch(<LedgerEvent>[
    for (var index = 1; index <= count; index++)
      LedgerEvent.create(
        storeId: ledger.storeId,
        deviceId: ledger.deviceId,
        seq: index,
        type: 'store.settings_updated',
        payload: <String, Object?>{
          'key': 'sync.test',
          'value': <String, Object?>{'index': index},
          'operator_id': 'test',
        },
        now: DateTime.utc(2026, 1, 1).add(Duration(milliseconds: index)),
      ),
  ]);
}

/// 一对互连的内存同步通道。
final class MemoryChannelPair {
  MemoryChannelPair() {
    client = MemoryChannel();
    server = MemoryChannel();
    client.peer = server;
    server.peer = client;
  }

  late final MemoryChannel client;
  late final MemoryChannel server;
}

/// 进程内消息通道，用于同步协议测试。
final class MemoryChannel implements SyncMessageChannel {
  MemoryChannel? peer;
  final List<Map<String, Object?>> _inbox = <Map<String, Object?>>[];
  Completer<void>? _signal;
  bool _closed = false;

  @override
  Future<void> send(Map<String, Object?> message) async {
    final MemoryChannel? target = peer;
    if (_closed || target == null) {
      throw const SyncException(
        SyncErrorCode.transportClosed,
        'channel closed',
      );
    }
    target._inbox.add(Map<String, Object?>.from(message));
    target._wake();
  }

  @override
  Future<Map<String, Object?>> receive({Duration? timeout}) async {
    while (_inbox.isEmpty) {
      if (_closed) {
        throw const SyncException(
          SyncErrorCode.transportClosed,
          'channel closed',
        );
      }
      final Completer<void> signal = _signal ??= Completer<void>();
      if (timeout == null) {
        await signal.future;
      } else {
        await signal.future.timeout(
          timeout,
          onTimeout: () {
            if (identical(_signal, signal)) {
              _signal = null;
            }
            throw const SyncException(
              SyncErrorCode.transportClosed,
              'channel receive timed out',
            );
          },
        );
      }
    }
    return _inbox.removeAt(0);
  }

  void _wake() {
    final Completer<void>? signal = _signal;
    if (signal != null && !signal.isCompleted) {
      signal.complete();
    }
    _signal = null;
  }

  @override
  Future<void> close() async {
    _closed = true;
    _wake();
    final MemoryChannel? target = peer;
    if (target != null && !target._closed) {
      target._closed = true;
      target._wake();
    }
  }
}
