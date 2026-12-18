import 'dart:async';
import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';

import 'sync_status_store.dart';

/// 单条对端链路的状态。
enum SyncLinkState {
  /// 尚未尝试同步。
  unknown,

  /// 最近一次同步成功且数据新鲜。
  fresh,

  /// 最近一次同步成功但已超过新鲜阈值。
  stale,

  /// 最近一次尝试失败。
  unreachable,
}

/// 对端同步状态（不做全局在线状态）。
final class SyncPeerStatus {
  SyncPeerStatus({required this.peerId});

  final String peerId;

  DateTime? lastAttemptAt;
  DateTime? lastSuccessAt;
  DateTime? lastFailureAt;
  int consecutiveFailures = 0;
  String? lastError;

  /// 最近一次不完整同步的缺口事件数。
  int lastMissingPeerEvents = 0;

  /// 最近一次同步被拒绝的事件明细。
  List<SyncRejectedEvent> lastRejected = const <SyncRejectedEvent>[];

  /// 最近一次同步开始时对端的版本向量。
  VersionVector peerVector = const <String, int>{};

  SyncLinkState stateAt({required DateTime now, required Duration freshFor}) {
    if (lastAttemptAt == null) {
      return SyncLinkState.unknown;
    }
    final failure = lastFailureAt;
    final success = lastSuccessAt;
    if (failure != null && (success == null || failure.isAfter(success))) {
      return SyncLinkState.unreachable;
    }
    if (success == null) {
      return SyncLinkState.unknown;
    }
    return now.difference(success) <= freshFor
        ? SyncLinkState.fresh
        : SyncLinkState.stale;
  }

  /// 序列化为可落盘的 JSON 对象。
  Map<String, Object?> toJson() => <String, Object?>{
    'peer_id': peerId,
    'last_attempt_at': lastAttemptAt?.toIso8601String(),
    'last_success_at': lastSuccessAt?.toIso8601String(),
    'last_failure_at': lastFailureAt?.toIso8601String(),
    'consecutive_failures': consecutiveFailures,
    'last_error': lastError,
    'last_missing_peer_events': lastMissingPeerEvents,
    'last_rejected': <Object?>[
      for (final SyncRejectedEvent event in lastRejected) event.toJson(),
    ],
    'peer_vector': peerVector,
  };

  /// 从 JSON 对象恢复对端状态。
  factory SyncPeerStatus.fromJson(Map<String, Object?> json, {String? peerId}) {
    final SyncPeerStatus status = SyncPeerStatus(
      peerId: peerId ?? json['peer_id'] as String? ?? '',
    );
    status.lastAttemptAt = _decodeTime(json['last_attempt_at']);
    status.lastSuccessAt = _decodeTime(json['last_success_at']);
    status.lastFailureAt = _decodeTime(json['last_failure_at']);
    status.consecutiveFailures = _decodeCount(json['consecutive_failures']);
    status.lastError = json['last_error'] as String?;
    status.lastMissingPeerEvents = _decodeCount(
      json['last_missing_peer_events'],
    );
    status.lastRejected = _decodeRejectedEvents(json['last_rejected']);
    status.peerVector = _decodeVersionVector(json['peer_vector']);
    return status;
  }
}

/// 应用层同步服务：管理每台对端的链路状态与重试。
///
/// 具体传输由 [SyncMessageChannel] 提供；本服务只负责驱动协议与记录状态，
/// 可在纯 Dart 测试中用内存通道替换。
final class SyncService {
  SyncService({
    required SyncLedger ledger,
    this.freshFor = const Duration(minutes: 5),
    DateTime Function()? clock,
    SyncClient Function()? clientFactory,
    DeviceKeyPair? deviceKeyPair,
    SyncStatusStore? statusStore,
  }) : _ledger = ledger,
       _clock = clock ?? DateTime.now,
       _clientFactory = clientFactory,
       _deviceKeyPair = deviceKeyPair,
       _statusStore = statusStore;

  final Duration freshFor;
  final DateTime Function() _clock;
  final SyncClient Function()? _clientFactory;
  final DeviceKeyPair? _deviceKeyPair;
  final SyncLedger _ledger;
  final SyncStatusStore? _statusStore;

  /// 当前同步账本。
  SyncLedger get ledger => _ledger;

  final Map<String, SyncPeerStatus> _peers = <String, SyncPeerStatus>{};

  /// 全部对端状态快照。
  Map<String, SyncPeerStatus> get peers =>
      Map<String, SyncPeerStatus>.unmodifiable(_peers);

  /// 从本地存储恢复上次保存的对端状态（应用启动时调用）。
  ///
  /// 没有存储或状态文件损坏时保持初始状态，不阻塞应用启动。
  Future<void> restoreStatuses() async {
    final SyncStatusStore? store = _statusStore;
    if (store == null) {
      return;
    }
    try {
      final String? raw = await store.read();
      if (raw == null || raw.trim().isEmpty) {
        return;
      }
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return;
      }
      final Object? peers = decoded['peers'];
      if (peers is! Map) {
        return;
      }
      for (final MapEntry<Object?, Object?> entry in peers.entries) {
        final Object? key = entry.key;
        final Object? value = entry.value;
        if (key is! String || value is! Map) {
          continue;
        }
        _peers[key] = SyncPeerStatus.fromJson(
          Map<String, Object?>.from(value),
          peerId: key,
        );
      }
    } on Object {
      // 状态文件损坏时按无已保存状态处理，不阻塞启动。
    }
  }

  /// 指定对端状态；未知对端返回初始状态。
  SyncPeerStatus statusFor(String peerId) {
    return _peers.putIfAbsent(peerId, () => SyncPeerStatus(peerId: peerId));
  }

  /// 指定对端的当前链路状态。
  SyncLinkState stateFor(String peerId, {DateTime? now}) {
    return statusFor(peerId).stateAt(now: now ?? _clock(), freshFor: freshFor);
  }

  /// 通过 [channel] 与 [peerId] 执行一次同步并更新链路状态。
  ///
  /// 只有 `complete && rejected.isEmpty` 才记为成功；拉取不完整或事件被
  /// 拒绝都按失败处理，避免界面显示虚假「数据新鲜」。
  Future<SyncResult> syncWith(
    String peerId,
    SyncMessageChannel channel, {
    String? expectedPeerDeviceId,
    String? expectedPeerPublicKey,
  }) async {
    final status = statusFor(peerId);
    status.lastAttemptAt = _clock();
    try {
      final result = await _createClient(
        expectedPeerDeviceId: expectedPeerDeviceId,
        expectedPeerPublicKey: expectedPeerPublicKey,
      ).sync(channel);
      status.peerVector = result.peerVector;
      if (result.complete && result.rejected.isEmpty) {
        status
          ..lastSuccessAt = _clock()
          ..consecutiveFailures = 0
          ..lastError = null
          ..lastMissingPeerEvents = 0
          ..lastRejected = const <SyncRejectedEvent>[];
      } else {
        status
          ..lastFailureAt = _clock()
          ..consecutiveFailures = status.consecutiveFailures + 1
          ..lastError = describeIncompleteSync(result)
          ..lastMissingPeerEvents = result.missingPeerEvents
          ..lastRejected = result.rejected;
      }
      return result;
    } on Object catch (error) {
      status
        ..lastFailureAt = _clock()
        ..consecutiveFailures = status.consecutiveFailures + 1
        ..lastError = error.toString()
        ..lastMissingPeerEvents = 0
        ..lastRejected = const <SyncRejectedEvent>[];
      rethrow;
    } finally {
      await _persistStatuses();
    }
  }

  Future<void> _persistStatuses() async {
    final SyncStatusStore? store = _statusStore;
    if (store == null) {
      return;
    }
    try {
      await store.write(
        jsonEncode(<String, Object?>{
          'version': 1,
          'peers': <String, Object?>{
            for (final MapEntry<String, SyncPeerStatus> entry in _peers.entries)
              entry.key: entry.value.toJson(),
          },
        }),
      );
    } on Object {
      // 持久化失败只影响重启后的展示，不影响本次同步结果。
    }
  }

  SyncClient _createClient({
    String? expectedPeerDeviceId,
    String? expectedPeerPublicKey,
  }) {
    final factory = _clientFactory;
    if (factory != null) {
      return factory();
    }
    return SyncClient(
      ledger: _ledger,
      deviceKeyPair: _deviceKeyPair,
      expectedPeerDeviceId: expectedPeerDeviceId,
      expectedPeerPublicKey: expectedPeerPublicKey,
    );
  }

  /// 带有限重试的同步。
  ///
  /// [connect] 每次尝试都会创建一条新通道；失败后按 [retryDelay] 等待。
  Future<SyncResult> syncWithRetry(
    String peerId,
    SyncMessageChannel Function() connect, {
    int maxAttempts = 3,
    Duration retryDelay = const Duration(seconds: 1),
  }) async {
    if (maxAttempts < 1) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts', 'must be >= 1');
    }
    SyncException? lastError;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        return await syncWith(peerId, connect());
      } on SyncException catch (error) {
        lastError = error;
        if (attempt < maxAttempts && retryDelay > Duration.zero) {
          await Future<void>.delayed(retryDelay);
        }
      }
    }
    throw lastError ??
        const SyncException(
          SyncErrorCode.remoteError,
          'sync failed without an error',
        );
  }
}

/// 生成不完整同步的可读错误摘要（供状态页与协调器展示）。
String describeIncompleteSync(SyncResult result) {
  final parts = <String>[];
  if (result.missingPeerEvents > 0) {
    parts.add('incomplete：缺少 ${result.missingPeerEvents} 条对端事件');
  }
  if (result.rejected.isNotEmpty) {
    final first = result.rejected.first;
    parts.add(
      'rejected：${result.rejected.length} 条被拒绝（${first.code}: ${first.message}）',
    );
  }
  return parts.isEmpty ? 'incomplete：同步未完整完成' : parts.join('；');
}

DateTime? _decodeTime(Object? value) {
  if (value is! String) {
    return null;
  }
  return DateTime.tryParse(value);
}

int _decodeCount(Object? value) => value is int ? value : 0;

List<SyncRejectedEvent> _decodeRejectedEvents(Object? value) {
  if (value is! List) {
    return const <SyncRejectedEvent>[];
  }
  final List<SyncRejectedEvent> events = <SyncRejectedEvent>[];
  for (final Object? item in value) {
    if (item is Map) {
      try {
        events.add(SyncRejectedEvent.fromJson(Map<String, Object?>.from(item)));
      } on Object {
        // 跳过无法解析的历史明细，其余状态照常恢复。
      }
    }
  }
  return events;
}

Map<String, int> _decodeVersionVector(Object? value) {
  if (value is! Map) {
    return const <String, int>{};
  }
  final Map<String, int> vector = <String, int>{};
  for (final MapEntry<Object?, Object?> entry in value.entries) {
    final Object? key = entry.key;
    final Object? count = entry.value;
    if (key is String && count is int) {
      vector[key] = count;
    }
  }
  return vector;
}
