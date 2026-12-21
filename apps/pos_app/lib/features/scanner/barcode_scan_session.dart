import 'dart:async';

/// 进程级单所有者租约协调器：同一时刻只允许一个摄像头扫码界面占用平台会话。
///
/// 所有 [acquire] / [release] / [suspendActive] 都排进同一条串行队列，保证
/// 「上一个 controller stop 完成 → 新 controller start」的先后顺序，避免
/// mobile_scanner 的单会话守卫抛出 controllerAlreadyInitialized。
class BarcodeScanSession {
  BarcodeScanSession._();

  static final BarcodeScanSession instance = BarcodeScanSession._();

  Object? _activeOwner;
  Future<void> Function()? _activeStop;
  Future<void>? _tail;
  final Set<Object> _pendingAcquires = <Object>{};
  final Set<Object> _cancelledAcquires = <Object>{};

  /// 把 [owner] 的激活接到串行队列尾部。
  ///
  /// 队列执行时若当前有其他持有者，先 `await` 它的 [stop] 并清空旧持有者，
  /// 再记录新持有者并 `await start()`。若在排队等待期间（或等待上一个持有者
  /// stop 期间）调用了 [release]，本次激活被取消，不再调用 [start]。
  /// 某次操作抛错只会让该次调用失败，不会卡死后续排队的操作。
  Future<void> acquire(
    Object owner, {
    required Future<void> Function() stop,
    required Future<void> Function() start,
  }) {
    _pendingAcquires.add(owner);
    return _enqueue(() async {
      try {
        if (_cancelledAcquires.remove(owner)) {
          return;
        }
        if (_activeOwner != null && _activeOwner != owner) {
          final Future<void> Function() previousStop = _activeStop!;
          _activeOwner = null;
          _activeStop = null;
          await previousStop();
          if (_cancelledAcquires.remove(owner)) {
            return;
          }
        }
        _activeOwner = owner;
        _activeStop = stop;
        await start();
      } finally {
        _pendingAcquires.remove(owner);
        _cancelledAcquires.remove(owner);
      }
    });
  }

  /// 释放 [owner] 的租约；非当前持有者时不做任何事。
  ///
  /// 若 [owner] 的 [acquire] 还在排队等待租约，则取消它（不调用 start）。
  Future<void> release(Object owner) {
    if (_pendingAcquires.contains(owner)) {
      _cancelledAcquires.add(owner);
    }
    return _enqueue(() async {
      if (_activeOwner == owner) {
        await _stopActive();
      }
    });
  }

  /// 停止并清空当前持有者，用于入口切换前主动释放摄像头。
  Future<void> suspendActive() {
    return _enqueue(() async {
      if (_activeOwner != null) {
        await _stopActive();
      }
    });
  }

  Future<void> _stopActive() async {
    final Future<void> Function()? stop = _activeStop;
    _activeOwner = null;
    _activeStop = null;
    await stop?.call();
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final Future<void>? previous = _tail;
    final Completer<void> gate = Completer<void>();
    final Future<void> gateFuture = gate.future;
    _tail = gateFuture;
    if (previous == null) {
      return _runQueued(action, gate, gateFuture);
    }
    return previous.then((_) => _runQueued(action, gate, gateFuture));
  }

  Future<void> _runQueued(
    Future<void> Function() action,
    Completer<void> gate,
    Future<void> gateFuture,
  ) async {
    try {
      await action();
    } finally {
      if (identical(_tail, gateFuture)) {
        _tail = null;
      }
      if (!gate.isCompleted) {
        gate.complete();
      }
    }
  }
}
