import 'dart:async';

import 'package:ledger_core/ledger_core.dart';

/// 进程内双向消息通道对，模拟一条可靠传输连接。
final class MemoryChannelPair {
  MemoryChannelPair() {
    client = MemorySyncChannel._();
    server = MemorySyncChannel._();
    client.peer = server;
    server.peer = client;
  }

  late final MemorySyncChannel client;
  late final MemorySyncChannel server;
}

/// 带队列的进程内消息通道。
final class MemorySyncChannel implements SyncMessageChannel {
  MemorySyncChannel._();

  MemorySyncChannel? peer;
  final List<Map<String, Object?>> _inbox = <Map<String, Object?>>[];
  Completer<void>? _signal;
  bool _closed = false;

  @override
  Future<void> send(Map<String, Object?> message) async {
    final target = peer;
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
    final deadline = timeout == null ? null : DateTime.now().add(timeout);
    while (_inbox.isEmpty) {
      if (_closed) {
        throw const SyncException(
          SyncErrorCode.transportClosed,
          'channel closed',
        );
      }
      final signal = _signal ??= Completer<void>();
      if (deadline == null) {
        await signal.future;
      } else {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          throw const SyncException(
            SyncErrorCode.transportClosed,
            'channel receive timed out',
          );
        }
        await signal.future.timeout(
          remaining,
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
    final signal = _signal;
    if (signal != null && !signal.isCompleted) {
      signal.complete();
    }
    _signal = null;
  }

  @override
  Future<void> close() async {
    _closed = true;
    _wake();
    final target = peer;
    if (target != null && !target._closed) {
      target._closed = true;
      target._wake();
    }
  }
}

/// 在第 [failAfter] 次 [receive] 时注入断线错误的通道包装。
final class FailAfterReceiveChannel implements SyncMessageChannel {
  FailAfterReceiveChannel(this._inner, {required this.failAfter});

  final SyncMessageChannel _inner;
  final int failAfter;
  int _received = 0;

  @override
  Future<Map<String, Object?>> receive({Duration? timeout}) async {
    if (_received >= failAfter) {
      await _inner.close();
      throw const SyncException(
        SyncErrorCode.transportClosed,
        'injected transport failure',
      );
    }
    _received++;
    return _inner.receive(timeout: timeout);
  }

  @override
  Future<void> send(Map<String, Object?> message) => _inner.send(message);

  @override
  Future<void> close() => _inner.close();
}

/// 收集服务端事件批次后按逆序交付并在批次内打乱/重复事件的通道包装。
///
/// 用于验证客户端对乱序批次、乱序事件与重复投递的容忍度。
final class ReorderingReceiveChannel implements SyncMessageChannel {
  ReorderingReceiveChannel(this._inner);

  final SyncMessageChannel _inner;
  final List<Map<String, Object?>> _buffered = <Map<String, Object?>>[];
  final List<Map<String, Object?>> _deferred = <Map<String, Object?>>[];

  @override
  Future<Map<String, Object?>> receive({Duration? timeout}) async {
    if (_deferred.isNotEmpty) {
      return _deferred.removeAt(0);
    }
    final message = await _inner.receive(timeout: timeout);
    final type = message['type'];
    if (type == SyncMessageType.events) {
      _buffered.add(message);
      return receive(timeout: timeout);
    }
    if (type == SyncMessageType.eventsDone && _buffered.isNotEmpty) {
      final reordered = _buffered.reversed.map(_copyBatch).toList();
      _buffered.clear();
      reordered.insert(0, _copyBatch(reordered.first));
      _deferred.addAll(reordered);
      _deferred.add(message);
      return _deferred.removeAt(0);
    }
    return message;
  }

  Map<String, Object?> _copyBatch(Map<String, Object?> batch) {
    final copy = Map<String, Object?>.from(batch);
    final events = (batch['events']! as List<Object?>)
        .map((raw) => Map<String, Object?>.from(raw! as Map))
        .toList();
    if (events.length > 1) {
      final first = events.removeAt(0);
      events.add(first);
    }
    if (events.isNotEmpty) {
      events.add(Map<String, Object?>.from(events.first));
    }
    copy['events'] = events;
    return copy;
  }

  @override
  Future<void> send(Map<String, Object?> message) => _inner.send(message);

  @override
  Future<void> close() => _inner.close();
}

/// 构造一条确定性的 `store.settings_updated` 事件。
LedgerEvent buildSettingsEvent({
  required String deviceId,
  required int seq,
  required int order,
  String storeId = 'store-1',
  String key = 'sync.test',
}) {
  final now = DateTime.utc(2026, 1, 1).add(Duration(milliseconds: order));
  return LedgerEvent.create(
    storeId: storeId,
    deviceId: deviceId,
    seq: seq,
    type: 'store.settings_updated',
    payload: <String, Object?>{
      'key': key,
      'value': <String, Object?>{'index': seq},
      'operator_id': 'test',
    },
    now: now,
  );
}

/// 向 [ledger] 追加 [count] 条本地事件。
void appendSettingsEvents(
  MemorySyncLedger ledger,
  int count, {
  String? deviceId,
  int startSeq = 1,
  int orderOffset = 0,
}) {
  final events = <LedgerEvent>[
    for (var index = 0; index < count; index++)
      buildSettingsEvent(
        deviceId: deviceId ?? ledger.deviceId,
        seq: startSeq + index,
        order: orderOffset + index,
      ),
  ];
  ledger.appendBatch(events);
}

/// 投影内容的稳定指纹，用于比较两台设备的账目是否一致。
String projectionFingerprint(MemorySyncLedger ledger) {
  return ledger.projection.snapshot().contentHash;
}

/// 构造一条确定性的 `stock.unit.created` 事件。
LedgerEvent buildStockUnitCreatedEvent({
  required String deviceId,
  required int seq,
  required int order,
  required String stockUnitId,
  String productId = 'product-1',
  String name = '测试商品',
  String category = '测试分类',
  String barcode = '6901234567890',
  String unit = '件',
  int priceCents = 350,
  String operatorId = 'op-1',
  String storeId = 'store-1',
}) {
  final now = DateTime.utc(2026, 1, 1).add(Duration(milliseconds: order));
  return LedgerEvent.create(
    storeId: storeId,
    deviceId: deviceId,
    seq: seq,
    type: 'stock.unit.created',
    payload: <String, Object?>{
      'stock_unit_id': stockUnitId,
      'product_id': productId,
      'name': name,
      'category': category,
      'barcode': barcode,
      'unit': unit,
      'price_cents': priceCents,
      'operator_id': operatorId,
    },
    now: now,
  );
}

/// 构造一条确定性的 `stock.unit.deleted` 事件。
LedgerEvent buildStockUnitDeletedEvent({
  required String deviceId,
  required int seq,
  required int order,
  required String stockUnitId,
  String reason = '误建',
  String operatorId = 'op-1',
  String storeId = 'store-1',
}) {
  final now = DateTime.utc(2026, 1, 1).add(Duration(milliseconds: order));
  return LedgerEvent.create(
    storeId: storeId,
    deviceId: deviceId,
    seq: seq,
    type: 'stock.unit.deleted',
    payload: <String, Object?>{
      'stock_unit_id': stockUnitId,
      'reason': reason,
      'operator_id': operatorId,
    },
    now: now,
  );
}
