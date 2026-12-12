import 'dart:io';

import '../hardware_settings.dart';
import '../pos_hardware.dart';
import 'serial_barcode_scanner.dart';
import 'windows_barcode_scanner.dart';
import 'windows_customer_display.dart';
import 'windows_esc_pos_printer.dart';
import 'windows_raw_printer.dart';
import 'windows_serial_port.dart';

/// 按配置组装 Windows POS 外设运行时。
class WindowsPosHardware implements PosHardware {
  WindowsPosHardware(this.settings);

  final HardwareSettings settings;

  late final WindowsRawPrinter _rawPrinter = const WindowsRawPrinter();

  @override
  late final BarcodeScanner scanner = _createScanner();

  @override
  late final PosReceiptPrinter printer = WindowsEscPosPrinter(
    printerName: settings.printerName,
    paperWidth: settings.paperWidth,
    transport: _rawPrinter,
  );

  @override
  late final CashDrawer cashDrawer = WindowsCashDrawer(
    printerName: settings.printerName,
    connector: settings.cashDrawerConnector,
    transport: _rawPrinter,
  );

  late final WindowsSerialCustomerDisplay? _serialDisplay =
      settings.customerDisplayMode == CustomerDisplayMode.serial
      ? WindowsSerialCustomerDisplay(
          connection: WindowsSerialPortConnection(
            portName: settings.customerDisplayPort,
            baudRate: settings.customerDisplayBaudRate,
          ),
        )
      : null;

  @override
  bool get isSupported => Platform.isWindows;

  @override
  CustomerDisplay get customerDisplay =>
      _serialDisplay ?? _NoopCustomerDisplay();

  BarcodeScanner _createScanner() {
    return switch (settings.scannerMode) {
      ScannerMode.disabled => _NoopScanner(),
      ScannerMode.hidKeyboard => WindowsKeyboardWedgeScanner(),
      ScannerMode.serial => SerialBarcodeScanner(
        connection: WindowsSerialPortConnection(
          portName: settings.scannerSerialPort,
          baudRate: settings.scannerBaudRate,
        ),
      ),
    };
  }

  @override
  Future<void> dispose() async {
    final BarcodeScanner currentScanner = scanner;
    if (currentScanner is WindowsKeyboardWedgeScanner) {
      await currentScanner.dispose();
    } else if (currentScanner is SerialBarcodeScanner) {
      await currentScanner.dispose();
    }
    await _serialDisplay?.close();
  }
}

/// 按配置创建外设集合：非 Windows 平台返回空实现。
PosHardware createPosHardware(HardwareSettings settings) {
  if (!Platform.isWindows) {
    return NoopPosHardware();
  }
  return WindowsPosHardware(settings);
}

class _NoopScanner implements BarcodeScanner {
  @override
  bool get isRunning => false;

  @override
  Stream<ScanEvent> get scans => const Stream<ScanEvent>.empty();

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}
}

class _NoopCustomerDisplay implements CustomerDisplay {
  @override
  Future<void> clear() async {}

  @override
  Future<void> showLines(List<String> lines) async {}
}
