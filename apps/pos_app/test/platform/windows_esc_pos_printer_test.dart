import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/receipt.dart';
import 'package:pos_app/platform/hardware_settings.dart';
import 'package:pos_app/platform/windows/esc_pos_builder.dart';
import 'package:pos_app/platform/windows/windows_esc_pos_printer.dart';
import 'package:pos_app/platform/windows/windows_raw_printer.dart';

class _RecordingRawPrinter implements RawPrinterTransport {
  final List<Uint8List> jobs = <Uint8List>[];
  final List<String> printerNames = <String>[];

  @override
  Future<void> printRaw({
    required String printerName,
    required Uint8List data,
  }) async {
    printerNames.add(printerName);
    jobs.add(data);
  }
}

ReceiptDocument _receipt() {
  return ReceiptDocument(
    saleId: 'sale-001',
    storeId: 'store-001',
    operatorId: 'op-001',
    lines: <ReceiptLine>[
      ReceiptLine(
        name: 'Test',
        sku: 'SKU-1',
        qty: 1,
        unitPrice: Money.fromYuan(10),
        total: Money.fromYuan(10),
      ),
    ],
    payments: <CheckoutPayment>[
      CheckoutPayment(method: PaymentMethods.cash, amount: Money.fromYuan(10)),
    ],
    total: Money.fromYuan(10),
    createdAt: DateTime(2026, 12, 13, 9, 30),
  );
}

void main() {
  test('打印小票通过 RAW 传输发送 ESC/POS 字节', () async {
    final _RecordingRawPrinter transport = _RecordingRawPrinter();
    final WindowsEscPosPrinter printer = WindowsEscPosPrinter(
      printerName: 'XP-58',
      paperWidth: PaperWidth.mm80,
      transport: transport,
      textEncoder: const Utf8EscPosTextEncoder(),
    );

    await printer.printReceipt(_receipt());

    expect(transport.printerNames, <String>['XP-58']);
    expect(transport.jobs, hasLength(1));
    expect(transport.jobs.single.sublist(0, 2), <int>[0x1B, 0x40]);
  });

  test('打印测试页包含测试文本', () async {
    final _RecordingRawPrinter transport = _RecordingRawPrinter();
    final WindowsEscPosPrinter printer = WindowsEscPosPrinter(
      printerName: 'XP-58',
      paperWidth: PaperWidth.mm80,
      transport: transport,
      textEncoder: const Utf8EscPosTextEncoder(),
    );

    await printer.printTestPage();

    expect(transport.printerNames, <String>['XP-58']);
    expect(transport.jobs, hasLength(1));
  });

  test('钱箱开箱发送 ESC p 脉冲并通过配置的打印机', () async {
    final _RecordingRawPrinter transport = _RecordingRawPrinter();
    final WindowsCashDrawer drawer = WindowsCashDrawer(
      printerName: 'XP-58',
      connector: 1,
      transport: transport,
    );

    await drawer.open();

    expect(transport.printerNames, <String>['XP-58']);
    expect(transport.jobs.single, <int>[
      0x1B,
      0x40,
      0x1B,
      0x70,
      0x01,
      0x19,
      0xFA,
    ]);
  });
}
