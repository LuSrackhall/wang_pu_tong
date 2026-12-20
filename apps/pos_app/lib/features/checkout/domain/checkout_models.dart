import 'package:ledger_core/ledger_core.dart';

/// 面向用户的收银业务错误。
final class CheckoutException implements Exception {
  CheckoutException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 草稿状态：当前正在编辑的购物车，或已挂起等待取回。
enum DraftStatus {
  active('active'),
  held('held');

  const DraftStatus(this.wireName);

  final String wireName;

  static DraftStatus parse(String value) {
    for (final status in values) {
      if (status.wireName == value) {
        return status;
      }
    }
    throw FormatException('unknown draft status: $value');
  }
}

/// 购物车中的一行。
final class CheckoutLine {
  const CheckoutLine({
    this.lineId,
    required this.productId,
    required this.sku,
    required this.name,
    required this.qty,
    required this.unitPrice,
    this.discount = Money.zero,
    this.originalPrice,
    this.priceOverriddenBy,
    this.formId,
    this.formNameSnapshot,
    this.formPathSnapshot,
    this.leafQtySnapshot,
    this.leafQty,
  });

  factory CheckoutLine.fromProduct(ProductRecord product, {num qty = 1}) {
    final String legacyName = product.unit.trim().isEmpty
        ? '件'
        : product.unit.trim();
    return CheckoutLine(
      lineId: newEventId(),
      productId: product.productId,
      sku: product.sku,
      name: product.name,
      qty: qty,
      unitPrice: product.currentPrice,
      formId: 'legacy:form:${product.productId}',
      formNameSnapshot: legacyName,
      formPathSnapshot: <String>[legacyName],
      leafQtySnapshot: 1,
      leafQty: qty,
    );
  }

  /// 按包装形态加入购物车的一行（新模型：一货多形态，同货品不同形态分行）。
  factory CheckoutLine.fromForm(
    ProductRecord product,
    PackagingFormRecord form, {
    num qty = 1,
    required int leafQtySnapshot,
    required List<String> formPathSnapshot,
  }) {
    return CheckoutLine(
      lineId: newEventId(),
      productId: product.productId,
      sku: product.sku,
      name: product.name,
      qty: qty,
      unitPrice: form.price,
      formId: form.formId,
      formNameSnapshot: form.name,
      formPathSnapshot: List<String>.unmodifiable(formPathSnapshot),
      leafQtySnapshot: leafQtySnapshot,
      leafQty: qty * leafQtySnapshot,
    );
  }

  factory CheckoutLine.fromJson(Map<String, Object?> json) {
    final originalPrice = json['original_price'];
    final overriddenBy = json['price_overridden_by'];
    final rawLineId = json['line_id'];
    final rawFormPath = json['form_path_snapshot'];
    final rawLeafQtySnapshot = json['leaf_qty_snapshot'];
    final rawLeafQty = json['leaf_qty'];
    return CheckoutLine(
      lineId: rawLineId is String && rawLineId.isNotEmpty ? rawLineId : null,
      productId: _requireString(json, 'product_id'),
      sku: _requireString(json, 'sku'),
      name: _requireString(json, 'name'),
      qty: _requireNumber(json, 'qty'),
      unitPrice: _requireMoney(json, 'unit_price'),
      discount: json.containsKey('discount')
          ? _requireMoney(json, 'discount')
          : Money.zero,
      originalPrice: originalPrice == null
          ? null
          : _asMoney(originalPrice, 'original_price'),
      priceOverriddenBy: overriddenBy == null
          ? null
          : _asString(overriddenBy, 'price_overridden_by'),
      formId: json['form_id'] is String ? json['form_id']! as String : null,
      formNameSnapshot: json['form_name_snapshot'] is String
          ? json['form_name_snapshot']! as String
          : null,
      formPathSnapshot:
          rawFormPath is List &&
              rawFormPath.every((element) => element is String)
          ? rawFormPath
                .map((element) => element as String)
                .toList(growable: false)
          : null,
      leafQtySnapshot: rawLeafQtySnapshot is int ? rawLeafQtySnapshot : null,
      leafQty: rawLeafQty is num ? rawLeafQty : null,
    );
  }

  /// 行标识；进入 `sale.committed` 事件后保持稳定，供按行退货使用。
  final String? lineId;

  final String productId;
  final String sku;
  final String name;
  final num qty;
  final Money unitPrice;
  final Money discount;

  /// 本单优惠前的原始单价；未改价时为 null。
  final Money? originalPrice;

  /// 本单优惠价的授权人；未改价时为 null。
  final String? priceOverriddenBy;

  /// 包装形态快照五字段（旧单形态行按旧单形态合成）。
  final String? formId;
  final String? formNameSnapshot;
  final List<String>? formPathSnapshot;
  final int? leafQtySnapshot;
  final num? leafQty;

  bool get priceOverridden => originalPrice != null;

  /// 行文案：新形态为「货品名·形态名」（如「中华·条」）；旧单形态保持货品名。
  String get displayName {
    final String formName = formNameSnapshot?.trim() ?? '';
    if (formName.isEmpty) return name;
    if (formId != null && formId!.startsWith('legacy:form:')) return name;
    return '$name·$formName';
  }

  /// 本行叶件总量（旧单形态回退为 qty）。
  num get effectiveLeafQty => leafQty ?? qty;

  /// 行金额 = 数量 × 单价 − 折扣。
  Money get total => unitPrice * qty - discount;

  CheckoutLine withQty(num value) {
    return CheckoutLine(
      lineId: lineId,
      productId: productId,
      sku: sku,
      name: name,
      qty: value,
      unitPrice: unitPrice,
      discount: discount,
      originalPrice: originalPrice,
      priceOverriddenBy: priceOverriddenBy,
      formId: formId,
      formNameSnapshot: formNameSnapshot,
      formPathSnapshot: formPathSnapshot,
      leafQtySnapshot: leafQtySnapshot,
      leafQty: leafQtySnapshot == null ? leafQty : value * leafQtySnapshot!,
    );
  }

  CheckoutLine withFormSnapshot({
    required String formId,
    required String formNameSnapshot,
    required List<String> formPathSnapshot,
    required int leafQtySnapshot,
  }) {
    return CheckoutLine(
      lineId: lineId,
      productId: productId,
      sku: sku,
      name: name,
      qty: qty,
      unitPrice: unitPrice,
      discount: discount,
      originalPrice: originalPrice,
      priceOverriddenBy: priceOverriddenBy,
      formId: formId,
      formNameSnapshot: formNameSnapshot,
      formPathSnapshot: List<String>.unmodifiable(formPathSnapshot),
      leafQtySnapshot: leafQtySnapshot,
      leafQty: qty * leafQtySnapshot,
    );
  }

  CheckoutLine withPrice({
    required Money newPrice,
    required String authorizedBy,
  }) {
    return CheckoutLine(
      lineId: lineId,
      productId: productId,
      sku: sku,
      name: name,
      qty: qty,
      unitPrice: newPrice,
      discount: discount,
      originalPrice: originalPrice ?? unitPrice,
      priceOverriddenBy: authorizedBy,
      formId: formId,
      formNameSnapshot: formNameSnapshot,
      formPathSnapshot: formPathSnapshot,
      leafQtySnapshot: leafQtySnapshot,
      leafQty: leafQty,
    );
  }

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
    if (originalPrice != null) 'original_price': originalPrice!.toYuan(),
    if (originalPrice != null) 'original_price_cents': originalPrice!.cents,
    if (priceOverriddenBy != null) 'price_overridden_by': priceOverriddenBy,
    if (formId != null) 'form_id': formId,
    if (formNameSnapshot != null) 'form_name_snapshot': formNameSnapshot,
    if (formPathSnapshot != null) 'form_path_snapshot': formPathSnapshot,
    if (leafQtySnapshot != null) 'leaf_qty_snapshot': leafQtySnapshot,
    if (leafQty != null) 'leaf_qty': leafQty,
  };
}

/// 一笔待结账的购物车草稿。
///
/// 草稿每次变更都落盘到 SQLite，因此应用重启或断电后未结单不会丢失。
final class CartDraft {
  const CartDraft({
    required this.draftId,
    required this.saleId,
    required this.status,
    required this.note,
    required this.createdAt,
    required this.updatedAt,
    required this.lines,
  });

  factory CartDraft.fromJson(Map<String, Object?> json) {
    final rawLines = json['lines'];
    if (rawLines is! List) {
      throw const FormatException('lines must be a list');
    }
    return CartDraft(
      draftId: _requireString(json, 'draft_id'),
      saleId: _requireString(json, 'sale_id'),
      status: DraftStatus.parse(_requireString(json, 'status')),
      note: json['note'] is String ? json['note']! as String : '',
      createdAt: _requireDateTime(json, 'created_at_ms'),
      updatedAt: _requireDateTime(json, 'updated_at_ms'),
      lines: List<CheckoutLine>.unmodifiable(<CheckoutLine>[
        for (final raw in rawLines)
          if (raw is Map) CheckoutLine.fromJson(Map<String, Object?>.from(raw)),
      ]),
    );
  }

  final String draftId;
  final String saleId;
  final DraftStatus status;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<CheckoutLine> lines;

  Money get total =>
      lines.fold<Money>(Money.zero, (sum, line) => sum + line.total);

  /// 全部行的叶件总量（跨形态不能直接 sum qty，按 leaf_qty 统计）。
  num get totalQty =>
      lines.fold<num>(0, (sum, line) => sum + line.effectiveLeafQty);

  bool get isEmpty => lines.isEmpty;

  CheckoutLine? lineFor(String productId, [String? formId]) {
    for (final line in lines) {
      if (line.productId == productId &&
          (formId == null || line.formId == formId)) {
        return line;
      }
    }
    return null;
  }

  CartDraft copyWith({
    DraftStatus? status,
    String? note,
    DateTime? updatedAt,
    List<CheckoutLine>? lines,
  }) {
    return CartDraft(
      draftId: draftId,
      saleId: saleId,
      status: status ?? this.status,
      note: note ?? this.note,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lines: lines ?? this.lines,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'draft_id': draftId,
    'sale_id': saleId,
    'status': status.wireName,
    'note': note,
    'created_at_ms': createdAt.toUtc().millisecondsSinceEpoch,
    'updated_at_ms': updatedAt.toUtc().millisecondsSinceEpoch,
    'lines': <Object?>[for (final line in lines) line.toJson()],
  };
}

/// 一种支付方式与对应金额。
final class CheckoutPayment {
  const CheckoutPayment({required this.method, required this.amount});

  final String method;
  final Money amount;

  Map<String, Object?> toJson() => <String, Object?>{
    'method': method,
    'amount': amount.toYuan(),
    'amount_cents': amount.cents,
  };
}

/// 第一版支持的支付方式。
abstract final class PaymentMethods {
  static const String cash = 'cash';
  static const String wechat = 'wechat';
  static const String alipay = 'alipay';
  static const String bankCard = 'bank_card';
  static const String other = 'other';

  static const List<String> all = <String>[
    cash,
    wechat,
    alipay,
    bankCard,
    other,
  ];

  static String label(String method) => switch (method) {
    cash => '现金',
    wechat => '微信',
    alipay => '支付宝',
    bankCard => '银行卡',
    other => '其他',
    _ => method,
  };
}

String _requireString(Map<String, Object?> json, String key) {
  final value = json[key];
  return _asString(value, key);
}

String _asString(Object? value, String key) {
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('$key must be a non-empty string');
  }
  return value;
}

num _requireNumber(Map<String, Object?> json, String key) {
  return _asNumber(json[key], key);
}

num _asNumber(Object? value, String key) {
  if (value is! num) {
    throw FormatException('$key must be a number');
  }
  return value;
}

Money _requireMoney(Map<String, Object?> json, String key) {
  final cents = json['${key}_cents'];
  if (cents is int) {
    return Money.cents(cents);
  }
  return _asMoney(json[key], key);
}

Money _asMoney(Object? value, String key) {
  if (value is! num) {
    throw FormatException('$key must be a number');
  }
  return Money.fromYuan(value);
}

DateTime _requireDateTime(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! int) {
    throw FormatException('$key must be an integer timestamp');
  }
  return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
}
