/// 模拟默认起点：2026-01-01T00:00:00Z。
///
/// 固定起点保证同样的 seed 在任何真实时间运行都会得到相同的虚拟时间戳。
final DateTime defaultSimulationEpoch = DateTime.utc(2026, 1, 1);

/// 虚拟时钟：模拟内部所有时间均为从 [epoch] 起算的整数毫秒。
class VirtualClock {
  VirtualClock({DateTime? epoch})
    : epoch = (epoch ?? defaultSimulationEpoch).toUtc();

  final DateTime epoch;

  int _nowMs = 0;

  /// 当前虚拟时间（自 [epoch] 起的毫秒数）。
  int get nowMs => _nowMs;

  /// 当前虚拟时间对应的 UTC 时间。
  DateTime get now => epoch.add(Duration(milliseconds: _nowMs));

  /// 把时钟推进到 [timeMs]；时间不允许回退。
  void advanceTo(int timeMs) {
    if (timeMs < _nowMs) {
      throw StateError(
        'virtual clock cannot move backwards: $_nowMs -> $timeMs',
      );
    }
    _nowMs = timeMs;
  }
}
