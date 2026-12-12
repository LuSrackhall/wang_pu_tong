import 'virtual_clock.dart';

/// 离散事件调度器中的一个待执行任务。
typedef SimulationTask = void Function();

class ScheduledTask {
  ScheduledTask(this.timeMs, this.sequence, this.task);

  final int timeMs;
  final int sequence;
  final SimulationTask task;
}

/// 按虚拟时间排序的离散事件调度器。
///
/// 同一时间的任务按调度顺序（[scheduleAt] 的调用先后）执行，保证模拟的
/// 执行顺序完全确定。
class SimulationScheduler {
  SimulationScheduler({required this.clock});

  final VirtualClock clock;
  final List<ScheduledTask> _heap = <ScheduledTask>[];
  int _nextSequence = 0;

  bool get isEmpty => _heap.isEmpty;

  int get pendingCount => _heap.length;

  /// 在绝对虚拟时间 [timeMs] 调度一个任务。
  void scheduleAt(int timeMs, SimulationTask task) {
    if (timeMs < 0) {
      throw ArgumentError.value(timeMs, 'timeMs', 'must be non-negative');
    }
    final entry = ScheduledTask(timeMs, _nextSequence++, task);
    _heap.add(entry);
    _siftUp(_heap.length - 1);
  }

  /// 在当前虚拟时间之后 [delayMs] 毫秒调度一个任务。
  void scheduleAfter(int delayMs, SimulationTask task) {
    if (delayMs < 0) {
      throw ArgumentError.value(delayMs, 'delayMs', 'must be non-negative');
    }
    scheduleAt(clock.nowMs + delayMs, task);
  }

  /// 弹出时间最早的任务。
  ScheduledTask popNext() {
    if (_heap.isEmpty) {
      throw StateError('simulation scheduler is empty');
    }
    final first = _heap.first;
    final last = _heap.removeLast();
    if (_heap.isNotEmpty) {
      _heap[0] = last;
      _siftDown(0);
    }
    return first;
  }

  void _siftUp(int index) {
    while (index > 0) {
      final parent = (index - 1) ~/ 2;
      if (_compare(_heap[parent], _heap[index]) <= 0) {
        break;
      }
      _swap(parent, index);
      index = parent;
    }
  }

  void _siftDown(int index) {
    while (true) {
      final left = index * 2 + 1;
      final right = left + 1;
      var smallest = index;
      if (left < _heap.length && _compare(_heap[left], _heap[smallest]) < 0) {
        smallest = left;
      }
      if (right < _heap.length && _compare(_heap[right], _heap[smallest]) < 0) {
        smallest = right;
      }
      if (smallest == index) {
        break;
      }
      _swap(index, smallest);
      index = smallest;
    }
  }

  int _compare(ScheduledTask left, ScheduledTask right) {
    final timeOrder = left.timeMs.compareTo(right.timeMs);
    if (timeOrder != 0) {
      return timeOrder;
    }
    return left.sequence.compareTo(right.sequence);
  }

  void _swap(int left, int right) {
    final value = _heap[left];
    _heap[left] = _heap[right];
    _heap[right] = value;
  }
}
