import 'dart:async';

import '../features/checkout/domain/receipt.dart';

/// 一次扫码事件。
class ScanEvent {
  const ScanEvent({required this.code, required this.scannedAt});

  final String code;
  final DateTime scannedAt;

  @override
  String toString() => 'ScanEvent($code)';
}

/// 扫码枪抽象。
///
/// Windows 支持两种接入方式：USB HID 键盘楔入（全局按键监听）与串口
/// （COM 口按行读取）。实现必须保证 [start] 幂等，重复调用不重复订阅。
abstract interface class BarcodeScanner {
  Stream<ScanEvent> get scans;

  bool get isRunning;

  Future<void> start();

  Future<void> stop();
}

/// 小票打印机抽象：在结账流程的 [ReceiptPrinter] 基础上增加测试页。
abstract interface class PosReceiptPrinter implements ReceiptPrinter {
  Future<void> printTestPage();
}

/// 钱箱抽象。
///
/// 钱箱通过小票打印机的 RJ11 钱箱接口驱动，开箱指令为 ESC/POS
/// `ESC p m t1 t2` 脉冲。
abstract interface class CashDrawer {
  Future<void> open();
}

/// 客显抽象。
abstract interface class CustomerDisplay {
  Future<void> showLines(List<String> lines);

  Future<void> clear();
}

/// 一套 POS 外设。
abstract interface class PosHardware {
  /// 当前平台是否具备真实外设能力。
  bool get isSupported;

  BarcodeScanner get scanner;

  PosReceiptPrinter get printer;

  CashDrawer get cashDrawer;

  CustomerDisplay get customerDisplay;

  Future<void> dispose();
}

/// 外设操作失败（未配置、打开失败、写入失败等）。
class HardwareException implements Exception {
  const HardwareException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 无外设实现：非 Windows 平台或测试环境使用，所有操作安全空转。
class NoopPosHardware implements PosHardware {
  @override
  bool get isSupported => false;

  @override
  late final BarcodeScanner scanner = _NoopBarcodeScanner();

  @override
  late final PosReceiptPrinter printer = _NoopReceiptPrinter();

  @override
  late final CashDrawer cashDrawer = _NoopCashDrawer();

  @override
  late final CustomerDisplay customerDisplay = _NoopCustomerDisplay();

  @override
  Future<void> dispose() async {}
}

class _NoopBarcodeScanner implements BarcodeScanner {
  final StreamController<ScanEvent> _controller =
      StreamController<ScanEvent>.broadcast();

  @override
  bool get isRunning => false;

  @override
  Stream<ScanEvent> get scans => _controller.stream;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}
}

class _NoopReceiptPrinter implements PosReceiptPrinter {
  @override
  Future<void> printReceipt(ReceiptDocument document) async {}

  @override
  Future<void> printTestPage() async {}
}

class _NoopCashDrawer implements CashDrawer {
  @override
  Future<void> open() async {}
}

class _NoopCustomerDisplay implements CustomerDisplay {
  @override
  Future<void> clear() async {}

  @override
  Future<void> showLines(List<String> lines) async {}
}
