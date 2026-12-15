import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/pos_hardware.dart';

/// 管理扫码枪订阅的生命周期：绑定、重绑、启停与销毁。
class BarcodeScanSubscription {
  BarcodeScanSubscription({required this.onScan, this.onErrorChanged});

  final void Function(ScanEvent event) onScan;
  final void Function(String? error)? onErrorChanged;

  PosHardware? _hardware;
  StreamSubscription<ScanEvent>? _subscription;
  String? _error;
  bool _disposed = false;

  PosHardware? get hardware => _hardware;

  String? get error => _error;

  void bind(PosHardware hardware) {
    if (identical(hardware, _hardware)) {
      return;
    }
    final PosHardware? previous = _hardware;
    _hardware = hardware;
    if (previous != null) {
      unawaited(previous.scanner.stop());
    }
    unawaited(_subscription?.cancel());
    _subscription = hardware.scanner.scans.listen(onScan);
    unawaited(_start(hardware));
  }

  Future<void> retry() async {
    final PosHardware? hardware = _hardware;
    if (hardware == null) {
      return;
    }
    await _start(hardware);
  }

  Future<void> _start(PosHardware hardware) async {
    try {
      await hardware.scanner.start();
      if (_disposed || !identical(hardware, _hardware)) {
        return;
      }
      _reportError(null);
    } catch (error) {
      if (_disposed || !identical(hardware, _hardware)) {
        return;
      }
      debugPrint('扫码枪启动失败：$error');
      _reportError('$error');
    }
  }

  void _reportError(String? error) {
    _error = error;
    onErrorChanged?.call(error);
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final StreamSubscription<ScanEvent>? subscription = _subscription;
    final PosHardware? hardware = _hardware;
    _subscription = null;
    _hardware = null;
    unawaited(subscription?.cancel());
    await hardware?.scanner.stop();
  }
}
