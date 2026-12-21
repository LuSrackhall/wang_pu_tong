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
    this.stockUnitId = '',
    required this.sku,
    required this.name,
    required this.qty,
    required this.unitPrice,
    this.discount = Money.zero,
    this.originalPrice,
    this.priceOverriddenBy,
  });

  factory CheckoutLine.fromProduct(ProductRecord product, {num qty = 1}) {
    return CheckoutLine(
      lineId: newEventId(),
      productId: product.productId,
      stockUnitId: product.productId,
      sku: product.sku,
      name: product.name,
      qty: qty,
      unitPrice: product.currentPrice,
    );
  }

  factory CheckoutLine.fromStockUnit(
    StockUnitRecord stockUnit,
    ProductRecord product, {
    num qty = 1,
  }) {
    return CheckoutLine(
      lineId: newEventId(),
      productId: product.productId,
      stockUnitId: stockUnit.stockUnitId,
      sku: product.sku,
      name: product.name,
      qty: qty,
      unitPrice: stockUnit.price,
    );
  }

  factory CheckoutLine.fromJson(Map<String, Object?> json) {
    final originalPrice = json['original_price'];
    final overriddenBy = json['price_overridden_by'];
    final rawLineId = json['line_id'];
    final rawStockUnitId = json['stock_unit_id'];
    return CheckoutLine(
      lineId: rawLineId is String && rawLineId.isNotEmpty ? rawLineId : null,
      productId: _requireString(json, 'product_id'),
      stockUnitId: rawStockUnitId is String ? rawStockUnitId : '',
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
    );
  }

  /// 行标识；进入 `sale.committed` 事件后保持稳定，供按行退货使用。
  final String? lineId;

  final String productId;

  /// 库存单位 ID：收银按条码扫描命中 stock_unit 后记录。
  final String stockUnitId;
  final String sku;
  final String name;
  final num qty;
  final Money unitPrice;
  final Money discount;

  /// 本单优惠前的原始单价；未改价时为 null。
  final Money? originalPrice;

  /// 本单优惠价的授权人；未改价时为 null。
  final String? priceOverriddenBy;

  bool get priceOverridden => originalPrice != null;

  /// 行金额 = 数量 × 单价 − 折扣。
  Money get total => unitPrice * qty - discount;

  CheckoutLine withQty(num value) {
    return CheckoutLine(
      lineId: lineId,
      productId: productId,
      stockUnitId: stockUnitId,
      sku: sku,
      name: name,
      qty: value,
      unitPrice: unitPrice,
      discount: discount,
      originalPrice: originalPrice,
      priceOverriddenBy: priceOverriddenBy,
    );
  }

  CheckoutLine withPrice({
    required Money newPrice,
    required String authorizedBy,
  }) {
    return CheckoutLine(
      lineId: lineId,
      productId: productId,
      stockUnitId: stockUnitId,
      sku: sku,
      name: name,
      qty: qty,
      unitPrice: newPrice,
      discount: discount,
      originalPrice: originalPrice ?? unitPrice,
      priceOverriddenBy: authorizedBy,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    if (lineId != null) 'line_id': lineId,
    'product_id': productId,
    if (stockUnitId.isNotEmpty) 'stock_unit_id': stockUnitId,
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

  num get totalQty => lines.fold<num>(0, (sum, line) => sum + line.qty);

  bool get isEmpty => lines.isEmpty;

  CheckoutLine? lineFor(String productId) {
    for (final line in lines) {
      if (line.productId == productId) {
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
