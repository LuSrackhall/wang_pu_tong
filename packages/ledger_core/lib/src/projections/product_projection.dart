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

/// 包装形态投影记录（货品的一个可售包装形态）。
final class PackagingFormRecord {
  PackagingFormRecord._({
    required this.formId,
    required String productId,
    required String name,
    required bool active,
    required int priceCents,
    required Hlc? priceVersion,
    required String createdEventId,
    required DateTime createdAt,
    required bool hasCreation,
    required Map<String, Hlc> fieldVersions,
    required Map<String, String> fieldEventIds,
    required Hlc? lastHlc,
  }) : _productId = productId,
       _name = name,
       _active = active,
       _priceCents = priceCents,
       _priceVersion = priceVersion,
       _createdEventId = createdEventId,
       _createdAt = createdAt,
       _hasCreation = hasCreation,
       _fieldVersions = Map<String, Hlc>.from(fieldVersions),
       _fieldEventIds = Map<String, String>.from(fieldEventIds),
       _lastHlc = lastHlc;

  final String formId;
  String _productId;
  String _name;
  bool _active;
  int _priceCents;
  Hlc? _priceVersion;
  String _createdEventId;
  DateTime _createdAt;
  bool _hasCreation;
  final Map<String, Hlc> _fieldVersions;
  final Map<String, String> _fieldEventIds;
  Hlc? _lastHlc;

  String get productId => _productId;
  String get name => _name;
  bool get active => _active;
  int get priceCents => _priceCents;
  Money get price => Money.cents(_priceCents);
  Hlc? get priceVersion => _priceVersion;
  String get createdEventId => _createdEventId;
  DateTime get createdAt => _createdAt;
  bool get hasCreation => _hasCreation;
  Map<String, Hlc> get fieldVersions =>
      Map<String, Hlc>.unmodifiable(_fieldVersions);
  Hlc? get lastHlc => _lastHlc;

  Map<String, Object?> toJson() => <String, Object?>{
    'form_id': formId,
    'product_id': _productId,
    'name': _name,
    'active': _active,
    'price_cents': _priceCents,
    'price_version': _priceVersion?.toJson(),
    'created_event_id': _createdEventId,
    'created_at': _createdAt.toUtc().toIso8601String(),
    'has_creation': _hasCreation,
    'field_versions': <String, Object?>{
      for (final entry in _fieldVersions.entries)
        entry.key: entry.value.toJson(),
    },
    'field_event_ids': <String, Object?>{
      for (final entry in _fieldEventIds.entries) entry.key: entry.value,
    },
    'last_hlc': _lastHlc?.toJson(),
  };

  factory PackagingFormRecord.fromJson(Map<String, Object?> json) {
    final priceVersionJson = json['price_version'];
    final lastHlcJson = json['last_hlc'];
    return PackagingFormRecord._(
      formId: projectionString(json, 'form_id'),
      productId: projectionString(json, 'product_id'),
      name: projectionString(json, 'name'),
      active: json['active'] == true,
      priceCents: (json['price_cents'] as num?)?.toInt() ?? 0,
      priceVersion: priceVersionJson is Map
          ? Hlc.fromJson(Map<String, Object?>.from(priceVersionJson))
          : null,
      createdEventId: projectionString(json, 'created_event_id'),
      createdAt: DateTime.parse(projectionString(json, 'created_at')).toUtc(),
      hasCreation: json['has_creation'] == true,
      fieldVersions: _decodeFieldVersions(json['field_versions']),
      fieldEventIds: _decodeFieldEventIds(json['field_event_ids']),
      lastHlc: lastHlcJson is Map
          ? Hlc.fromJson(Map<String, Object?>.from(lastHlcJson))
          : null,
    );
  }

  bool _wins(String field, Hlc hlc, String eventId) {
    final existing = _fieldVersions[field];
    if (existing != null) {
      final byHlc = hlc.compareTo(existing);
      if (byHlc < 0) return false;
      if (byHlc == 0) {
        final existingEventId = _fieldEventIds[field] ?? '';
        if (eventId.compareTo(existingEventId) <= 0) return false;
      }
    }
    _fieldVersions[field] = hlc;
    _fieldEventIds[field] = eventId;
    return true;
  }

  void _setName(String value, Hlc hlc, String eventId) {
    if (_wins('name', hlc, eventId)) _name = value;
  }

  void _setProductId(String value, Hlc hlc, String eventId) {
    if (_wins('product_id', hlc, eventId)) _productId = value;
  }

  void _setActive(bool value, Hlc hlc, String eventId) {
    if (_wins('active', hlc, eventId)) _active = value;
  }

  void _setPrice(int cents, Hlc hlc) {
    final existing = _priceVersion;
    if (existing != null && hlc.compareTo(existing) <= 0) {
      return;
    }
    _priceCents = cents;
    _priceVersion = hlc;
  }

  void _markCreated(String eventId, DateTime at) {
    if (_hasCreation) return;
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

/// 包装层级边投影记录（parent_form_id → child_form_id，1 个 parent = qty 个 child）。
final class PackagingEdgeRecord {
  PackagingEdgeRecord._({
    required this.edgeId,
    required String parentFormId,
    required String childFormId,
    required int qty,
    required bool removed,
    required String createdEventId,
    required DateTime createdAt,
    required bool hasCreation,
    required Map<String, Hlc> fieldVersions,
    required Map<String, String> fieldEventIds,
    required Hlc? lastHlc,
  }) : _parentFormId = parentFormId,
       _childFormId = childFormId,
       _qty = qty,
       _removed = removed,
       _createdEventId = createdEventId,
       _createdAt = createdAt,
       _hasCreation = hasCreation,
       _fieldVersions = Map<String, Hlc>.from(fieldVersions),
       _fieldEventIds = Map<String, String>.from(fieldEventIds),
       _lastHlc = lastHlc;

  final String edgeId;
  String _parentFormId;
  String _childFormId;
  int _qty;
  bool _removed;
  String _createdEventId;
  DateTime _createdAt;
  bool _hasCreation;
  final Map<String, Hlc> _fieldVersions;
  final Map<String, String> _fieldEventIds;
  Hlc? _lastHlc;

  String get parentFormId => _parentFormId;
  String get childFormId => _childFormId;
  int get qty => _qty;
  bool get removed => _removed;
  String get createdEventId => _createdEventId;
  DateTime get createdAt => _createdAt;
  bool get hasCreation => _hasCreation;
  Map<String, Hlc> get fieldVersions =>
      Map<String, Hlc>.unmodifiable(_fieldVersions);
  Hlc? get lastHlc => _lastHlc;

  Map<String, Object?> toJson() => <String, Object?>{
    'edge_id': edgeId,
    'parent_form_id': _parentFormId,
    'child_form_id': _childFormId,
    'qty': _qty,
    'removed': _removed,
    'created_event_id': _createdEventId,
    'created_at': _createdAt.toUtc().toIso8601String(),
    'has_creation': _hasCreation,
    'field_versions': <String, Object?>{
      for (final entry in _fieldVersions.entries)
        entry.key: entry.value.toJson(),
    },
    'field_event_ids': <String, Object?>{
      for (final entry in _fieldEventIds.entries) entry.key: entry.value,
    },
    'last_hlc': _lastHlc?.toJson(),
  };

  factory PackagingEdgeRecord.fromJson(Map<String, Object?> json) {
    final lastHlcJson = json['last_hlc'];
    return PackagingEdgeRecord._(
      edgeId: projectionString(json, 'edge_id'),
      parentFormId: projectionString(json, 'parent_form_id'),
      childFormId: projectionString(json, 'child_form_id'),
      qty: (json['qty'] as num?)?.toInt() ?? 0,
      removed: json['removed'] == true,
      createdEventId: projectionString(json, 'created_event_id'),
      createdAt: DateTime.parse(projectionString(json, 'created_at')).toUtc(),
      hasCreation: json['has_creation'] == true,
      fieldVersions: _decodeFieldVersions(json['field_versions']),
      fieldEventIds: _decodeFieldEventIds(json['field_event_ids']),
      lastHlc: lastHlcJson is Map
          ? Hlc.fromJson(Map<String, Object?>.from(lastHlcJson))
          : null,
    );
  }

  bool _wins(String field, Hlc hlc, String eventId) {
    final existing = _fieldVersions[field];
    if (existing != null) {
      final byHlc = hlc.compareTo(existing);
      if (byHlc < 0) return false;
      if (byHlc == 0) {
        final existingEventId = _fieldEventIds[field] ?? '';
        if (eventId.compareTo(existingEventId) <= 0) return false;
      }
    }
    _fieldVersions[field] = hlc;
    _fieldEventIds[field] = eventId;
    return true;
  }

  void _setEndpoints(
    String parentFormId,
    String childFormId,
    Hlc hlc,
    String eventId,
  ) {
    if (_wins('parent_form_id', hlc, eventId)) _parentFormId = parentFormId;
    if (_wins('child_form_id', hlc, eventId)) _childFormId = childFormId;
  }

  void _setQty(int value, Hlc hlc, String eventId) {
    if (_wins('qty', hlc, eventId)) _qty = value;
  }

  void _setRemoved(bool value, Hlc hlc, String eventId) {
    if (_wins('removed', hlc, eventId)) _removed = value;
  }

  void _markCreated(String eventId, DateTime at) {
    if (_hasCreation) return;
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

/// 条码绑定投影记录（barcode → form_id）。
final class BarcodeBindingRecord {
  BarcodeBindingRecord._({
    required this.bindingId,
    required String barcode,
    required String formId,
    required bool removed,
    required String createdEventId,
    required DateTime createdAt,
    required bool hasCreation,
    required Map<String, Hlc> fieldVersions,
    required Map<String, String> fieldEventIds,
    required Hlc? lastHlc,
  }) : _barcode = barcode,
       _formId = formId,
       _removed = removed,
       _createdEventId = createdEventId,
       _createdAt = createdAt,
       _hasCreation = hasCreation,
       _fieldVersions = Map<String, Hlc>.from(fieldVersions),
       _fieldEventIds = Map<String, String>.from(fieldEventIds),
       _lastHlc = lastHlc;

  final String bindingId;
  String _barcode;
  String _formId;
  bool _removed;
  String _createdEventId;
  DateTime _createdAt;
  bool _hasCreation;
  final Map<String, Hlc> _fieldVersions;
  final Map<String, String> _fieldEventIds;
  Hlc? _lastHlc;

  String get barcode => _barcode;
  String get formId => _formId;
  bool get removed => _removed;
  String get createdEventId => _createdEventId;
  DateTime get createdAt => _createdAt;
  bool get hasCreation => _hasCreation;
  Map<String, Hlc> get fieldVersions =>
      Map<String, Hlc>.unmodifiable(_fieldVersions);
  Hlc? get lastHlc => _lastHlc;

  Map<String, Object?> toJson() => <String, Object?>{
    'binding_id': bindingId,
    'barcode': _barcode,
    'form_id': _formId,
    'removed': _removed,
    'created_event_id': _createdEventId,
    'created_at': _createdAt.toUtc().toIso8601String(),
    'has_creation': _hasCreation,
    'field_versions': <String, Object?>{
      for (final entry in _fieldVersions.entries)
        entry.key: entry.value.toJson(),
    },
    'field_event_ids': <String, Object?>{
      for (final entry in _fieldEventIds.entries) entry.key: entry.value,
    },
    'last_hlc': _lastHlc?.toJson(),
  };

  factory BarcodeBindingRecord.fromJson(Map<String, Object?> json) {
    final lastHlcJson = json['last_hlc'];
    return BarcodeBindingRecord._(
      bindingId: projectionString(json, 'binding_id'),
      barcode: projectionString(json, 'barcode'),
      formId: projectionString(json, 'form_id'),
      removed: json['removed'] == true,
      createdEventId: projectionString(json, 'created_event_id'),
      createdAt: DateTime.parse(projectionString(json, 'created_at')).toUtc(),
      hasCreation: json['has_creation'] == true,
      fieldVersions: _decodeFieldVersions(json['field_versions']),
      fieldEventIds: _decodeFieldEventIds(json['field_event_ids']),
      lastHlc: lastHlcJson is Map
          ? Hlc.fromJson(Map<String, Object?>.from(lastHlcJson))
          : null,
    );
  }

  bool _wins(String field, Hlc hlc, String eventId) {
    final existing = _fieldVersions[field];
    if (existing != null) {
      final byHlc = hlc.compareTo(existing);
      if (byHlc < 0) return false;
      if (byHlc == 0) {
        final existingEventId = _fieldEventIds[field] ?? '';
        if (eventId.compareTo(existingEventId) <= 0) return false;
      }
    }
    _fieldVersions[field] = hlc;
    _fieldEventIds[field] = eventId;
    return true;
  }

  void _setBarcode(String value, Hlc hlc, String eventId) {
    if (_wins('barcode', hlc, eventId)) _barcode = value;
  }

  void _setFormId(String value, Hlc hlc, String eventId) {
    if (_wins('form_id', hlc, eventId)) _formId = value;
  }

  void _setRemoved(bool value, Hlc hlc, String eventId) {
    if (_wins('removed', hlc, eventId)) _removed = value;
  }

  void _markCreated(String eventId, DateTime at) {
    if (_hasCreation) return;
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

/// 包装结构完整性问题（显式暴露，不静默选）。
final class PackagingIntegrityIssue {
  const PackagingIntegrityIssue({
    required this.kind,
    required this.entityIds,
    required this.message,
    this.productId,
  });

  final String kind;
  final List<String> entityIds;
  final String message;
  final String? productId;

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind,
    'entity_ids': entityIds,
    'message': message,
    if (productId != null) 'product_id': productId,
  };

  factory PackagingIntegrityIssue.fromJson(Map<String, Object?> json) {
    final rawIds = json['entity_ids'];
    return PackagingIntegrityIssue(
      kind: projectionString(json, 'kind'),
      entityIds: rawIds is List
          ? rawIds.map((value) => value.toString()).toList(growable: false)
          : const <String>[],
      message: json['message'] is String ? json['message'] as String : '',
      productId: json['product_id'] is String
          ? json['product_id'] as String
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PackagingIntegrityIssue &&
      other.kind == kind &&
      other.message == message &&
      other.productId == productId &&
      _sameList(other.entityIds, entityIds);

  @override
  int get hashCode =>
      Object.hash(kind, message, productId, entityIds.join(','));
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 混合展示的一格：某包装形态取整后的件数。
final class PackagingQtyBreakdown {
  const PackagingQtyBreakdown({
    required this.formId,
    required this.name,
    required this.qty,
  });

  final String formId;
  final String name;
  final int qty;
}

Map<String, Hlc> _decodeFieldVersions(Object? raw) {
  final fieldVersions = <String, Hlc>{};
  if (raw is Map) {
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is Map) {
        fieldVersions[entry.key.toString()] = Hlc.fromJson(
          Map<String, Object?>.from(value),
        );
      }
    }
  }
  return fieldVersions;
}

Map<String, String> _decodeFieldEventIds(Object? raw) {
  final fieldEventIds = <String, String>{};
  if (raw is Map) {
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is String) {
        fieldEventIds[entry.key.toString()] = value;
      }
    }
  }
  return fieldEventIds;
}

/// 一次价格变更的历史记录。
final class PriceChangeRecord {
  const PriceChangeRecord({
    required this.productId,
    this.formId,
    required this.oldPrice,
    required this.newPrice,
    required this.effectiveAt,
    required this.operatorId,
    required this.eventId,
    required this.hlc,
    required this.occurredAt,
  });

  final String productId;

  /// 价格变更所属的包装形态；旧事件无 form_id 时为 null（归旧单形态）。
  final String? formId;

  final Money oldPrice;
  final Money newPrice;
  final String effectiveAt;
  final String operatorId;
  final String eventId;
  final Hlc hlc;
  final DateTime occurredAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'product_id': productId,
    if (formId != null) 'form_id': formId,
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
      formId: json['form_id'] is String ? json['form_id'] as String : null,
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
  final Map<String, PackagingFormRecord> _forms =
      <String, PackagingFormRecord>{};
  final Map<String, PackagingEdgeRecord> _edges =
      <String, PackagingEdgeRecord>{};
  final Map<String, BarcodeBindingRecord> _bindings =
      <String, BarcodeBindingRecord>{};
  List<PackagingIntegrityIssue> _integrityIssues = <PackagingIntegrityIssue>[];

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

  Map<String, PackagingFormRecord> get packagingForms =>
      Map<String, PackagingFormRecord>.unmodifiable(_forms);

  Map<String, PackagingFormRecord> get forms => packagingForms;

  Map<String, PackagingEdgeRecord> get packagingEdges =>
      Map<String, PackagingEdgeRecord>.unmodifiable(_edges);

  Map<String, PackagingEdgeRecord> get edges => packagingEdges;

  Map<String, BarcodeBindingRecord> get barcodeBindings =>
      Map<String, BarcodeBindingRecord>.unmodifiable(_bindings);

  Map<String, BarcodeBindingRecord> get bindings => barcodeBindings;

  List<PackagingIntegrityIssue> get integrityIssues =>
      List<PackagingIntegrityIssue>.unmodifiable(_integrityIssues);

  static String legacyFormIdFor(String productId) => 'legacy:form:$productId';

  static String legacyBindingIdFor(String productId) =>
      'legacy:binding:$productId';

  bool _hasExplicitForms(String productId) =>
      _forms.values.any((form) => form.productId == productId);

  PackagingFormRecord _legacyFormFor(ProductRecord product) {
    final unit = product.unit.trim();
    return PackagingFormRecord._(
      formId: legacyFormIdFor(product.productId),
      productId: product.productId,
      name: unit.isEmpty ? '件' : unit,
      active: product.active,
      priceCents: product.currentPrice.cents,
      priceVersion: product.priceVersion,
      createdEventId: product.createdEventId,
      createdAt: product.createdAt,
      hasCreation: product.hasCreation,
      fieldVersions: const <String, Hlc>{},
      fieldEventIds: const <String, String>{},
      lastHlc: product.lastHlc,
    );
  }

  BarcodeBindingRecord _legacyBindingFor(ProductRecord product) {
    return BarcodeBindingRecord._(
      bindingId: legacyBindingIdFor(product.productId),
      barcode: product.sku,
      formId: legacyFormIdFor(product.productId),
      removed: false,
      createdEventId: product.createdEventId,
      createdAt: product.createdAt,
      hasCreation: product.hasCreation,
      fieldVersions: const <String, Hlc>{},
      fieldEventIds: const <String, String>{},
      lastHlc: product.lastHlc,
    );
  }

  /// 某货品的全部包装形态；旧数据（无 packaging.form.created）合成旧单形态。
  List<PackagingFormRecord> formsForProduct(String productId) {
    final explicit =
        _forms.values.where((form) => form.productId == productId).toList()
          ..sort((a, b) => a.formId.compareTo(b.formId));
    if (explicit.isNotEmpty) {
      return List<PackagingFormRecord>.unmodifiable(explicit);
    }
    final product = _products[productId];
    if (product != null) {
      return List<PackagingFormRecord>.unmodifiable([_legacyFormFor(product)]);
    }
    return const <PackagingFormRecord>[];
  }

  PackagingFormRecord? form(String formId) {
    final explicit = _forms[formId];
    if (explicit != null) {
      return explicit;
    }
    const prefix = 'legacy:form:';
    if (formId.startsWith(prefix)) {
      final productId = formId.substring(prefix.length);
      final product = _products[productId];
      if (product != null && !_hasExplicitForms(productId)) {
        return _legacyFormFor(product);
      }
    }
    return null;
  }

  List<PackagingEdgeRecord> edgesForProduct(String productId) {
    final formIds = _forms.values
        .where((form) => form.productId == productId)
        .map((form) => form.formId)
        .toSet();
    final edges =
        _edges.values
            .where(
              (edge) =>
                  formIds.contains(edge.parentFormId) ||
                  formIds.contains(edge.childFormId),
            )
            .toList()
          ..sort((a, b) => a.edgeId.compareTo(b.edgeId));
    return List<PackagingEdgeRecord>.unmodifiable(edges);
  }

  /// 某形态的直接子形态（按未 removed 的边）。
  List<PackagingFormRecord> childrenOf(String formId) {
    final edges = outgoingEdgesOf(formId);
    final children = <PackagingFormRecord>[];
    for (final edge in edges) {
      final child = _forms[edge.childFormId];
      if (child != null) {
        children.add(child);
      }
    }
    return List<PackagingFormRecord>.unmodifiable(children);
  }

  List<PackagingEdgeRecord> outgoingEdgesOf(String formId) {
    final edges =
        _edges.values
            .where((edge) => !edge.removed && edge.parentFormId == formId)
            .toList()
          ..sort((a, b) => a.edgeId.compareTo(b.edgeId));
    return List<PackagingEdgeRecord>.unmodifiable(edges);
  }

  /// 根 → 该形态的形态名数组（如 [条, 盒, 支]）。
  List<String> pathOf(String formId) {
    final start = form(formId);
    if (start == null) {
      return const <String>[];
    }
    final names = <String>[start.name];
    var current = formId;
    final seen = <String>{current};
    while (true) {
      final incoming =
          _edges.values
              .where((edge) => !edge.removed && edge.childFormId == current)
              .toList()
            ..sort((a, b) => a.edgeId.compareTo(b.edgeId));
      if (incoming.isEmpty) {
        break;
      }
      final parentId = incoming.first.parentFormId;
      if (!seen.add(parentId)) {
        break;
      }
      final parent = _forms[parentId];
      if (parent == null) {
        break;
      }
      names.insert(0, parent.name);
      current = parentId;
    }
    return List<String>.unmodifiable(names);
  }

  /// 1 个该形态等于多少个叶件；结构有阻断级 issue 时返回 null。
  int? leafQtyOf(String formId) {
    final record = form(formId);
    if (record == null) {
      return null;
    }
    if (_hasBlockingIssue(record.productId)) {
      return null;
    }
    return _leafQtyFrom(formId, <String>{});
  }

  int? _leafQtyFrom(String formId, Set<String> seen) {
    if (!seen.add(formId)) {
      return null;
    }
    final childEdges =
        _edges.values
            .where((edge) => !edge.removed && edge.parentFormId == formId)
            .toList()
          ..sort((a, b) => a.edgeId.compareTo(b.edgeId));
    if (childEdges.isEmpty) {
      return 1;
    }
    if (childEdges.length != 1) {
      return null;
    }
    final childQty = _leafQtyFrom(childEdges.single.childFormId, seen);
    if (childQty == null) {
      return null;
    }
    return childEdges.single.qty * childQty;
  }

  /// 把叶件数按包装树自顶向下取整分解（如 635 → 8 箱 9 排 5 瓶）。
  List<PackagingQtyBreakdown> breakdownLeafQty(String productId, num leafQty) {
    final forms = formsForProduct(productId);
    if (forms.isEmpty || _hasBlockingIssue(productId)) {
      return const <PackagingQtyBreakdown>[];
    }
    final formIds = forms.map((form) => form.formId).toSet();
    final roots = forms
        .where(
          (form) => !_edges.values.any(
            (edge) =>
                !edge.removed &&
                edge.childFormId == form.formId &&
                formIds.contains(edge.parentFormId),
          ),
        )
        .toList();
    if (roots.length != 1) {
      return const <PackagingQtyBreakdown>[];
    }
    final result = <PackagingQtyBreakdown>[];
    var remaining = leafQty;
    PackagingFormRecord? current = roots.single;
    var guard = 0;
    while (current != null && guard++ < 100) {
      final unit = leafQtyOf(current.formId);
      if (unit == null || unit <= 0) break;
      final take = (remaining / unit).floor();
      result.add(
        PackagingQtyBreakdown(
          formId: current.formId,
          name: current.name,
          qty: take,
        ),
      );
      remaining -= take * unit;
      final childEdges = outgoingEdgesOf(current.formId);
      current = childEdges.length == 1
          ? _forms[childEdges.single.childFormId]
          : null;
    }
    return List<PackagingQtyBreakdown>.unmodifiable(result);
  }

  bool _hasBlockingIssue(String productId) => _integrityIssues.any(
    (issue) =>
        issue.productId == productId &&
        issue.kind.startsWith('packaging.edge.'),
  );

  /// 按条码找候选包装形态绑定（冲突时全列，绝不静默选第一个）。
  List<BarcodeBindingRecord> barcodeCandidates(String barcode) {
    final result = <BarcodeBindingRecord>[];
    for (final binding in _bindings.values) {
      if (binding.removed || binding.barcode != barcode) {
        continue;
      }
      final form = _forms[binding.formId];
      if (form == null || !form.active) {
        continue;
      }
      final product = _products[form.productId];
      if (product != null && !product.active) {
        continue;
      }
      result.add(binding);
    }
    for (final product in _products.values) {
      if (_hasExplicitForms(product.productId)) {
        continue;
      }
      if (!product.active || product.sku != barcode) {
        continue;
      }
      result.add(_legacyBindingFor(product));
    }
    result.sort((a, b) => a.bindingId.compareTo(b.bindingId));
    return List<BarcodeBindingRecord>.unmodifiable(result);
  }

  /// 某货品的全部条码绑定（含旧单形态的合成绑定）。
  List<BarcodeBindingRecord> bindingsForProduct(String productId) {
    final formIds = _forms.values
        .where((form) => form.productId == productId)
        .map((form) => form.formId)
        .toSet();
    final explicit =
        _bindings.values
            .where((binding) => formIds.contains(binding.formId))
            .toList()
          ..sort((a, b) => a.bindingId.compareTo(b.bindingId));
    if (explicit.isNotEmpty || _hasExplicitForms(productId)) {
      return List<BarcodeBindingRecord>.unmodifiable(explicit);
    }
    final product = _products[productId];
    if (product != null) {
      return List<BarcodeBindingRecord>.unmodifiable([
        _legacyBindingFor(product),
      ]);
    }
    return const <BarcodeBindingRecord>[];
  }

  List<PackagingIntegrityIssue> integrityIssuesForProduct(String productId) {
    final formIds = _forms.values
        .where((form) => form.productId == productId)
        .map((form) => form.formId)
        .toSet();
    return List<PackagingIntegrityIssue>.unmodifiable(
      _integrityIssues.where(
        (issue) =>
            issue.productId == productId ||
            issue.entityIds.any(formIds.contains),
      ),
    );
  }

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
      case 'packaging.form.created':
        _applyFormCreated(event);
      case 'packaging.form.updated':
        _applyFormUpdated(event);
      case 'packaging.form.deactivated':
        _applyFormDeactivated(event);
      case 'packaging.edge.created':
        _applyEdgeCreated(event);
      case 'packaging.edge.updated':
        _applyEdgeUpdated(event);
      case 'packaging.edge.removed':
        _applyEdgeRemoved(event);
      case 'barcode.binding.created':
        _applyBindingCreated(event);
      case 'barcode.binding.removed':
        _applyBindingRemoved(event);
    }
    _recomputeIntegrityIssues();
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
    final rawFormId = payload['form_id'];
    final formId = rawFormId is String && rawFormId.isNotEmpty
        ? rawFormId
        : null;
    final change = PriceChangeRecord(
      productId: productId,
      formId: formId,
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
    if (formId != null) {
      final formRecord = _ensureForm(formId, event);
      if (formRecord.productId.isNotEmpty &&
          formRecord.productId != productId) {
        throw FormatException(
          'price.changed form_id $formId does not belong to product $productId',
        );
      }
      formRecord._setPrice(change.newPrice.cents, event.hlc);
      formRecord._observe(event.hlc);
    } else {
      final record = _ensureRecord(productId, event);
      record._setPrice(change.newPrice, event.hlc);
      record._observe(event.hlc);
    }
  }

  /// 某包装形态的价格历史：带 form_id 的记录；旧单形态含无 form_id 的旧记录。
  List<PriceChangeRecord> priceHistoryForForm(String formId) {
    final record = form(formId);
    if (record == null) {
      return const <PriceChangeRecord>[];
    }
    final isLegacy = formId.startsWith('legacy:form:');
    return List<PriceChangeRecord>.unmodifiable(
      (_priceHistory[record.productId] ?? const <PriceChangeRecord>[]).where(
        (change) =>
            change.formId == formId || (isLegacy && change.formId == null),
      ),
    );
  }

  List<PriceChangeRecord> formPriceHistory(String formId) =>
      priceHistoryForForm(formId);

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

  PackagingFormRecord _ensureForm(String formId, DomainEvent event) {
    return _forms.putIfAbsent(
      formId,
      () => PackagingFormRecord._(
        formId: formId,
        productId: '',
        name: '',
        active: true,
        priceCents: 0,
        priceVersion: null,
        createdEventId: '',
        createdAt: event.occurredAt,
        hasCreation: false,
        fieldVersions: const <String, Hlc>{},
        fieldEventIds: const <String, String>{},
        lastHlc: null,
      ),
    );
  }

  PackagingEdgeRecord _ensureEdge(String edgeId, DomainEvent event) {
    return _edges.putIfAbsent(
      edgeId,
      () => PackagingEdgeRecord._(
        edgeId: edgeId,
        parentFormId: '',
        childFormId: '',
        qty: 0,
        removed: false,
        createdEventId: '',
        createdAt: event.occurredAt,
        hasCreation: false,
        fieldVersions: const <String, Hlc>{},
        fieldEventIds: const <String, String>{},
        lastHlc: null,
      ),
    );
  }

  BarcodeBindingRecord _ensureBinding(String bindingId, DomainEvent event) {
    return _bindings.putIfAbsent(
      bindingId,
      () => BarcodeBindingRecord._(
        bindingId: bindingId,
        barcode: '',
        formId: '',
        removed: false,
        createdEventId: '',
        createdAt: event.occurredAt,
        hasCreation: false,
        fieldVersions: const <String, Hlc>{},
        fieldEventIds: const <String, String>{},
        lastHlc: null,
      ),
    );
  }

  Map<String, Object?> _changedFieldValues(DomainEvent event) {
    final changedFields = projectionList(event.payload, 'changed_fields');
    final newValues = <String, Object?>{};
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
    return newValues;
  }

  void _applyFormCreated(DomainEvent event) {
    final payload = event.payload;
    final formId = projectionString(payload, 'form_id');
    final record = _ensureForm(formId, event);
    record._markCreated(event.eventId, event.occurredAt);
    record._setProductId(
      projectionString(payload, 'product_id'),
      event.hlc,
      event.eventId,
    );
    record._setName(
      projectionString(payload, 'name'),
      event.hlc,
      event.eventId,
    );
    final active = payload['active'];
    record._setActive(active is bool ? active : true, event.hlc, event.eventId);
    record._setPrice(
      projectionMoney(payload, 'initial_price').cents,
      event.hlc,
    );
    record._observe(event.hlc);
  }

  void _applyFormUpdated(DomainEvent event) {
    final payload = event.payload;
    final formId = projectionString(payload, 'form_id');
    final record = _ensureForm(formId, event);
    final newValues = _changedFieldValues(event);
    for (final entry in newValues.entries) {
      final value = entry.value;
      if (entry.key == 'name' && value is String) {
        record._setName(value, event.hlc, event.eventId);
      } else if (entry.key == 'active' && value is bool) {
        record._setActive(value, event.hlc, event.eventId);
      }
    }
    record._observe(event.hlc);
  }

  void _applyFormDeactivated(DomainEvent event) {
    final payload = event.payload;
    final formId = projectionString(payload, 'form_id');
    final record = _ensureForm(formId, event);
    record._setActive(false, event.hlc, event.eventId);
    record._observe(event.hlc);
  }

  void _applyEdgeCreated(DomainEvent event) {
    final payload = event.payload;
    final edgeId = projectionString(payload, 'edge_id');
    final record = _ensureEdge(edgeId, event);
    record._markCreated(event.eventId, event.occurredAt);
    record._setEndpoints(
      projectionString(payload, 'parent_form_id'),
      projectionString(payload, 'child_form_id'),
      event.hlc,
      event.eventId,
    );
    record._setQty(projectionInt(payload, 'qty'), event.hlc, event.eventId);
    record._setRemoved(false, event.hlc, event.eventId);
    record._observe(event.hlc);
  }

  void _applyEdgeUpdated(DomainEvent event) {
    final payload = event.payload;
    final edgeId = projectionString(payload, 'edge_id');
    final record = _ensureEdge(edgeId, event);
    final newValues = _changedFieldValues(event);
    final qty = newValues['qty'];
    if (qty is int) {
      record._setQty(qty, event.hlc, event.eventId);
    }
    record._observe(event.hlc);
  }

  void _applyEdgeRemoved(DomainEvent event) {
    final payload = event.payload;
    final edgeId = projectionString(payload, 'edge_id');
    final record = _ensureEdge(edgeId, event);
    record._setRemoved(true, event.hlc, event.eventId);
    record._observe(event.hlc);
  }

  void _applyBindingCreated(DomainEvent event) {
    final payload = event.payload;
    final bindingId = projectionString(payload, 'binding_id');
    final record = _ensureBinding(bindingId, event);
    record._markCreated(event.eventId, event.occurredAt);
    record._setBarcode(
      projectionString(payload, 'barcode'),
      event.hlc,
      event.eventId,
    );
    record._setFormId(
      projectionString(payload, 'form_id'),
      event.hlc,
      event.eventId,
    );
    record._setRemoved(false, event.hlc, event.eventId);
    record._observe(event.hlc);
  }

  void _applyBindingRemoved(DomainEvent event) {
    final payload = event.payload;
    final bindingId = projectionString(payload, 'binding_id');
    final record = _ensureBinding(bindingId, event);
    record._setRemoved(true, event.hlc, event.eventId);
    record._observe(event.hlc);
  }

  void _recomputeIntegrityIssues() {
    final issues = <PackagingIntegrityIssue>[];
    final seen = <String>{};
    void add(
      String kind,
      List<String> entityIds,
      String message, [
      String? productId,
    ]) {
      final sorted = List<String>.from(entityIds)..sort();
      final key = '$kind|${sorted.join(',')}';
      if (!seen.add(key)) return;
      issues.add(
        PackagingIntegrityIssue(
          kind: kind,
          entityIds: List<String>.unmodifiable(sorted),
          message: message,
          productId: productId,
        ),
      );
    }

    for (final edge in _edges.values) {
      if (edge.removed) continue;
      final parent = _forms[edge.parentFormId];
      final child = _forms[edge.childFormId];
      final pid = parent?.productId ?? child?.productId;
      if (parent == null || child == null) {
        final ids = <String>[edge.edgeId];
        if (parent == null) ids.add(edge.parentFormId);
        if (child == null) ids.add(edge.childFormId);
        add(
          'packaging.edge.endpoint_missing',
          ids,
          '包装层级边 ${edge.edgeId} 的端点形态不存在',
          pid,
        );
        continue;
      }
      if (parent.productId != child.productId) {
        add(
          'packaging.edge.cross_product',
          <String>[edge.edgeId, edge.parentFormId, edge.childFormId],
          '包装层级边 ${edge.edgeId} 的两端形态不属于同一货品',
          parent.productId,
        );
      }
      if (edge.parentFormId == edge.childFormId) {
        add(
          'packaging.edge.self_loop',
          <String>[edge.edgeId, edge.parentFormId],
          '包装层级边 ${edge.edgeId} 的 parent 与 child 相同',
          parent.productId,
        );
      }
      if (edge.qty < 2) {
        add(
          'packaging.edge.invalid_qty',
          <String>[edge.edgeId],
          '包装层级边 ${edge.edgeId} 的 qty 必须为 ≥2 的整数',
          parent.productId,
        );
      }
    }

    final formsByProduct = <String, List<PackagingFormRecord>>{};
    for (final form in _forms.values) {
      formsByProduct.putIfAbsent(form.productId, () => []).add(form);
    }
    for (final entry in formsByProduct.entries) {
      final pid = entry.key;
      final forms = entry.value;
      final formIds = forms.map((form) => form.formId).toSet();
      final edges = _edges.values
          .where(
            (edge) =>
                !edge.removed &&
                formIds.contains(edge.parentFormId) &&
                formIds.contains(edge.childFormId),
          )
          .toList();

      final incoming = <String, List<PackagingEdgeRecord>>{};
      final outgoing = <String, List<PackagingEdgeRecord>>{};
      for (final edge in edges) {
        incoming.putIfAbsent(edge.childFormId, () => []).add(edge);
        outgoing.putIfAbsent(edge.parentFormId, () => []).add(edge);
      }
      for (final incomingEntry in incoming.entries) {
        if (incomingEntry.value.length > 1) {
          add(
            'packaging.edge.multiple_parents',
            <String>[
              incomingEntry.key,
              ...incomingEntry.value.map((edge) => edge.edgeId),
            ],
            '包装形态 ${incomingEntry.key} 有多个父形态',
            pid,
          );
        }
      }

      final adjacency = <String, List<String>>{};
      for (final edge in edges) {
        if (edge.parentFormId == edge.childFormId) continue;
        adjacency
            .putIfAbsent(edge.parentFormId, () => [])
            .add(edge.childFormId);
      }
      final color = <String, int>{};
      var hasCycle = false;
      bool visit(String node) {
        color[node] = 1;
        for (final next in adjacency[node] ?? const <String>[]) {
          final state = color[next];
          if (state == 1) return true;
          if (state == null && visit(next)) return true;
        }
        color[node] = 2;
        return false;
      }

      for (final form in forms) {
        if (color[form.formId] == null && visit(form.formId)) {
          hasCycle = true;
          break;
        }
      }
      if (hasCycle) {
        add(
          'packaging.edge.cycle',
          forms.map((form) => form.formId).toList(),
          '包装层级存在环',
          pid,
        );
      }

      final roots =
          forms
              .where((form) => !incoming.containsKey(form.formId))
              .map((form) => form.formId)
              .toList()
            ..sort();
      if (roots.length > 1) {
        add('packaging.edge.multiple_roots', roots, '同一货品有多个根形态', pid);
      }

      // 连通分量 >1（孤立分量）同样按多根处理。
      final visited = <String>{};
      var components = 0;
      for (final form in forms) {
        if (!visited.add(form.formId)) continue;
        components++;
        final stack = <String>[form.formId];
        while (stack.isNotEmpty) {
          final node = stack.removeLast();
          for (final edge in edges) {
            if (edge.parentFormId == node && visited.add(edge.childFormId)) {
              stack.add(edge.childFormId);
            }
            if (edge.childFormId == node && visited.add(edge.parentFormId)) {
              stack.add(edge.parentFormId);
            }
          }
        }
      }
      if (components > 1) {
        add(
          'packaging.edge.multiple_roots',
          forms.map((form) => form.formId).toList(),
          '同一货品的包装形态不连通',
          pid,
        );
      }

      final leaves =
          forms
              .where((form) => !outgoing.containsKey(form.formId))
              .map((form) => form.formId)
              .toList()
            ..sort();
      if (leaves.length > 1) {
        add('packaging.edge.multiple_leaves', leaves, '同一货品有多个叶形态', pid);
      }
    }

    final activeByBarcode = <String, List<BarcodeBindingRecord>>{};
    for (final binding in _bindings.values) {
      if (binding.removed) continue;
      final form = _forms[binding.formId];
      if (form == null || !form.active) continue;
      final product = _products[form.productId];
      if (product != null && !product.active) continue;
      activeByBarcode.putIfAbsent(binding.barcode, () => []).add(binding);
    }
    for (final product in _products.values) {
      if (_hasExplicitForms(product.productId)) continue;
      if (!product.active || product.sku.isEmpty) continue;
      activeByBarcode
          .putIfAbsent(product.sku, () => [])
          .add(_legacyBindingFor(product));
    }
    for (final entry in activeByBarcode.entries) {
      if (entry.value.length > 1) {
        final ids = entry.value.map((binding) => binding.bindingId).toList()
          ..sort();
        add(
          'barcode.conflict',
          ids,
          '条码 ${entry.key} 命中多个生效的包装形态绑定',
          form(entry.value.first.formId)?.productId,
        );
      }
    }

    issues.sort((a, b) {
      final byKind = a.kind.compareTo(b.kind);
      if (byKind != 0) return byKind;
      return a.entityIds.join(',').compareTo(b.entityIds.join(','));
    });
    _integrityIssues = issues;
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
    'packaging_forms': <Object?>[
      for (final record in _forms.values) record.toJson(),
    ],
    'packaging_edges': <Object?>[
      for (final record in _edges.values) record.toJson(),
    ],
    'barcode_bindings': <Object?>[
      for (final record in _bindings.values) record.toJson(),
    ],
    'packaging_integrity_issues': <Object?>[
      for (final issue in _integrityIssues) issue.toJson(),
    ],
  };

  /// 投影快照 `state.packaging` 节（forms / edges / bindings / integrity）。
  Map<String, Object?> packagingToJson() => <String, Object?>{
    'forms': <Object?>[for (final record in _forms.values) record.toJson()],
    'edges': <Object?>[for (final record in _edges.values) record.toJson()],
    'bindings': <Object?>[
      for (final record in _bindings.values) record.toJson(),
    ],
    'integrity': <Object?>[
      for (final issue in _integrityIssues) issue.toJson(),
    ],
  };

  void applyPackagingSnapshot(Map<String, Object?> json) {
    final formsJson = json['forms'];
    if (formsJson is List) {
      for (final raw in formsJson) {
        if (raw is! Map) continue;
        final record = PackagingFormRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        _forms[record.formId] = record;
      }
    }
    final edgesJson = json['edges'];
    if (edgesJson is List) {
      for (final raw in edgesJson) {
        if (raw is! Map) continue;
        final record = PackagingEdgeRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        _edges[record.edgeId] = record;
      }
    }
    final bindingsJson = json['bindings'];
    if (bindingsJson is List) {
      for (final raw in bindingsJson) {
        if (raw is! Map) continue;
        final record = BarcodeBindingRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        _bindings[record.bindingId] = record;
      }
    }
    _recomputeIntegrityIssues();
  }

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
    final packagingFormsJson = json['packaging_forms'];
    if (packagingFormsJson is List) {
      for (final raw in packagingFormsJson) {
        if (raw is! Map) continue;
        final record = PackagingFormRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        projection._forms[record.formId] = record;
      }
    }
    final packagingEdgesJson = json['packaging_edges'];
    if (packagingEdgesJson is List) {
      for (final raw in packagingEdgesJson) {
        if (raw is! Map) continue;
        final record = PackagingEdgeRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        projection._edges[record.edgeId] = record;
      }
    }
    final barcodeBindingsJson = json['barcode_bindings'];
    if (barcodeBindingsJson is List) {
      for (final raw in barcodeBindingsJson) {
        if (raw is! Map) continue;
        final record = BarcodeBindingRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        projection._bindings[record.bindingId] = record;
      }
    }
    final integrityIssuesJson = json['packaging_integrity_issues'];
    if (integrityIssuesJson is List) {
      for (final raw in integrityIssuesJson) {
        if (raw is! Map) continue;
        projection._integrityIssues.add(
          PackagingIntegrityIssue.fromJson(Map<String, Object?>.from(raw)),
        );
      }
    }
    projection._recomputeIntegrityIssues();
    return projection;
  }
}
