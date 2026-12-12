import 'dart:math' as math;

/// 混合逻辑时钟（Hybrid Logical Clock，HLC）。
///
/// 一个 HLC 值由物理毫秒 [physical]、逻辑计数 [logical] 与设备 ID
/// [deviceId] 组成。比较顺序为物理时间、逻辑计数、设备 ID 字典序，
/// 因此同一组值在所有设备上的排序结果一致，可跨设备确定性地决胜。
final class Hlc implements Comparable<Hlc> {
  Hlc({required int physical, required int logical, required String deviceId})
    : physical = _checkNonNegative(physical, 'physical'),
      logical = _checkNonNegative(logical, 'logical'),
      deviceId = _checkDeviceId(deviceId);

  /// 生成本地事件使用的新 HLC。
  ///
  /// 当物理时间前进时逻辑计数归零；当物理时间未前进（同一毫秒或时钟回拨）
  /// 时保留上一物理时间并递增逻辑计数，保证同一设备内严格单调递增。
  factory Hlc.now({required String deviceId, Hlc? previous, DateTime? now}) {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (previous == null || nowMs > previous.physical) {
      return Hlc(physical: nowMs, logical: 0, deviceId: deviceId);
    }
    return Hlc(
      physical: previous.physical,
      logical: previous.logical + 1,
      deviceId: deviceId,
    );
  }

  /// 收到远端 HLC 后更新本地时钟。
  ///
  /// 采用标准 HLC 接收规则：取本地物理时间、远端物理时间与当前时间的
  /// 最大值，并按达到最大值的一方递增逻辑计数；三者均落后于当前时间时
  /// 逻辑计数归零。返回值的 [deviceId] 始终是本地设备。
  factory Hlc.receive({
    required Hlc local,
    required Hlc remote,
    required String deviceId,
    DateTime? now,
  }) {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final maxPhysical = math.max(
      nowMs,
      math.max(local.physical, remote.physical),
    );
    final int logical;
    if (maxPhysical == local.physical && maxPhysical == remote.physical) {
      logical = math.max(local.logical, remote.logical) + 1;
    } else if (maxPhysical == local.physical) {
      logical = local.logical + 1;
    } else if (maxPhysical == remote.physical) {
      logical = remote.logical + 1;
    } else {
      logical = 0;
    }
    return Hlc(physical: maxPhysical, logical: logical, deviceId: deviceId);
  }

  /// 从 JSON 映射解析 HLC，字段为 `physical`、`logical`、`device_id`。
  factory Hlc.fromJson(Map<String, Object?> json) {
    final physical = json['physical'];
    final logical = json['logical'];
    final deviceId = json['device_id'];
    if (physical is! int || logical is! int || deviceId is! String) {
      throw const FormatException(
        'hlc must contain int physical, int logical and string device_id',
      );
    }
    return Hlc(physical: physical, logical: logical, deviceId: deviceId);
  }

  /// 物理毫秒时间戳。
  final int physical;

  /// 同一物理毫秒内的逻辑计数。
  final int logical;

  /// 产生该时钟值的设备 ID，用于最终决胜。
  final String deviceId;

  Map<String, Object?> toJson() => <String, Object?>{
    'physical': physical,
    'logical': logical,
    'device_id': deviceId,
  };

  @override
  int compareTo(Hlc other) {
    final physicalOrder = physical.compareTo(other.physical);
    if (physicalOrder != 0) {
      return physicalOrder;
    }
    final logicalOrder = logical.compareTo(other.logical);
    if (logicalOrder != 0) {
      return logicalOrder;
    }
    return deviceId.compareTo(other.deviceId);
  }

  @override
  bool operator ==(Object other) {
    return other is Hlc &&
        other.physical == physical &&
        other.logical == logical &&
        other.deviceId == deviceId;
  }

  @override
  int get hashCode => Object.hash(physical, logical, deviceId);

  @override
  String toString() => '$physical.$logical@$deviceId';
}

int _checkNonNegative(int value, String name) {
  if (value < 0) {
    throw ArgumentError.value(value, name, 'must be non-negative');
  }
  return value;
}

String _checkDeviceId(String deviceId) {
  if (deviceId.trim().isEmpty) {
    throw ArgumentError.value(deviceId, 'deviceId', 'must not be empty');
  }
  return deviceId;
}
