import '../event.dart';
import '../hlc.dart';
import '../money.dart';
import 'projection_support.dart';

/// 商品目录中的当前记录。
///
/// 商品资料按字段级 LWW 合并：每个字段记录最后写入它的 HLC，较新的写入获胜。
final class ProductRecord {
  ProductRecord._({
    required this.productId,
    required String sku,
    required String name,
    required String category,
    required String unit,
    required Money currentPrice,
    required this.active,
    required String createdEventId,
    required DateTime createdAt,
    required bool hasCreation,
    required Map<String, Hlc> fieldVersions,
    required Hlc? priceVersion,
    required Hlc? lastHlc,
  }) : _sku = sku,
       _name = name,
       _category = category,
       _unit = unit,
       _currentPrice = currentPrice,
       _createdEventId = createdEventId,
       _createdAt = createdAt,
       _hasCreation = hasCreation,
       _fieldVersions = Map<String, Hlc>.from(fieldVersions),
       _priceVersion = priceVersion,
       _lastHlc = lastHlc;

  final String productId;
  DateTime _createdAt;

  String _sku;
  String _name;
  String _category;
  String _unit;
  Money _currentPrice;
  bool active;
  String _createdEventId;
  bool _hasCreation;
  final Map<String, Hlc> _fieldVersions;
  Hlc? _priceVersion;
  Hlc? _lastHlc;

  String get sku => _sku;
  String get name => _name;
  String get category => _category;
  String get unit => _unit;
  Money get currentPrice => _currentPrice;
  String get createdEventId => _createdEventId;
  DateTime get createdAt => _createdAt;
  bool get hasCreation => _hasCreation;
  Hlc? get priceVersion => _priceVersion;
  Hlc? get lastHlc => _lastHlc;

  Map<String, Object?> toJson() => <String, Object?>{
    'product_id': productId,
    'sku': _sku,
    'name': _name,
    'category': _category,
    'unit': _unit,
    'current_price': _currentPrice.toYuan(),
    'current_price_cents': _currentPrice.cents,
    'active': active,
    'created_event_id': _createdEventId,
    'created_at': createdAt.toUtc().toIso8601String(),
    'has_creation': _hasCreation,
    'field_versions': <String, Object?>{
      for (final entry in _fieldVersions.entries)
        entry.key: entry.value.toJson(),
    },
    'price_version': _priceVersion?.toJson(),
    'last_hlc': _lastHlc?.toJson(),
  };

  factory ProductRecord.fromJson(Map<String, Object?> json) {
    final fieldVersionsJson = json['field_versions'];
    final fieldVersions = <String, Hlc>{};
    if (fieldVersionsJson is Map) {
      for (final entry in fieldVersionsJson.entries) {
        final value = entry.value;
        if (value is Map) {
          fieldVersions[entry.key.toString()] = Hlc.fromJson(
            Map<String, Object?>.from(value),
          );
        }
      }
    }
    final priceVersionJson = json['price_version'];
    final lastHlcJson = json['last_hlc'];
    return ProductRecord._(
      productId: projectionString(json, 'product_id'),
      sku: projectionString(json, 'sku'),
      name: projectionString(json, 'name'),
      category: projectionString(json, 'category'),
      unit: projectionString(json, 'unit'),
      currentPrice: projectionMoney(json, 'current_price'),
      active: json['active'] == true,
      createdEventId: projectionString(json, 'created_event_id'),
      createdAt: DateTime.parse(projectionString(json, 'created_at')).toUtc(),
      hasCreation: json['has_creation'] == true,
      fieldVersions: fieldVersions,
      priceVersion: priceVersionJson is Map
          ? Hlc.fromJson(Map<String, Object?>.from(priceVersionJson))
          : null,
      lastHlc: lastHlcJson is Map
          ? Hlc.fromJson(Map<String, Object?>.from(lastHlcJson))
          : null,
    );
  }

  void _setField(String field, String value, Hlc hlc) {
    final existing = _fieldVersions[field];
    if (existing != null && hlc.compareTo(existing) <= 0) {
      return;
    }
    switch (field) {
      case 'sku':
        _sku = value;
      case 'name':
        _name = value;
      case 'category':
        _category = value;
      case 'unit':
        _unit = value;
    }
    _fieldVersions[field] = hlc;
  }

  void _setActive(bool value, Hlc hlc) {
    final existing = _fieldVersions['active'];
    if (existing != null && hlc.compareTo(existing) <= 0) {
      return;
    }
    active = value;
    _fieldVersions['active'] = hlc;
  }

  void _setPrice(Money value, Hlc hlc) {
    final existing = _priceVersion;
    if (existing != null && hlc.compareTo(existing) <= 0) {
      return;
    }
    _currentPrice = value;
    _priceVersion = hlc;
  }

  void _markCreated(String eventId, DateTime at) {
    if (_hasCreation) {
      return;
    }
    _hasCreation = true;
    _createdEventId = eventId;
    _createdAt = at;
  }

  void _observe(Hlc hlc) {
    final current = _lastHlc;
    if (current == null || hlc.compareTo(current) > 0) {
      _lastHlc = hlc;
    }
  }
}

/// 一次价格变更的历史记录。
final class PriceChangeRecord {
  const PriceChangeRecord({
    required this.productId,
    required this.oldPrice,
    required this.newPrice,
    required this.effectiveAt,
    required this.operatorId,
    required this.eventId,
    required this.hlc,
    required this.occurredAt,
  });

  final String productId;
  final Money oldPrice;
  final Money newPrice;
  final String effectiveAt;
  final String operatorId;
  final String eventId;
  final Hlc hlc;
  final DateTime occurredAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'product_id': productId,
    'old_price': oldPrice.toYuan(),
    'old_price_cents': oldPrice.cents,
    'new_price': newPrice.toYuan(),
    'new_price_cents': newPrice.cents,
    'effective_at': effectiveAt,
    'operator_id': operatorId,
    'event_id': eventId,
    'hlc': hlc.toJson(),
    'occurred_at': occurredAt.toUtc().toIso8601String(),
  };

  factory PriceChangeRecord.fromJson(Map<String, Object?> json) {
    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('price history hlc must be a map');
    }
    return PriceChangeRecord(
      productId: projectionString(json, 'product_id'),
      oldPrice: projectionMoney(json, 'old_price'),
      newPrice: projectionMoney(json, 'new_price'),
      effectiveAt: projectionString(json, 'effective_at'),
      operatorId: projectionString(json, 'operator_id'),
      eventId: projectionString(json, 'event_id'),
      hlc: Hlc.fromJson(Map<String, Object?>.from(hlcJson)),
      occurredAt: DateTime.parse(projectionString(json, 'occurred_at')).toUtc(),
    );
  }
}

/// 一次商品资料变更的审计记录。
final class ProductUpdateRecord {
  const ProductUpdateRecord({
    required this.productId,
    required this.changedFields,
    required this.oldValues,
    required this.newValues,
    required this.eventId,
    required this.hlc,
    required this.occurredAt,
  });

  final String productId;
  final List<Object?> changedFields;
  final Map<String, Object?> oldValues;
  final Map<String, Object?> newValues;
  final String eventId;
  final Hlc hlc;
  final DateTime occurredAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'product_id': productId,
    'changed_fields': changedFields,
    'old_values': oldValues,
    'new_values': newValues,
    'event_id': eventId,
    'hlc': hlc.toJson(),
    'occurred_at': occurredAt.toUtc().toIso8601String(),
  };

  factory ProductUpdateRecord.fromJson(Map<String, Object?> json) {
    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('product update hlc must be a map');
    }
    final oldValuesJson = json['old_values'];
    final newValuesJson = json['new_values'];
    return ProductUpdateRecord(
      productId: projectionString(json, 'product_id'),
      changedFields: projectionList(json, 'changed_fields'),
      oldValues: oldValuesJson is Map
          ? Map<String, Object?>.from(oldValuesJson)
          : const <String, Object?>{},
      newValues: newValuesJson is Map
          ? Map<String, Object?>.from(newValuesJson)
          : const <String, Object?>{},
      eventId: projectionString(json, 'event_id'),
      hlc: Hlc.fromJson(Map<String, Object?>.from(hlcJson)),
      occurredAt: DateTime.parse(projectionString(json, 'occurred_at')).toUtc(),
    );
  }
}

/// 商品与价格历史投影。
///
/// `product.created` 建立商品，`product.updated` 按字段级 LWW 合并并保留
/// 审计历史，`price.changed` 更新当前价并追加价格历史。价格和资料的历史
/// 永远保留，当前值只是历史的最新投影。
final class ProductProjection {
  ProductProjection();

  final Map<String, ProductRecord> _products = <String, ProductRecord>{};
  final Map<String, List<PriceChangeRecord>> _priceHistory =
      <String, List<PriceChangeRecord>>{};
  final Map<String, List<ProductUpdateRecord>> _updateHistory =
      <String, List<ProductUpdateRecord>>{};

  Map<String, ProductRecord> get products =>
      Map<String, ProductRecord>.unmodifiable(_products);

  ProductRecord? product(String productId) => _products[productId];

  List<PriceChangeRecord> priceHistory(String productId) =>
      List<PriceChangeRecord>.unmodifiable(
        _priceHistory[productId] ?? const <PriceChangeRecord>[],
      );

  List<ProductUpdateRecord> updateHistory(String productId) =>
      List<ProductUpdateRecord>.unmodifiable(
        _updateHistory[productId] ?? const <ProductUpdateRecord>[],
      );

  /// 全部价格变更，按应用顺序（HLC 升序）排列，HLC 相同按 eventId 决胜。
  List<PriceChangeRecord> get allPriceChanges {
    final changes = <PriceChangeRecord>[
      for (final list in _priceHistory.values) ...list,
    ];
    changes.sort((a, b) {
      final byHlc = a.hlc.compareTo(b.hlc);
      return byHlc != 0 ? byHlc : a.eventId.compareTo(b.eventId);
    });
    return List<PriceChangeRecord>.unmodifiable(changes);
  }

  /// 全部商品资料变更，按应用顺序（HLC 升序）排列，HLC 相同按 eventId 决胜。
  List<ProductUpdateRecord> get allProductUpdates {
    final updates = <ProductUpdateRecord>[
      for (final list in _updateHistory.values) ...list,
    ];
    updates.sort((a, b) {
      final byHlc = a.hlc.compareTo(b.hlc);
      return byHlc != 0 ? byHlc : a.eventId.compareTo(b.eventId);
    });
    return List<ProductUpdateRecord>.unmodifiable(updates);
  }

  void apply(DomainEvent event) {
    switch (event.type) {
      case 'product.created':
        _applyCreated(event);
      case 'price.changed':
        _applyPriceChanged(event);
      case 'product.updated':
        _applyUpdated(event);
    }
  }

  ProductRecord _ensureRecord(String productId, DomainEvent event) {
    return _products.putIfAbsent(
      productId,
      () => ProductRecord._(
        productId: productId,
        sku: '',
        name: '',
        category: '',
        unit: '',
        currentPrice: Money.zero,
        active: true,
        createdEventId: '',
        createdAt: event.occurredAt,
        hasCreation: false,
        fieldVersions: const <String, Hlc>{},
        priceVersion: null,
        lastHlc: null,
      ),
    );
  }

  void _applyCreated(DomainEvent event) {
    final payload = event.payload;
    final productId = projectionString(payload, 'product_id');
    final record = _ensureRecord(productId, event);
    record._markCreated(event.eventId, event.occurredAt);
    record._setField('sku', projectionString(payload, 'sku'), event.hlc);
    record._setField('name', projectionString(payload, 'name'), event.hlc);
    record._setField(
      'category',
      projectionString(payload, 'category'),
      event.hlc,
    );
    record._setField('unit', projectionString(payload, 'unit'), event.hlc);
    record._setPrice(projectionMoney(payload, 'initial_price'), event.hlc);
    record._observe(event.hlc);
  }

  void _applyPriceChanged(DomainEvent event) {
    final payload = event.payload;
    final productId = projectionString(payload, 'product_id');
    final change = PriceChangeRecord(
      productId: productId,
      oldPrice: projectionMoney(payload, 'old_price'),
      newPrice: projectionMoney(payload, 'new_price'),
      effectiveAt: projectionString(payload, 'effective_at'),
      operatorId: projectionString(payload, 'operator_id'),
      eventId: event.eventId,
      hlc: event.hlc,
      occurredAt: event.occurredAt,
    );
    _priceHistory
        .putIfAbsent(productId, () => <PriceChangeRecord>[])
        .add(change);
    final record = _ensureRecord(productId, event);
    record._setPrice(change.newPrice, event.hlc);
    record._observe(event.hlc);
  }

  void _applyUpdated(DomainEvent event) {
    final payload = event.payload;
    final productId = projectionString(payload, 'product_id');
    final changedFields = projectionList(payload, 'changed_fields');
    final oldValues = projectionMap(payload, 'old_values');
    final newValues = <String, Object?>{};
    final rawNewValues = payload['new_values'];
    if (rawNewValues is Map) {
      newValues.addAll(Map<String, Object?>.from(rawNewValues));
    }
    for (final entry in changedFields) {
      if (entry is Map) {
        final map = Map<String, Object?>.from(entry);
        if (map.length == 1) {
          newValues.putIfAbsent(map.keys.first, () => map.values.first);
        } else {
          final field = map['field'];
          final value = map.containsKey('value')
              ? map['value']
              : map['new_value'];
          if (field is String) {
            newValues[field] = value;
          }
        }
      }
    }
    final update = ProductUpdateRecord(
      productId: productId,
      changedFields: changedFields,
      oldValues: oldValues,
      newValues: newValues,
      eventId: event.eventId,
      hlc: event.hlc,
      occurredAt: event.occurredAt,
    );
    _updateHistory
        .putIfAbsent(productId, () => <ProductUpdateRecord>[])
        .add(update);
    final record = _ensureRecord(productId, event);
    for (final entry in newValues.entries) {
      final value = entry.value;
      if (value is String && _isStringField(entry.key)) {
        record._setField(entry.key, value, event.hlc);
      } else if (entry.key == 'active' && value is bool) {
        record._setActive(value, event.hlc);
      }
    }
    record._observe(event.hlc);
  }

  static bool _isStringField(String field) {
    return field == 'sku' ||
        field == 'name' ||
        field == 'category' ||
        field == 'unit';
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'products': <Object?>[
      for (final record in _products.values) record.toJson(),
    ],
    'price_history': <Object?>[
      for (final list in _priceHistory.values)
        for (final record in list) record.toJson(),
    ],
    'product_updates': <Object?>[
      for (final list in _updateHistory.values)
        for (final record in list) record.toJson(),
    ],
  };

  factory ProductProjection.fromJson(Map<String, Object?> json) {
    final projection = ProductProjection();
    final productsJson = json['products'];
    if (productsJson is List) {
      for (final raw in productsJson) {
        if (raw is! Map) {
          continue;
        }
        final record = ProductRecord.fromJson(Map<String, Object?>.from(raw));
        projection._products[record.productId] = record;
      }
    }
    final priceHistoryJson = json['price_history'];
    if (priceHistoryJson is List) {
      for (final raw in priceHistoryJson) {
        if (raw is! Map) {
          continue;
        }
        final record = PriceChangeRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        projection._priceHistory
            .putIfAbsent(record.productId, () => <PriceChangeRecord>[])
            .add(record);
      }
    }
    final updatesJson = json['product_updates'];
    if (updatesJson is List) {
      for (final raw in updatesJson) {
        if (raw is! Map) {
          continue;
        }
        final record = ProductUpdateRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        projection._updateHistory
            .putIfAbsent(record.productId, () => <ProductUpdateRecord>[])
            .add(record);
      }
    }
    return projection;
  }
}
