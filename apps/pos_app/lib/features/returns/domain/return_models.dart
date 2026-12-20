import 'package:ledger_core/ledger_core.dart';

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
    required this.lineId,
    required this.line,
    required this.returnedQty,
    required this.returnedDiscount,
  });

  /// 行标识，退货数量按此统计（同一商品多行互不影响）。
  final String lineId;

  final SaleLine line;
  final num returnedQty;
  final Money returnedDiscount;

  /// 尚未退货的数量。
  num get remainingQty => line.qty - returnedQty;

  /// 尚未退货部分对应的折扣。
  Money get remainingDiscount => line.discount - returnedDiscount;

  /// 剩余可退金额 = 剩余数量 × 单价 − 剩余折扣。
  Money get remainingTotal => line.unitPrice * remainingQty - remainingDiscount;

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
    this.legacy = false,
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
    final List<SaleLine> lines = _parseLines(payload['lines']);
    return ReturnAudit(
      returnId: _requireString(payload, 'return_id'),
      originalSaleId: _requireString(payload, 'original_sale_id'),
      lines: lines,
      refundMethod: _requireString(payload, 'refund_method'),
      operatorId: _requireString(payload, 'operator_id'),
      authorizedBy: _optionalString(payload['authorized_by']),
      reason: _optionalString(payload['reason']),
      eventId: eventId,
      occurredAt: occurredAt,
      legacy: lines.any((SaleLine line) => line.lineId == null),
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

  /// 旧事件没有行标识，只能按原单同商品行顺序回退匹配。
  final bool legacy;

  Money get total =>
      lines.fold<Money>(Money.zero, (sum, line) => sum + line.total);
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
    final List<String> lineIds = <String>[
      for (var index = 0; index < sale.lines.length; index++)
        sale.lines[index].lineId ?? '${sale.eventId}:$index',
    ];
    final Map<String, int> lineIndexById = <String, int>{
      for (var index = 0; index < lineIds.length; index++)
        lineIds[index]: index,
    };
    final Map<String, List<int>> indexesByProduct = <String, List<int>>{};
    for (var index = 0; index < sale.lines.length; index++) {
      indexesByProduct
          .putIfAbsent(sale.lines[index].productId, () => <int>[])
          .add(index);
    }
    final List<num> returnedQty = List<num>.filled(sale.lines.length, 0);
    final List<Money> returnedDiscount = List<Money>.filled(
      sale.lines.length,
      Money.zero,
    );
    final Map<String, int> legacyCursor = <String, int>{};
    for (final ReturnAudit record in returns) {
      for (final SaleLine line in record.lines) {
        final String? returnLineId = line.lineId;
        final int? exactIndex = returnLineId == null
            ? null
            : lineIndexById[returnLineId];
        if (exactIndex != null) {
          returnedQty[exactIndex] += line.qty;
          returnedDiscount[exactIndex] += line.discount;
          continue;
        }
        // 旧事件没有行标识：按原单同商品行顺序回退匹配剩余数量。
        final List<int> candidates =
            indexesByProduct[line.productId] ?? const <int>[];
        var cursor = legacyCursor[line.productId] ?? 0;
        var qtyLeft = line.qty;
        var discountLeft = line.discount;
        while (qtyLeft > 0 && cursor < candidates.length) {
          final int index = candidates[cursor];
          final num available = sale.lines[index].qty - returnedQty[index];
          if (available <= 0) {
            cursor++;
            continue;
          }
          final num take = qtyLeft < available ? qtyLeft : available;
          final Money takeDiscount = take == qtyLeft
              ? discountLeft
              : discountLeft * take / qtyLeft;
          returnedQty[index] += take;
          returnedDiscount[index] += takeDiscount;
          qtyLeft -= take;
          discountLeft = discountLeft - takeDiscount;
          if (available <= take) {
            cursor++;
          }
        }
        if (qtyLeft > 0 && candidates.isNotEmpty) {
          returnedQty[candidates.first] += qtyLeft;
          returnedDiscount[candidates.first] += discountLeft;
        }
        legacyCursor[line.productId] = cursor;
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
        for (var index = 0; index < sale.lines.length; index++)
          ReturnableLine(
            lineId: lineIds[index],
            line: sale.lines[index],
            returnedQty: returnedQty[index],
            returnedDiscount: returnedDiscount[index],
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

  Money get returnedTotal =>
      returns.fold<Money>(Money.zero, (sum, record) => sum + record.total);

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

/// 销售行的展示名：新形态「货品名·形态名」（如「中华·条」）；旧单形态保持货品名。
String saleLineDisplayName(SaleLine line) {
  final String formName = line.formNameSnapshot?.trim() ?? '';
  if (formName.isEmpty) {
    return line.name;
  }
  if (line.formId != null && line.formId!.startsWith('legacy:form:')) {
    return line.name;
  }
  return '${line.name}·$formName';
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
