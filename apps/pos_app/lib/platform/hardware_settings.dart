/// 扫码枪接入方式。
enum ScannerMode {
  disabled('disabled', '关闭'),
  hidKeyboard('hid_keyboard', 'USB HID 键盘楔入'),
  serial('serial', '串口（COM）');

  const ScannerMode(this.code, this.label);

  final String code;
  final String label;

  static ScannerMode fromCode(String? code) {
    if (code == null) {
      // 旧配置缺少 scanner_mode 字段时保持默认的 HID 键盘楔入。
      return ScannerMode.hidKeyboard;
    }
    for (final ScannerMode mode in values) {
      if (mode.code == code) {
        return mode;
      }
    }
    return ScannerMode.disabled;
  }
}

/// 客显接入方式。
enum CustomerDisplayMode {
  disabled('disabled', '关闭'),
  serial('serial', '串口 VFD（COM）');

  const CustomerDisplayMode(this.code, this.label);

  final String code;
  final String label;

  static CustomerDisplayMode fromCode(String? code) {
    for (final CustomerDisplayMode mode in values) {
      if (mode.code == code) {
        return mode;
      }
    }
    return CustomerDisplayMode.disabled;
  }
}

/// 小票纸宽。
enum PaperWidth {
  mm58('mm58', '58mm（32 字符）', 32),
  mm80('mm80', '80mm（48 字符）', 48);

  const PaperWidth(this.code, this.label, this.columns);

  final String code;
  final String label;
  final int columns;

  static PaperWidth fromCode(String? code) {
    for (final PaperWidth width in values) {
      if (width.code == code) {
        return width;
      }
    }
    return PaperWidth.mm80;
  }
}

/// Windows POS 外设配置。
///
/// 配置保存在应用支持目录，启动时加载；修改后由设置页写回并即时重建
/// 硬件运行时。
class HardwareSettings {
  const HardwareSettings({
    this.scannerMode = ScannerMode.hidKeyboard,
    this.scannerSerialPort = 'COM1',
    this.scannerBaudRate = 9600,
    this.printerName = '',
    this.paperWidth = PaperWidth.mm80,
    this.autoPrintReceipt = true,
    this.openCashDrawerOnCash = true,
    this.cashDrawerConnector = 0,
    this.customerDisplayMode = CustomerDisplayMode.disabled,
    this.customerDisplayPort = 'COM2',
    this.customerDisplayBaudRate = 9600,
  });

  factory HardwareSettings.fromJson(Map<String, Object?> json) {
    return HardwareSettings(
      scannerMode: ScannerMode.fromCode(json['scanner_mode'] as String?),
      scannerSerialPort: _stringOrDefault(json['scanner_serial_port'], 'COM1'),
      scannerBaudRate: _intOrDefault(json['scanner_baud_rate'], 9600),
      printerName: _stringOrDefault(json['printer_name'], ''),
      paperWidth: PaperWidth.fromCode(json['paper_width'] as String?),
      autoPrintReceipt: json['auto_print_receipt'] as bool? ?? true,
      openCashDrawerOnCash: json['open_cash_drawer_on_cash'] as bool? ?? true,
      cashDrawerConnector: _intOrDefault(json['cash_drawer_connector'], 0),
      customerDisplayMode: CustomerDisplayMode.fromCode(
        json['customer_display_mode'] as String?,
      ),
      customerDisplayPort: _stringOrDefault(
        json['customer_display_port'],
        'COM2',
      ),
      customerDisplayBaudRate: _intOrDefault(
        json['customer_display_baud_rate'],
        9600,
      ),
    );
  }

  final ScannerMode scannerMode;
  final String scannerSerialPort;
  final int scannerBaudRate;
  final String printerName;
  final PaperWidth paperWidth;
  final bool autoPrintReceipt;
  final bool openCashDrawerOnCash;

  /// 0 = 钱箱接口引脚 2，1 = 引脚 5。
  final int cashDrawerConnector;
  final CustomerDisplayMode customerDisplayMode;
  final String customerDisplayPort;
  final int customerDisplayBaudRate;

  static HardwareSettings defaults() => const HardwareSettings();

  Map<String, Object?> toJson() => <String, Object?>{
    'scanner_mode': scannerMode.code,
    'scanner_serial_port': scannerSerialPort,
    'scanner_baud_rate': scannerBaudRate,
    'printer_name': printerName,
    'paper_width': paperWidth.code,
    'auto_print_receipt': autoPrintReceipt,
    'open_cash_drawer_on_cash': openCashDrawerOnCash,
    'cash_drawer_connector': cashDrawerConnector,
    'customer_display_mode': customerDisplayMode.code,
    'customer_display_port': customerDisplayPort,
    'customer_display_baud_rate': customerDisplayBaudRate,
  };

  HardwareSettings copyWith({
    ScannerMode? scannerMode,
    String? scannerSerialPort,
    int? scannerBaudRate,
    String? printerName,
    PaperWidth? paperWidth,
    bool? autoPrintReceipt,
    bool? openCashDrawerOnCash,
    int? cashDrawerConnector,
    CustomerDisplayMode? customerDisplayMode,
    String? customerDisplayPort,
    int? customerDisplayBaudRate,
  }) {
    return HardwareSettings(
      scannerMode: scannerMode ?? this.scannerMode,
      scannerSerialPort: scannerSerialPort ?? this.scannerSerialPort,
      scannerBaudRate: scannerBaudRate ?? this.scannerBaudRate,
      printerName: printerName ?? this.printerName,
      paperWidth: paperWidth ?? this.paperWidth,
      autoPrintReceipt: autoPrintReceipt ?? this.autoPrintReceipt,
      openCashDrawerOnCash: openCashDrawerOnCash ?? this.openCashDrawerOnCash,
      cashDrawerConnector: cashDrawerConnector ?? this.cashDrawerConnector,
      customerDisplayMode: customerDisplayMode ?? this.customerDisplayMode,
      customerDisplayPort: customerDisplayPort ?? this.customerDisplayPort,
      customerDisplayBaudRate:
          customerDisplayBaudRate ?? this.customerDisplayBaudRate,
    );
  }
}

String _stringOrDefault(Object? value, String fallback) {
  return value is String && value.isNotEmpty ? value : fallback;
}

int _intOrDefault(Object? value, int fallback) {
  return value is num ? value.toInt() : fallback;
}
