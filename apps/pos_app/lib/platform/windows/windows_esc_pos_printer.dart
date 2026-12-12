import 'dart:typed_data';

import '../../features/checkout/domain/receipt.dart';
import '../hardware_settings.dart';
import '../pos_hardware.dart';
import 'esc_pos_builder.dart';
import 'esc_pos_receipt_formatter.dart';
import 'windows_raw_printer.dart';
import 'windows_text_encoder.dart';

/// Windows ESC/POS 小票打印机。
class WindowsEscPosPrinter implements PosReceiptPrinter {
  WindowsEscPosPrinter({
    required this.printerName,
    required this.paperWidth,
    RawPrinterTransport? transport,
    EscPosTextEncoder? textEncoder,
  }) : _transport = transport ?? const WindowsRawPrinter(),
       _textEncoder = textEncoder ?? const WindowsGbkTextEncoder();

  final String printerName;
  final PaperWidth paperWidth;
  final RawPrinterTransport _transport;
  final EscPosTextEncoder _textEncoder;

  EscPosReceiptFormatter get _formatter =>
      EscPosReceiptFormatter(paperWidth: paperWidth, textEncoder: _textEncoder);

  @override
  Future<void> printReceipt(ReceiptDocument document) async {
    await _transport.printRaw(
      printerName: printerName,
      data: _formatter.format(document),
    );
  }

  @override
  Future<void> printTestPage() async {
    await _transport.printRaw(
      printerName: printerName,
      data: _formatter.testPage(printerName: printerName),
    );
  }
}

/// Windows 钱箱：通过小票打印机的钱箱接口发送 ESC/POS 脉冲。
class WindowsCashDrawer implements CashDrawer {
  WindowsCashDrawer({
    required this.printerName,
    required this.connector,
    RawPrinterTransport? transport,
  }) : _transport = transport ?? const WindowsRawPrinter();

  final String printerName;

  /// 0 = 引脚 2，1 = 引脚 5。
  final int connector;
  final RawPrinterTransport _transport;

  @override
  Future<void> open() async {
    final Uint8List bytes =
        (EscPosBuilder()
              ..initialize()
              ..kickCashDrawer(connector: connector))
            .build();
    await _transport.printRaw(printerName: printerName, data: bytes);
  }
}
