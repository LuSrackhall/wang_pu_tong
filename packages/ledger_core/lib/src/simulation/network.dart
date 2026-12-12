import 'dart:math' as math;

import 'deterministic_random.dart';
import 'simulation_scheduler.dart';
import 'virtual_clock.dart';

/// 虚拟网络链路参数。
class NetworkProfile {
  const NetworkProfile({
    this.baseLatencyMs = 20,
    this.jitterMs = 10,
    this.lossProbability = 0,
    this.duplicationProbability = 0,
  });

  factory NetworkProfile.fromJson(Map<String, Object?> json) {
    return NetworkProfile(
      baseLatencyMs: _requireInt(json, 'base_latency_ms'),
      jitterMs: _requireInt(json, 'jitter_ms'),
      lossProbability: _requireDouble(json, 'loss_probability'),
      duplicationProbability: _requireDouble(json, 'duplication_probability'),
    );
  }

  /// 基础单向延迟（毫秒）。
  final int baseLatencyMs;

  /// 延迟抖动幅度（毫秒）；实际延迟在 base±jitter 间随机，因此会自然乱序。
  final int jitterMs;

  /// 丢包概率。
  final double lossProbability;

  /// 消息重复投递概率。
  final double duplicationProbability;

  Map<String, Object?> toJson() => <String, Object?>{
    'base_latency_ms': baseLatencyMs,
    'jitter_ms': jitterMs,
    'loss_probability': lossProbability,
    'duplication_probability': duplicationProbability,
  };
}

/// 网络故障类型。
enum NetworkFaultKind {
  /// 两台设备之间的链路分区。
  partition('partition'),

  /// 单台设备与其他所有设备隔离。
  isolation('isolation');

  const NetworkFaultKind(this.wireName);

  final String wireName;

  static NetworkFaultKind parse(String value) {
    for (final kind in values) {
      if (kind.wireName == value) {
        return kind;
      }
    }
    throw FormatException('unknown network fault kind: $value');
  }
}

/// 指定时间窗口内生效的网络故障。
class NetworkFaultWindow {
  const NetworkFaultWindow({
    required this.kind,
    required this.devices,
    required this.startMs,
    required this.endMs,
  });

  final NetworkFaultKind kind;

  /// partition 为两台设备，isolation 为一台设备。
  final List<String> devices;
  final int startMs;
  final int endMs;

  bool isActiveAt(int timeMs) => timeMs >= startMs && timeMs < endMs;

  bool blocks(String left, String right) {
    switch (kind) {
      case NetworkFaultKind.isolation:
        return devices.contains(left) || devices.contains(right);
      case NetworkFaultKind.partition:
        if (devices.length != 2) {
          return false;
        }
        return (devices[0] == left && devices[1] == right) ||
            (devices[0] == right && devices[1] == left);
    }
  }
}

/// 虚拟网络统计。
class NetworkStats {
  int sent = 0;
  int delivered = 0;
  int droppedLoss = 0;
  int droppedPartition = 0;
  int droppedReceiverDown = 0;
  int duplicated = 0;

  Map<String, Object?> toJson() => <String, Object?>{
    'sent': sent,
    'delivered': delivered,
    'dropped_loss': droppedLoss,
    'dropped_partition': droppedPartition,
    'dropped_receiver_down': droppedReceiverDown,
    'duplicated': duplicated,
  };
}

/// 基于虚拟时钟与调度器的确定性网络。
class VirtualNetwork {
  VirtualNetwork({
    required this.scheduler,
    required this.clock,
    required this.profile,
    required this.random,
    required this.isDeviceRunning,
    required this.onMessage,
  });

  final SimulationScheduler scheduler;
  final VirtualClock clock;
  final NetworkProfile profile;
  final DeterministicRandom random;
  final bool Function(String deviceId) isDeviceRunning;
  final void Function(String from, String to, Map<String, Object?> message)
  onMessage;

  final NetworkStats stats = NetworkStats();
  final List<NetworkFaultWindow> _faults = <NetworkFaultWindow>[];
  int _messageCounter = 0;

  void setFaults(Iterable<NetworkFaultWindow> faults) {
    _faults
      ..clear()
      ..addAll(faults);
  }

  bool isBlocked(String left, String right) {
    final now = clock.nowMs;
    for (final fault in _faults) {
      if (fault.isActiveAt(now) && fault.blocks(left, right)) {
        return true;
      }
    }
    return false;
  }

  /// 发送一条消息。丢包、分区与重复按照 [profile] 与故障窗口处理。
  void send({
    required String from,
    required String to,
    required Map<String, Object?> message,
  }) {
    stats.sent++;
    if (isBlocked(from, to)) {
      stats.droppedPartition++;
      return;
    }
    if (random.chance(profile.lossProbability)) {
      stats.droppedLoss++;
      return;
    }
    _scheduleDelivery(from, to, message);
    if (random.chance(profile.duplicationProbability)) {
      stats.duplicated++;
      _scheduleDelivery(from, to, message);
    }
  }

  void _scheduleDelivery(String from, String to, Map<String, Object?> message) {
    final latency = math.max(
      0,
      profile.baseLatencyMs +
          random.nextInt(profile.jitterMs * 2 + 1) -
          profile.jitterMs,
    );
    final messageId = _messageCounter++;
    scheduler.scheduleAfter(latency, () {
      _deliver(messageId, from, to, message);
    });
  }

  void _deliver(
    int messageId,
    String from,
    String to,
    Map<String, Object?> message,
  ) {
    if (!isDeviceRunning(to)) {
      stats.droppedReceiverDown++;
      return;
    }
    if (isBlocked(from, to)) {
      stats.droppedPartition++;
      return;
    }
    stats.delivered++;
    onMessage(from, to, message);
  }
}

int _requireInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! int) {
    throw FormatException('$key must be an integer');
  }
  return value;
}

double _requireDouble(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! num) {
    throw FormatException('$key must be a number');
  }
  return value.toDouble();
}
