import 'package:ledger_core/ledger_core.dart';

import '../../checkout/domain/checkout_models.dart' show roundMoney;

/// 退货与冲正业务错误。
final class ReturnsException implements Exception {
  ReturnsException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 一张收银单在退货视图中的状态。
enum SaleReturnStatus {
  returnable('可退货'),
  partiallyReturned('部分退货'),
  fullyReturned('已退货'),
  voided('已作废');

  const SaleReturnStatus(this.label);

  final String label;
}

/// 原收银单中一行商品的可退情况。
final class ReturnableLine {
  const ReturnableLine({
    required this.line,
    required this.returnedQty,
    required this.returnedDiscount,
  });

  final SaleLine line;
  final num returnedQty;
  final num returnedDiscount;

  /// 尚未退货的数量。
  num get remainingQty => line.qty - returnedQty;

  /// 尚未退货部分对应的折扣。
  num get remainingDiscount => line.discount - returnedDiscount;

  /// 剩余可退金额 = 剩余数量 × 单价 − 剩余折扣。
  num get remainingTotal =>
      roundMoney(remainingQty * line.unitPrice - remainingDiscount);

  bool get canReturn => remainingQty > 0;
}

/// 一次退货事件的审计视图。
///
/// 除投影中的退货记录外，额外保留事件 payload 中的原因与授权人，满足
/// 「权限与原因记录完整」的追溯要求。
final class ReturnAudit {
  const ReturnAudit({
    required this.returnId,
    required this.originalSaleId,
    required this.lines,
    required this.refundMethod,
    required this.operatorId,
    required this.authorizedBy,
    required this.reason,
    required this.eventId,
    required this.occurredAt,
  });

  factory ReturnAudit.fromEvent(LedgerEvent event) => ReturnAudit.fromPayload(
    event.payload,
    eventId: event.eventId,
    occurredAt: event.occurredAt,
  );

  factory ReturnAudit.fromPayload(
    Map<String, Object?> payload, {
    required String eventId,
    required DateTime occurredAt,
  }) {
    return ReturnAudit(
      returnId: _requireString(payload, 'return_id'),
      originalSaleId: _requireString(payload, 'original_sale_id'),
      lines: _parseLines(payload['lines']),
      refundMethod: _requireString(payload, 'refund_method'),
      operatorId: _requireString(payload, 'operator_id'),
      authorizedBy: _optionalString(payload['authorized_by']),
      reason: _optionalString(payload['reason']),
      eventId: eventId,
      occurredAt: occurredAt,
    );
  }

  final String returnId;
  final String originalSaleId;
  final List<SaleLine> lines;
  final String refundMethod;
  final String operatorId;
  final String authorizedBy;
  final String reason;
  final String eventId;
  final DateTime occurredAt;

  num get total => lines.fold<num>(0, (sum, line) => sum + line.total);
}

/// 一次冲正（作废收银单）事件的审计视图。
final class SaleVoidAudit {
  const SaleVoidAudit({
    required this.saleId,
    required this.reason,
    required this.operatorId,
    required this.authorizedBy,
    required this.eventId,
    required this.occurredAt,
  });

  factory SaleVoidAudit.fromEvent(LedgerEvent event) =>
      SaleVoidAudit.fromPayload(
        event.payload,
        eventId: event.eventId,
        occurredAt: event.occurredAt,
      );

  factory SaleVoidAudit.fromPayload(
    Map<String, Object?> payload, {
    required String eventId,
    required DateTime occurredAt,
  }) {
    return SaleVoidAudit(
      saleId: _requireString(payload, 'sale_id'),
      reason: _requireString(payload, 'reason'),
      operatorId: _requireString(payload, 'operator_id'),
      authorizedBy: _optionalString(payload['authorized_by']),
      eventId: eventId,
      occurredAt: occurredAt,
    );
  }

  final String saleId;
  final String reason;
  final String operatorId;
  final String authorizedBy;
  final String eventId;
  final DateTime occurredAt;
}

/// 收银单 + 其退货记录 + 冲正记录的聚合视图。
final class SaleReturnView {
  const SaleReturnView({
    required this.sale,
    required this.returns,
    required this.voidRecord,
    required this.lines,
  });

  factory SaleReturnView.fromRecords({
    required SaleRecord sale,
    required List<ReturnAudit> returns,
    required SaleVoidAudit? voidRecord,
  }) {
    final Map<String, num> returnedQty = <String, num>{};
    final Map<String, num> returnedDiscount = <String, num>{};
    for (final ReturnAudit record in returns) {
      for (final SaleLine line in record.lines) {
        returnedQty[line.productId] =
            (returnedQty[line.productId] ?? 0) + line.qty;
        returnedDiscount[line.productId] =
            (returnedDiscount[line.productId] ?? 0) + line.discount;
      }
    }
    return SaleReturnView(
      sale: sale,
      returns: List<ReturnAudit>.unmodifiable(
        returns.toList()..sort(
          (ReturnAudit a, ReturnAudit b) =>
              a.occurredAt.compareTo(b.occurredAt),
        ),
      ),
      voidRecord: voidRecord,
      lines: List<ReturnableLine>.unmodifiable(<ReturnableLine>[
        for (final SaleLine line in sale.lines)
          ReturnableLine(
            line: line,
            returnedQty: returnedQty[line.productId] ?? 0,
            returnedDiscount: returnedDiscount[line.productId] ?? 0,
          ),
      ]),
    );
  }

  final SaleRecord sale;
  final List<ReturnAudit> returns;
  final SaleVoidAudit? voidRecord;
  final List<ReturnableLine> lines;

  bool get isVoided => voidRecord != null;

  bool get hasReturns => returns.isNotEmpty;

  bool get canReturn => !isVoided && lines.any((line) => line.canReturn);

  bool get canVoid => !isVoided && !hasReturns;

  num get returnedTotal =>
      returns.fold<num>(0, (sum, record) => sum + record.total);

  SaleReturnStatus get status {
    if (isVoided) {
      return SaleReturnStatus.voided;
    }
    if (!lines.any((line) => line.canReturn)) {
      return SaleReturnStatus.fullyReturned;
    }
    if (hasReturns) {
      return SaleReturnStatus.partiallyReturned;
    }
    return SaleReturnStatus.returnable;
  }
}

List<SaleLine> _parseLines(Object? raw) {
  if (raw is! List) {
    return const <SaleLine>[];
  }
  return <SaleLine>[
    for (final item in raw)
      if (item is Map) SaleLine.fromJson(Map<String, Object?>.from(item)),
  ];
}

String _requireString(Map<String, Object?> payload, String key) {
  final Object? value = payload[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('事件缺少字段 $key');
  }
  return value;
}

String _optionalString(Object? value) => value is String ? value : '';
