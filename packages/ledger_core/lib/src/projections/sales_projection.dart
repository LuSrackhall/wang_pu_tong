import '../event.dart';
import '../hlc.dart';
import '../money.dart';
import 'projection_support.dart';

/// 收银单中的一行商品。
final class SaleLine {
  const SaleLine({
    this.lineId,
    required this.productId,
    required this.sku,
    required this.name,
    required this.qty,
    required this.unitPrice,
    required this.discount,
    this.formId,
    this.formNameSnapshot,
    this.formPathSnapshot,
    this.leafQtySnapshot,
    this.leafQty,
  });

  /// 行标识：同一收银单内唯一，用于按行退货。
  ///
  /// 旧事件没有该字段，由 [SaleRecord.fromJson]/投影按
  /// `事件 ID:行序号` 稳定补全。
  final String? lineId;

  final String productId;
  final String sku;
  final String name;
  final num qty;
  final Money unitPrice;
  final Money discount;

  /// 包装形态快照五字段（旧事件无快照时为 null）。
  final String? formId;
  final String? formNameSnapshot;
  final List<String>? formPathSnapshot;
  final int? leafQtySnapshot;
  final num? leafQty;

  /// 行金额 = 数量 × 单价 − 折扣。
  Money get total => unitPrice * qty - discount;

  Map<String, Object?> toJson() => <String, Object?>{
    if (lineId != null) 'line_id': lineId,
    'product_id': productId,
    'sku': sku,
    'name': name,
    'qty': qty,
    'unit_price': unitPrice.toYuan(),
    'unit_price_cents': unitPrice.cents,
    'discount': discount.toYuan(),
    'discount_cents': discount.cents,
    if (formId != null) 'form_id': formId,
    if (formNameSnapshot != null) 'form_name_snapshot': formNameSnapshot,
    if (formPathSnapshot != null) 'form_path_snapshot': formPathSnapshot,
    if (leafQtySnapshot != null) 'leaf_qty_snapshot': leafQtySnapshot,
    if (leafQty != null) 'leaf_qty': leafQty,
  };

  factory SaleLine.fromJson(
    Map<String, Object?> json, {
    String? fallbackLineId,
  }) {
    final rawLineId = json['line_id'];
    final rawFormId = json['form_id'];
    final rawFormName = json['form_name_snapshot'];
    final rawFormPath = json['form_path_snapshot'];
    final rawLeafQtySnapshot = json['leaf_qty_snapshot'];
    final rawLeafQty = json['leaf_qty'];
    final hasSnapshot =
        rawFormId is String &&
        rawFormName is String &&
        rawFormPath is List &&
        rawFormPath.every((element) => element is String) &&
        rawLeafQtySnapshot is int &&
        rawLeafQty is num;
    return SaleLine(
      lineId: rawLineId is String && rawLineId.isNotEmpty
          ? rawLineId
          : fallbackLineId,
      productId: projectionString(json, 'product_id'),
      sku: projectionString(json, 'sku'),
      name: projectionString(json, 'name'),
      qty: projectionNumber(json, 'qty'),
      unitPrice: projectionMoney(json, 'unit_price'),
      discount: projectionMoney(json, 'discount'),
      formId: hasSnapshot ? rawFormId : null,
      formNameSnapshot: hasSnapshot ? rawFormName : null,
      formPathSnapshot: hasSnapshot
          ? rawFormPath
                .map((element) => element as String)
                .toList(growable: false)
          : null,
      leafQtySnapshot: hasSnapshot ? rawLeafQtySnapshot : null,
      leafQty: hasSnapshot ? rawLeafQty : null,
    );
  }
}

/// 一笔支付方式与金额。
final class PaymentRecord {
  const PaymentRecord({required this.method, required this.amount});

  final String method;
  final Money amount;

  Map<String, Object?> toJson() => <String, Object?>{
    'method': method,
    'amount': amount.toYuan(),
    'amount_cents': amount.cents,
  };

  factory PaymentRecord.fromJson(Map<String, Object?> json) => PaymentRecord(
    method: projectionString(json, 'method'),
    amount: projectionMoney(json, 'amount'),
  );
}

/// 收银单投影记录。
final class SaleRecord {
  SaleRecord({
    required this.saleId,
    required this.lines,
    required this.payments,
    required this.total,
    required this.operatorId,
    required this.shiftId,
    required this.eventId,
    required this.hlc,
    required this.occurredAt,
    this.voided = false,
    this.voidReason,
    this.voidOperatorId,
    this.voidEventId,
    this.voidedAt,
  });

  final String saleId;
  final List<SaleLine> lines;
  final List<PaymentRecord> payments;
  final Money total;
  final String operatorId;
  final String shiftId;
  final String eventId;
  final Hlc hlc;
  final DateTime occurredAt;
  bool voided;
  String? voidReason;
  String? voidOperatorId;
  String? voidEventId;
  DateTime? voidedAt;

  Money get lineTotal =>
      lines.fold<Money>(Money.zero, (sum, line) => sum + line.total);

  Money get netTotal => voided ? Money.zero : total;

  Map<String, Object?> toJson() => <String, Object?>{
    'sale_id': saleId,
    'lines': <Object?>[for (final line in lines) line.toJson()],
    'payments': <Object?>[for (final payment in payments) payment.toJson()],
    'total': total.toYuan(),
    'total_cents': total.cents,
    'operator_id': operatorId,
    'shift_id': shiftId,
    'event_id': eventId,
    'hlc': hlc.toJson(),
    'occurred_at': occurredAt.toUtc().toIso8601String(),
    'voided': voided,
    'void_reason': voidReason,
    'void_operator_id': voidOperatorId,
    'void_event_id': voidEventId,
    'voided_at': voidedAt?.toUtc().toIso8601String(),
  };

  factory SaleRecord.fromJson(Map<String, Object?> json) {
    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('sale hlc must be a map');
    }
    final eventId = projectionString(json, 'event_id');
    final linesJson = json['lines'];
    final paymentsJson = json['payments'];
    return SaleRecord(
      saleId: projectionString(json, 'sale_id'),
      lines: <SaleLine>[
        if (linesJson is List)
          for (var index = 0; index < linesJson.length; index++)
            if (linesJson[index] is Map)
              SaleLine.fromJson(
                Map<String, Object?>.from(linesJson[index] as Map),
                fallbackLineId: '$eventId:$index',
              ),
      ],
      payments: <PaymentRecord>[
        if (paymentsJson is List)
          for (final raw in paymentsJson)
            if (raw is Map)
              PaymentRecord.fromJson(Map<String, Object?>.from(raw)),
      ],
      total: projectionMoney(json, 'total'),
      operatorId: projectionString(json, 'operator_id'),
      shiftId: projectionString(json, 'shift_id'),
      eventId: projectionString(json, 'event_id'),
      hlc: Hlc.fromJson(Map<String, Object?>.from(hlcJson)),
      occurredAt: DateTime.parse(projectionString(json, 'occurred_at')).toUtc(),
      voided: json['voided'] == true,
      voidReason: json['void_reason'] as String?,
      voidOperatorId: json['void_operator_id'] as String?,
      voidEventId: json['void_event_id'] as String?,
      voidedAt: json['voided_at'] is String
          ? DateTime.parse(json['voided_at'] as String).toUtc()
          : null,
    );
  }
}

/// 退货单投影记录。
final class ReturnRecord {
  const ReturnRecord({
    required this.returnId,
    required this.originalSaleId,
    required this.lines,
    required this.refundMethod,
    required this.operatorId,
    required this.eventId,
    required this.hlc,
    required this.occurredAt,
  });

  final String returnId;
  final String originalSaleId;
  final List<SaleLine> lines;
  final String refundMethod;
  final String operatorId;
  final String eventId;
  final Hlc hlc;
  final DateTime occurredAt;

  Money get total =>
      lines.fold<Money>(Money.zero, (sum, line) => sum + line.total);

  Map<String, Object?> toJson() => <String, Object?>{
    'return_id': returnId,
    'original_sale_id': originalSaleId,
    'lines': <Object?>[for (final line in lines) line.toJson()],
    'refund_method': refundMethod,
    'operator_id': operatorId,
    'event_id': eventId,
    'hlc': hlc.toJson(),
    'occurred_at': occurredAt.toUtc().toIso8601String(),
  };

  factory ReturnRecord.fromJson(Map<String, Object?> json) {
    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('return hlc must be a map');
    }
    final linesJson = json['lines'];
    return ReturnRecord(
      returnId: projectionString(json, 'return_id'),
      originalSaleId: projectionString(json, 'original_sale_id'),
      lines: <SaleLine>[
        if (linesJson is List)
          for (final raw in linesJson)
            if (raw is Map) SaleLine.fromJson(Map<String, Object?>.from(raw)),
      ],
      refundMethod: projectionString(json, 'refund_method'),
      operatorId: projectionString(json, 'operator_id'),
      eventId: projectionString(json, 'event_id'),
      hlc: Hlc.fromJson(Map<String, Object?>.from(hlcJson)),
      occurredAt: DateTime.parse(projectionString(json, 'occurred_at')).toUtc(),
    );
  }
}

/// 一次冲正（作废收银单）事件记录。
final class SaleVoidRecord {
  const SaleVoidRecord({
    required this.saleId,
    required this.reason,
    required this.operatorId,
    required this.eventId,
    required this.hlc,
    required this.occurredAt,
  });

  final String saleId;
  final String reason;
  final String operatorId;
  final String eventId;
  final Hlc hlc;
  final DateTime occurredAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'sale_id': saleId,
    'reason': reason,
    'operator_id': operatorId,
    'event_id': eventId,
    'hlc': hlc.toJson(),
    'occurred_at': occurredAt.toUtc().toIso8601String(),
  };

  factory SaleVoidRecord.fromJson(Map<String, Object?> json) {
    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('sale void hlc must be a map');
    }
    return SaleVoidRecord(
      saleId: projectionString(json, 'sale_id'),
      reason: projectionString(json, 'reason'),
      operatorId: projectionString(json, 'operator_id'),
      eventId: projectionString(json, 'event_id'),
      hlc: Hlc.fromJson(Map<String, Object?>.from(hlcJson)),
      occurredAt: DateTime.parse(projectionString(json, 'occurred_at')).toUtc(),
    );
  }
}

/// 销售汇总。收银、退货、冲正分别统计，净额 = 收银 − 退货 − 冲正。
final class SalesSummary {
  const SalesSummary({
    required this.grossSales,
    required this.returnsTotal,
    required this.voidsTotal,
    required this.saleCount,
    required this.returnCount,
    required this.voidCount,
    required this.paymentTotals,
  });

  static const SalesSummary empty = SalesSummary(
    grossSales: Money.zero,
    returnsTotal: Money.zero,
    voidsTotal: Money.zero,
    saleCount: 0,
    returnCount: 0,
    voidCount: 0,
    paymentTotals: <String, Money>{},
  );

  final Money grossSales;
  final Money returnsTotal;
  final Money voidsTotal;
  final int saleCount;
  final int returnCount;
  final int voidCount;
  final Map<String, Money> paymentTotals;

  Money get netSales => grossSales - returnsTotal - voidsTotal;

  bool get isEmpty => saleCount == 0 && returnCount == 0 && voidCount == 0;
}

/// 收银、退货与冲正投影。
///
/// 汇总口径：收银合计包含全部收银单（含之后被冲正的单）；冲正合计是被
/// 冲正收银单的金额；退货合计是退货单金额；净销售 = 收银 − 冲正 − 退货。
final class SalesProjection {
  SalesProjection();

  final Map<String, SaleRecord> _sales = <String, SaleRecord>{};
  final Map<String, ReturnRecord> _returns = <String, ReturnRecord>{};
  final Map<String, SaleVoidRecord> _voids = <String, SaleVoidRecord>{};

  Map<String, SaleRecord> get sales =>
      Map<String, SaleRecord>.unmodifiable(_sales);

  Map<String, ReturnRecord> get returns =>
      Map<String, ReturnRecord>.unmodifiable(_returns);

  Map<String, SaleVoidRecord> get voids =>
      Map<String, SaleVoidRecord>.unmodifiable(_voids);

  SaleRecord? sale(String saleId) => _sales[saleId];

  ReturnRecord? returnById(String returnId) => _returns[returnId];

  void apply(DomainEvent event) {
    switch (event.type) {
      case 'sale.committed':
        _applySale(event);
      case 'return.committed':
        _applyReturn(event);
      case 'sale.voided':
        _applyVoid(event);
    }
  }

  void _applySale(DomainEvent event) {
    final payload = event.payload;
    final saleId = projectionString(payload, 'sale_id');
    if (_sales.containsKey(saleId)) {
      return;
    }
    final rawLines = projectionMapList(payload, 'lines');
    final lines = <SaleLine>[
      for (var index = 0; index < rawLines.length; index++)
        SaleLine.fromJson(
          rawLines[index],
          fallbackLineId: '${event.eventId}:$index',
        ),
    ];
    final payments = projectionMapList(
      payload,
      'payments',
    ).map(PaymentRecord.fromJson).toList(growable: false);
    final record = SaleRecord(
      saleId: saleId,
      lines: lines,
      payments: payments,
      total: projectionMoney(payload, 'total'),
      operatorId: projectionString(payload, 'operator_id'),
      shiftId: projectionString(payload, 'shift_id'),
      eventId: event.eventId,
      hlc: event.hlc,
      occurredAt: event.occurredAt,
    );
    final voidRecord = _voids[saleId];
    if (voidRecord != null) {
      _markVoided(record, voidRecord);
    }
    _sales[saleId] = record;
  }

  void _applyReturn(DomainEvent event) {
    final payload = event.payload;
    final returnId = projectionString(payload, 'return_id');
    if (_returns.containsKey(returnId)) {
      return;
    }
    _returns[returnId] = ReturnRecord(
      returnId: returnId,
      originalSaleId: projectionString(payload, 'original_sale_id'),
      lines: projectionMapList(
        payload,
        'lines',
      ).map(SaleLine.fromJson).toList(growable: false),
      refundMethod: projectionString(payload, 'refund_method'),
      operatorId: projectionString(payload, 'operator_id'),
      eventId: event.eventId,
      hlc: event.hlc,
      occurredAt: event.occurredAt,
    );
  }

  void _applyVoid(DomainEvent event) {
    final payload = event.payload;
    final saleId = projectionString(payload, 'sale_id');
    if (_voids.containsKey(saleId)) {
      return;
    }
    final voidRecord = SaleVoidRecord(
      saleId: saleId,
      reason: projectionString(payload, 'reason'),
      operatorId: projectionString(payload, 'operator_id'),
      eventId: event.eventId,
      hlc: event.hlc,
      occurredAt: event.occurredAt,
    );
    _voids[saleId] = voidRecord;
    final sale = _sales[saleId];
    if (sale != null) {
      _markVoided(sale, voidRecord);
    }
  }

  void _markVoided(SaleRecord sale, SaleVoidRecord voidRecord) {
    sale.voided = true;
    sale.voidReason = voidRecord.reason;
    sale.voidOperatorId = voidRecord.operatorId;
    sale.voidEventId = voidRecord.eventId;
    sale.voidedAt = voidRecord.occurredAt;
  }

  SalesSummary get summary {
    return _buildSummary(_sales.values, _returns.values);
  }

  Money get grossSales =>
      _sales.values.fold<Money>(Money.zero, (sum, sale) => sum + sale.total);

  Money get returnsTotal => _returns.values.fold<Money>(
    Money.zero,
    (sum, record) => sum + record.total,
  );

  Money get voidsTotal => _sales.values
      .where((sale) => sale.voided)
      .fold<Money>(Money.zero, (sum, sale) => sum + sale.total);

  Money get netSales => grossSales - returnsTotal - voidsTotal;

  Map<String, Money> get paymentTotals =>
      _buildPaymentTotals(_sales.values, _returns.values);

  /// 指定班次的汇总：退货与冲正归入原收银单所属班次。
  SalesSummary summaryForShift(String shiftId) {
    final sales = _sales.values.where((sale) => sale.shiftId == shiftId);
    final saleList = sales.toList(growable: false);
    final saleIds = saleList.map((sale) => sale.saleId).toSet();
    final returns = _returns.values.where(
      (record) => saleIds.contains(record.originalSaleId),
    );
    return _buildSummary(saleList, returns);
  }

  /// 按自然日分组的汇总，日期取自各类事件自身的 occurredAt。
  ///
  /// [utcOffsetMinutes] 用于把 UTC 时间转换到门店本地时区后再分日，
  /// 默认 0（UTC）。
  Map<String, SalesSummary> dailySummaries({int utcOffsetMinutes = 0}) {
    final buckets = <String, _MutableSalesSummary>{};
    _MutableSalesSummary bucketAt(DateTime at) {
      final key = _dateKey(at, utcOffsetMinutes);
      return buckets.putIfAbsent(key, _MutableSalesSummary.new);
    }

    for (final sale in _sales.values) {
      final bucket = bucketAt(sale.occurredAt);
      bucket.grossSales += sale.total;
      bucket.saleCount += 1;
      for (final payment in sale.payments) {
        bucket.addPayment(payment.method, payment.amount);
      }
      if (sale.voided) {
        final voidBucket = bucketAt(sale.voidedAt ?? sale.occurredAt);
        voidBucket.voidsTotal += sale.total;
        voidBucket.voidCount += 1;
        for (final payment in sale.payments) {
          voidBucket.addPayment(payment.method, -payment.amount);
        }
      }
    }
    for (final record in _returns.values) {
      final bucket = bucketAt(record.occurredAt);
      bucket.returnsTotal += record.total;
      bucket.returnCount += 1;
      bucket.addPayment(record.refundMethod, -record.total);
    }
    return <String, SalesSummary>{
      for (final entry in buckets.entries) entry.key: entry.value.toSummary(),
    };
  }

  /// 指定日期的汇总。
  SalesSummary summaryForDate(DateTime day, {int utcOffsetMinutes = 0}) {
    final key = _dateKey(day, utcOffsetMinutes);
    return dailySummaries(utcOffsetMinutes: utcOffsetMinutes)[key] ??
        SalesSummary.empty;
  }

  SalesSummary _buildSummary(
    Iterable<SaleRecord> sales,
    Iterable<ReturnRecord> returns,
  ) {
    final saleList = sales.toList(growable: false);
    final returnList = returns.toList(growable: false);
    return SalesSummary(
      grossSales: saleList.fold<Money>(
        Money.zero,
        (sum, sale) => sum + sale.total,
      ),
      returnsTotal: returnList.fold<Money>(
        Money.zero,
        (sum, record) => sum + record.total,
      ),
      voidsTotal: saleList
          .where((sale) => sale.voided)
          .fold<Money>(Money.zero, (sum, sale) => sum + sale.total),
      saleCount: saleList.length,
      returnCount: returnList.length,
      voidCount: saleList.where((sale) => sale.voided).length,
      paymentTotals: _buildPaymentTotals(saleList, returnList),
    );
  }

  Map<String, Money> _buildPaymentTotals(
    Iterable<SaleRecord> sales,
    Iterable<ReturnRecord> returns,
  ) {
    final totals = <String, Money>{};
    void add(String method, Money amount) {
      totals[method] = (totals[method] ?? Money.zero) + amount;
    }

    for (final sale in sales) {
      for (final payment in sale.payments) {
        add(payment.method, payment.amount);
      }
      if (sale.voided) {
        for (final payment in sale.payments) {
          add(payment.method, -payment.amount);
        }
      }
    }
    for (final record in returns) {
      add(record.refundMethod, -record.total);
    }
    return Map<String, Money>.unmodifiable(totals);
  }

  static String _dateKey(DateTime at, int utcOffsetMinutes) {
    final shifted = at.toUtc().add(Duration(minutes: utcOffsetMinutes));
    final month = shifted.month.toString().padLeft(2, '0');
    final day = shifted.day.toString().padLeft(2, '0');
    return '${shifted.year}-$month-$day';
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'sales': <Object?>[for (final record in _sales.values) record.toJson()],
    'returns': <Object?>[for (final record in _returns.values) record.toJson()],
    'voids': <Object?>[for (final record in _voids.values) record.toJson()],
  };

  factory SalesProjection.fromJson(Map<String, Object?> json) {
    final projection = SalesProjection();
    final salesJson = json['sales'];
    if (salesJson is List) {
      for (final raw in salesJson) {
        if (raw is! Map) {
          continue;
        }
        final record = SaleRecord.fromJson(Map<String, Object?>.from(raw));
        projection._sales[record.saleId] = record;
      }
    }
    final returnsJson = json['returns'];
    if (returnsJson is List) {
      for (final raw in returnsJson) {
        if (raw is! Map) {
          continue;
        }
        final record = ReturnRecord.fromJson(Map<String, Object?>.from(raw));
        projection._returns[record.returnId] = record;
      }
    }
    final voidsJson = json['voids'];
    if (voidsJson is List) {
      for (final raw in voidsJson) {
        if (raw is! Map) {
          continue;
        }
        final record = SaleVoidRecord.fromJson(Map<String, Object?>.from(raw));
        projection._voids[record.saleId] = record;
        final sale = projection._sales[record.saleId];
        if (sale != null && !sale.voided) {
          projection._markVoided(sale, record);
        }
      }
    }
    return projection;
  }
}

class _MutableSalesSummary {
  Money grossSales = Money.zero;
  Money returnsTotal = Money.zero;
  Money voidsTotal = Money.zero;
  int saleCount = 0;
  int returnCount = 0;
  int voidCount = 0;
  final Map<String, Money> paymentTotals = <String, Money>{};

  void addPayment(String method, Money amount) {
    paymentTotals[method] = (paymentTotals[method] ?? Money.zero) + amount;
  }

  SalesSummary toSummary() => SalesSummary(
    grossSales: grossSales,
    returnsTotal: returnsTotal,
    voidsTotal: voidsTotal,
    saleCount: saleCount,
    returnCount: returnCount,
    voidCount: voidCount,
    paymentTotals: Map<String, Money>.unmodifiable(paymentTotals),
  );
}
