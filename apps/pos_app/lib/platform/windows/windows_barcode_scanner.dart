import 'dart:async';

import 'package:flutter/services.dart';

import '../pos_hardware.dart';

/// 把 HID 键盘楔入的逐字符输入还原为条码。
///
/// 扫码枪以极快速度输入字符并以回车结束；人手动打字速度慢，超过
/// [interKeyTimeout] 的间隔会清空缓冲区，避免把正常打字误判为扫码。
class WedgeScanDecoder {
  WedgeScanDecoder({
    this.interKeyTimeout = const Duration(milliseconds: 100),
    this.minLength = 3,
    this.maxLength = 128,
  });

  final Duration interKeyTimeout;
  final int minLength;
  final int maxLength;

  final StringBuffer _buffer = StringBuffer();
  Duration? _lastInputAt;

  /// 收到一个字符；返回非空表示本次输入已形成完整条码。
  ScanEvent? onCharacter(String character, Duration at) {
    if (character.isEmpty || character.length > 1) {
      return null;
    }
    final int codeUnit = character.codeUnitAt(0);
    if (codeUnit < 0x20 || codeUnit == 0x7F) {
      return null;
    }
    final Duration? lastInputAt = _lastInputAt;
    if (lastInputAt != null && at - lastInputAt > interKeyTimeout) {
      _buffer.clear();
    }
    _buffer.write(character);
    _lastInputAt = at;
    if (_buffer.length > maxLength) {
      reset();
    }
    return null;
  }

  /// 收到回车；返回完整条码或 null。
  ScanEvent? onEnter(Duration at) {
    final Duration? lastInputAt = _lastInputAt;
    final String code = _buffer.toString().trim();
    reset();
    if (lastInputAt == null ||
        at - lastInputAt > interKeyTimeout ||
        code.length < minLength) {
      return null;
    }
    return ScanEvent(code: code, scannedAt: DateTime.now());
  }

  void reset() {
    _buffer.clear();
    _lastInputAt = null;
  }
}

/// Windows USB HID 键盘楔入扫码枪。
///
/// 通过 Flutter 全局按键监听捕获扫码输入，不依赖焦点控件。扫码枪
/// 本身也会把字符输入到焦点文本框；收银页在条码框聚焦时忽略这里
/// 的事件，避免重复加购。
class WindowsKeyboardWedgeScanner implements BarcodeScanner {
  WindowsKeyboardWedgeScanner({WedgeScanDecoder? decoder})
    : _decoder = decoder ?? WedgeScanDecoder();

  final WedgeScanDecoder _decoder;
  final StreamController<ScanEvent> _controller =
      StreamController<ScanEvent>.broadcast();
  bool _running = false;

  @override
  bool get isRunning => _running;

  @override
  Stream<ScanEvent> get scans => _controller.stream;

  @override
  Future<void> start() async {
    if (_running) {
      return;
    }
    _running = true;
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  Future<void> stop() async {
    if (!_running) {
      return;
    }
    _running = false;
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _decoder.reset();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) {
      return false;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final ScanEvent? scan = _decoder.onEnter(event.timeStamp);
      if (scan != null) {
        _controller.add(scan);
      }
      return false;
    }
    final String? character = event.character;
    if (character != null) {
      _decoder.onCharacter(character, event.timeStamp);
    }
    return false;
  }

  Future<void> dispose() async {
    await stop();
    await _controller.close();
  }
}
