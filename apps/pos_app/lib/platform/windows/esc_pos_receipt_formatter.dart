import 'dart:typed_data';

import 'package:ledger_core/ledger_core.dart';

import '../../features/checkout/domain/checkout_models.dart';
import '../../features/checkout/domain/receipt.dart';
import '../hardware_settings.dart';
import 'esc_pos_builder.dart';

/// 将小票模型格式化为 ESC/POS 字节流。
class EscPosReceiptFormatter {
  const EscPosReceiptFormatter({
    required this.paperWidth,
    required this.textEncoder,
  });

  final PaperWidth paperWidth;
  final EscPosTextEncoder textEncoder;

  EscPosBuilder _builder() => EscPosBuilder(textEncoder: textEncoder);

  Uint8List format(ReceiptDocument document) {
    final EscPosBuilder builder = _builder()
      ..initialize()
      ..align(EscPosAlignment.center)
      ..doubleSize(true)
      ..line('旺铺通')
      ..doubleSize(false)
      ..line('销售小票')
      ..align(EscPosAlignment.left)
      ..line(_separator())
      ..line('单号: ${document.saleId}')
      ..line('时间: ${_formatDateTime(document.createdAt)}')
      ..line('店铺: ${document.storeId}')
      ..line('收银员: ${document.operatorId}')
      ..line(_separator())
      ..line('商品');
    for (final ReceiptLine line in document.lines) {
      builder
        ..line(line.name)
        ..line(
          '  ${line.sku}  ${_money(line.unitPrice)} x ${_quantity(line.qty)}'
          '  ${_money(line.total)}',
        );
    }
    builder
      ..line(_separator())
      ..bold(true)
      ..line('合计: ${_money(document.total)}')
      ..bold(false);
    for (final CheckoutPayment payment in document.payments) {
      builder.line(
        '支付: ${PaymentMethods.label(payment.method)} ${_money(payment.amount)}',
      );
    }
    builder
      ..line(_separator())
      ..align(EscPosAlignment.center)
      ..line('谢谢惠顾，欢迎再次光临')
      ..feed(3)
      ..cut();
    return builder.build();
  }

  /// 打印测试页，供设置页手工验收。
  Uint8List testPage({required String printerName, DateTime? printedAt}) {
    final DateTime now = printedAt ?? DateTime.now();
    final EscPosBuilder builder = _builder()
      ..initialize()
      ..align(EscPosAlignment.center)
      ..doubleSize(true)
      ..line('旺铺通')
      ..doubleSize(false)
      ..line('打印测试页')
      ..align(EscPosAlignment.left)
      ..line(_separator())
      ..line('打印机: $printerName')
      ..line('时间: ${_formatDateTime(now)}')
      ..line('纸宽: ${paperWidth.label}')
      ..line(_separator())
      ..line('中文字符测试：旺铺通离线收银')
      ..line('数字符号测试：0123456789 ￥')
      ..line(_separator())
      ..line('ESC/POS 打印链路正常。')
      ..feed(3)
      ..cut();
    return builder.build();
  }

  String _separator() => List<String>.filled(paperWidth.columns, '-').join();

  String _money(Money value) => '￥${value.toStringAsFixed(2)}';

  String _quantity(num value) {
    if (value is int || value == value.roundToDouble()) {
      return value.toInt().toString();
    }
    return value.toString();
  }

  String _formatDateTime(DateTime value) {
    final DateTime local = value.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }
}
