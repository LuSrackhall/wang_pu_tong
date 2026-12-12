import 'dart:async';

import 'package:ledger_core/ledger_core.dart';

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
  }) : _ledger = ledger,
       _clock = clock ?? DateTime.now,
       _clientFactory = clientFactory,
       _deviceKeyPair = deviceKeyPair;

  final Duration freshFor;
  final DateTime Function() _clock;
  final SyncClient Function()? _clientFactory;
  final DeviceKeyPair? _deviceKeyPair;
  final SyncLedger _ledger;

  final Map<String, SyncPeerStatus> _peers = <String, SyncPeerStatus>{};

  /// 全部对端状态快照。
  Map<String, SyncPeerStatus> get peers =>
      Map<String, SyncPeerStatus>.unmodifiable(_peers);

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
