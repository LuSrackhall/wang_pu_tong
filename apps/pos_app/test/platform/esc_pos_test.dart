import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/receipt.dart';
import 'package:pos_app/platform/hardware_settings.dart';
import 'package:pos_app/platform/windows/esc_pos_builder.dart';
import 'package:pos_app/platform/windows/esc_pos_receipt_formatter.dart';

ReceiptDocument _receipt() {
  return ReceiptDocument(
    saleId: 'sale-001',
    storeId: 'store-001',
    operatorId: 'op-001',
    lines: <ReceiptLine>[
      ReceiptLine(
        name: '矿泉水',
        sku: '6901234567890',
        qty: 2,
        unitPrice: Money.fromYuan(2.5),
        total: Money.fromYuan(5),
      ),
    ],
    payments: <CheckoutPayment>[
      CheckoutPayment(method: PaymentMethods.cash, amount: Money.fromYuan(5)),
    ],
    total: Money.fromYuan(5),
    createdAt: DateTime(2026, 12, 13, 9, 30),
  );
}

void main() {
  group('EscPosBuilder', () {
    test('生成标准 ESC/POS 指令', () {
      final Uint8List bytes =
          (EscPosBuilder()
                ..initialize()
                ..align(EscPosAlignment.center)
                ..bold(true)
                ..doubleSize(true)
                ..line('A')
                ..bold(false)
                ..doubleSize(false)
                ..feed(2)
                ..cut())
              .build();

      expect(bytes.sublist(0, 2), <int>[0x1B, 0x40], reason: 'ESC @ 初始化');
      expect(bytes.sublist(2, 5), <int>[0x1B, 0x61, 0x01], reason: '居中对齐');
      expect(bytes.sublist(5, 8), <int>[0x1B, 0x45, 0x01], reason: '加粗');
      expect(bytes.sublist(8, 11), <int>[0x1D, 0x21, 0x11], reason: '倍宽倍高');
      expect(bytes.contains(0x41), isTrue, reason: '文本 A');
      expect(bytes.sublist(bytes.length - 4), <int>[0x1D, 0x56, 0x42, 0x00]);
    });

    test('钱箱开箱脉冲使用 ESC p 指令', () {
      final Uint8List bytes =
          (EscPosBuilder()
                ..initialize()
                ..kickCashDrawer(connector: 1, onTime: 25, offTime: 250))
              .build();
      expect(bytes.sublist(2), <int>[
        0x1B,
        0x70,
        0x01,
        0x19,
        0xFA,
      ], reason: 'ESC p m t1 t2');
    });
  });

  group('EscPosReceiptFormatter', () {
    test('小票包含商品、合计、支付方式与切纸指令', () {
      final EscPosReceiptFormatter formatter = EscPosReceiptFormatter(
        paperWidth: PaperWidth.mm58,
        textEncoder: const Utf8EscPosTextEncoder(),
      );
      final Uint8List bytes = formatter.format(_receipt());
      final String text = utf8.decode(bytes, allowMalformed: true);

      expect(text, contains('旺铺通'));
      expect(text, contains('矿泉水'));
      expect(text, contains('6901234567890'));
      expect(text, contains('合计: ￥5.00'));
      expect(text, contains('支付: 现金 ￥5.00'));
      expect(text, contains('谢谢惠顾'));
      expect(bytes.sublist(bytes.length - 4), <int>[
        0x1D,
        0x56,
        0x42,
        0x00,
      ], reason: '切纸指令');
    });

    test('测试页包含打印机名称与中文测试文本', () {
      final EscPosReceiptFormatter formatter = EscPosReceiptFormatter(
        paperWidth: PaperWidth.mm80,
        textEncoder: const Utf8EscPosTextEncoder(),
      );
      final String text = utf8.decode(
        formatter.testPage(
          printerName: 'XP-58',
          printedAt: DateTime(2026, 12, 13, 10),
        ),
        allowMalformed: true,
      );
      expect(text, contains('打印测试页'));
      expect(text, contains('打印机: XP-58'));
      expect(text, contains('中文字符测试'));
      expect(text, contains('数字符号测试：0123456789 ￥'));
    });

    test('多支付方式输出本地化标签与全角人民币符号', () {
      final _RecordingTextEncoder encoder = _RecordingTextEncoder();
      final EscPosReceiptFormatter formatter = EscPosReceiptFormatter(
        paperWidth: PaperWidth.mm58,
        textEncoder: encoder,
      );
      final Uint8List bytes = formatter.format(
        ReceiptDocument(
          saleId: 'sale-002',
          storeId: 'store-001',
          operatorId: 'op-001',
          lines: <ReceiptLine>[
            ReceiptLine(
              name: '矿泉水',
              sku: '6901234567890',
              qty: 2,
              unitPrice: Money.fromYuan(5),
              total: Money.fromYuan(10),
            ),
          ],
          payments: <CheckoutPayment>[
            CheckoutPayment(
              method: PaymentMethods.cash,
              amount: Money.fromYuan(5),
            ),
            CheckoutPayment(
              method: PaymentMethods.wechat,
              amount: Money.fromYuan(3),
            ),
            CheckoutPayment(
              method: PaymentMethods.bankCard,
              amount: Money.fromYuan(2),
            ),
          ],
          total: Money.fromYuan(10),
          createdAt: DateTime(2026, 12, 13, 9, 30),
        ),
      );
      expect(bytes, isNotEmpty);

      final String text = encoder.lines.join();
      expect(text, contains('支付: 现金 ￥5.00'));
      expect(text, contains('支付: 微信 ￥3.00'));
      expect(text, contains('支付: 银行卡 ￥2.00'));
      expect(text, contains('合计: ￥10.00'));
      expect(text, isNot(contains('cash')));
      expect(text, isNot(contains('wechat')));
    });
  });
}

class _RecordingTextEncoder implements EscPosTextEncoder {
  final List<String> lines = <String>[];

  @override
  Uint8List encode(String text) {
    lines.add(text);
    return Uint8List.fromList(utf8.encode(text));
  }
}
