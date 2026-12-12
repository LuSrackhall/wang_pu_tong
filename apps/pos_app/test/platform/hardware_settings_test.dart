import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/platform/hardware_settings.dart';

void main() {
  test('默认配置使用 HID 扫码与 80mm 纸宽', () {
    final HardwareSettings settings = HardwareSettings.defaults();
    expect(settings.scannerMode, ScannerMode.hidKeyboard);
    expect(settings.paperWidth, PaperWidth.mm80);
    expect(settings.autoPrintReceipt, isTrue);
    expect(settings.openCashDrawerOnCash, isTrue);
    expect(settings.customerDisplayMode, CustomerDisplayMode.disabled);
  });

  test('JSON 往返保留全部字段', () {
    const HardwareSettings settings = HardwareSettings(
      scannerMode: ScannerMode.serial,
      scannerSerialPort: 'COM3',
      scannerBaudRate: 19200,
      printerName: 'XP-58',
      paperWidth: PaperWidth.mm58,
      autoPrintReceipt: false,
      openCashDrawerOnCash: false,
      cashDrawerConnector: 1,
      customerDisplayMode: CustomerDisplayMode.serial,
      customerDisplayPort: 'COM4',
      customerDisplayBaudRate: 4800,
    );
    final HardwareSettings decoded = HardwareSettings.fromJson(
      settings.toJson(),
    );

    expect(decoded.scannerMode, ScannerMode.serial);
    expect(decoded.scannerSerialPort, 'COM3');
    expect(decoded.scannerBaudRate, 19200);
    expect(decoded.printerName, 'XP-58');
    expect(decoded.paperWidth, PaperWidth.mm58);
    expect(decoded.autoPrintReceipt, isFalse);
    expect(decoded.openCashDrawerOnCash, isFalse);
    expect(decoded.cashDrawerConnector, 1);
    expect(decoded.customerDisplayMode, CustomerDisplayMode.serial);
    expect(decoded.customerDisplayPort, 'COM4');
    expect(decoded.customerDisplayBaudRate, 4800);
  });

  test('未知枚举值回退安全默认值', () {
    final HardwareSettings settings =
        HardwareSettings.fromJson(<String, Object?>{
          'scanner_mode': 'unknown',
          'paper_width': 'unknown',
          'customer_display_mode': 'unknown',
        });
    expect(settings.scannerMode, ScannerMode.disabled);
    expect(settings.paperWidth, PaperWidth.mm80);
    expect(settings.customerDisplayMode, CustomerDisplayMode.disabled);
    expect(settings.scannerSerialPort, 'COM1');
  });

  test('缺少 scanner_mode 字段的旧配置默认 HID 键盘', () {
    final HardwareSettings settings = HardwareSettings.fromJson(
      <String, Object?>{},
    );
    expect(settings.scannerMode, ScannerMode.hidKeyboard);
  });

  test('copyWith 仅覆盖指定字段', () {
    const HardwareSettings settings = HardwareSettings(printerName: 'A');
    final HardwareSettings updated = settings.copyWith(printerName: 'B');
    expect(updated.printerName, 'B');
    expect(updated.scannerMode, settings.scannerMode);
    expect(updated.paperWidth, settings.paperWidth);
  });
}
