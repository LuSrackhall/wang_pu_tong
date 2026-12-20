import 'package:ledger_core/ledger_core.dart';

import 'checkout_models.dart';

/// 小票中的一行。
final class ReceiptLine {
  const ReceiptLine({
    required this.name,
    required this.sku,
    required this.qty,
    required this.unitPrice,
    required this.total,
    this.formNameSnapshot,
    this.formPathSnapshot,
  });

  final String name;
  final String sku;
  final num qty;
  final Money unitPrice;
  final Money total;
  final String? formNameSnapshot;
  final List<String>? formPathSnapshot;

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'sku': sku,
    'qty': qty,
    'unit_price': unitPrice.toYuan(),
    'unit_price_cents': unitPrice.cents,
    'total': total.toYuan(),
    'total_cents': total.cents,
    if (formNameSnapshot != null) 'form_name_snapshot': formNameSnapshot,
    if (formPathSnapshot != null) 'form_path_snapshot': formPathSnapshot,
  };
}

/// 一张待打印的小票。
final class ReceiptDocument {
  const ReceiptDocument({
    required this.saleId,
    required this.storeId,
    required this.operatorId,
    required this.lines,
    required this.payments,
    required this.total,
    required this.createdAt,
  });

  factory ReceiptDocument.fromDraft({
    required CartDraft draft,
    required String storeId,
    required String operatorId,
    required List<CheckoutPayment> payments,
    required DateTime createdAt,
  }) {
    return ReceiptDocument(
      saleId: draft.saleId,
      storeId: storeId,
      operatorId: operatorId,
      lines: List<ReceiptLine>.unmodifiable(<ReceiptLine>[
        for (final line in draft.lines)
          ReceiptLine(
            name: line.displayName,
            sku: line.sku,
            qty: line.qty,
            unitPrice: line.unitPrice,
            total: line.total,
            formNameSnapshot: line.formNameSnapshot,
            formPathSnapshot: line.formPathSnapshot,
          ),
      ]),
      payments: List<CheckoutPayment>.unmodifiable(payments),
      total: draft.total,
      createdAt: createdAt,
    );
  }

  final String saleId;
  final String storeId;
  final String operatorId;
  final List<ReceiptLine> lines;
  final List<CheckoutPayment> payments;
  final Money total;
  final DateTime createdAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'sale_id': saleId,
    'store_id': storeId,
    'operator_id': operatorId,
    'lines': <Object?>[for (final line in lines) line.toJson()],
    'payments': <Object?>[for (final payment in payments) payment.toJson()],
    'total': total.toYuan(),
    'total_cents': total.cents,
    'created_at': createdAt.toUtc().toIso8601String(),
  };
}

/// 小票打印接口预留。
///
/// 第一版不接外设；后续 ESC/POS、蓝牙或系统打印实现本接口即可。
abstract interface class ReceiptPrinter {
  Future<void> printReceipt(ReceiptDocument document);
}
