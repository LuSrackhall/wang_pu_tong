import '../event.dart';
import '../hlc.dart';
import '../money.dart';
import 'projection_support.dart';

/// 同一 (barcode, unit) 的库存单位全店唯一；重复创建显式报错，不静默。
final class StockUnitConflictException implements Exception {
  const StockUnitConflictException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 可拆配对不合法：跨商品、不存在的库存单位或重复配对等。
final class StockUnitPairException implements Exception {
  const StockUnitPairException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 同款组归属冲突：已入组的商品重复加入或退组归属不匹配。
final class StockUnitGroupException implements Exception {
  const StockUnitGroupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 库存单位投影记录：库存单位 = 条码 + 单位，可选单值同款组。
final class StockUnitRecord {
  StockUnitRecord._({
    required this.stockUnitId,
    required String productId,
    required String name,
    required String category,
    required String barcode,
    required String unit,
    required int priceCents,
    required bool active,
    required String createdEventId,
    required DateTime createdAt,
    required bool hasCreation,
    required Map<String, Hlc> fieldVersions,
    required Hlc? lastHlc,
    String? groupId,
  }) : _productId = productId,
       _name = name,
       _category = category,
       _barcode = barcode,
       _unit = unit,
       _priceCents = priceCents,
       _active = active,
       _createdEventId = createdEventId,
       _createdAt = createdAt,
       _hasCreation = hasCreation,
       _groupId = groupId,
       _fieldVersions = Map<String, Hlc>.from(fieldVersions),
       _lastHlc = lastHlc;

  final String stockUnitId;
  String _productId;
  String _name;
  String _category;
  String _barcode;
  String _unit;
  int _priceCents;
  bool _active;
  String _createdEventId;
  DateTime _createdAt;
  bool _hasCreation;
  String? _groupId;
  final Map<String, Hlc> _fieldVersions;
  Hlc? _lastHlc;

  String get productId => _productId;
  String get name => _name;
  String get category => _category;
  String get barcode => _barcode;
  String get unit => _unit;
  int get priceCents => _priceCents;
  Money get price => Money.cents(_priceCents);
  bool get active => _active;
  String get createdEventId => _createdEventId;
  DateTime get createdAt => _createdAt;
  bool get hasCreation => _hasCreation;
  String? get groupId => _groupId;
  Map<String, Hlc> get fieldVersions =>
      Map<String, Hlc>.unmodifiable(_fieldVersions);
  Hlc? get lastHlc => _lastHlc;

  Map<String, Object?> toJson() => <String, Object?>{
    'stock_unit_id': stockUnitId,
    'product_id': _productId,
    'name': _name,
    'category': _category,
    'barcode': _barcode,
    'unit': _unit,
    'price_cents': _priceCents,
    'active': _active,
    'group_id': _groupId,
    'created_event_id': _createdEventId,
    'created_at': _createdAt.toUtc().toIso8601String(),
    'has_creation': _hasCreation,
    'field_versions': <String, Object?>{
      for (final entry in _fieldVersions.entries)
        entry.key: entry.value.toJson(),
    },
    'last_hlc': _lastHlc?.toJson(),
  };

  factory StockUnitRecord.fromJson(Map<String, Object?> json) {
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
    final lastHlcJson = json['last_hlc'];
    final rawGroupId = json['group_id'];
    return StockUnitRecord._(
      stockUnitId: projectionString(json, 'stock_unit_id'),
      productId: projectionString(json, 'product_id'),
      name: projectionString(json, 'name'),
      category: projectionString(json, 'category'),
      barcode: projectionString(json, 'barcode'),
      unit: projectionString(json, 'unit'),
      priceCents: (json['price_cents'] as num?)?.toInt() ?? 0,
      active: json['active'] == true,
      createdEventId: projectionString(json, 'created_event_id'),
      createdAt: DateTime.parse(projectionString(json, 'created_at')).toUtc(),
      hasCreation: json['has_creation'] == true,
      groupId: rawGroupId is String && rawGroupId.isNotEmpty
          ? rawGroupId
          : null,
      fieldVersions: fieldVersions,
      lastHlc: lastHlcJson is Map
          ? Hlc.fromJson(Map<String, Object?>.from(lastHlcJson))
          : null,
    );
  }

  bool _wins(String field, Hlc hlc) {
    final existing = _fieldVersions[field];
    if (existing != null && hlc.compareTo(existing) <= 0) {
      return false;
    }
    _fieldVersions[field] = hlc;
    return true;
  }

  void _setStringField(String field, String value, Hlc hlc) {
    if (!_wins(field, hlc)) {
      return;
    }
    switch (field) {
      case 'product_id':
        _productId = value;
      case 'name':
        _name = value;
      case 'category':
        _category = value;
      case 'barcode':
        _barcode = value;
      case 'unit':
        _unit = value;
    }
  }

  void _setPriceCents(int cents, Hlc hlc) {
    if (!_wins('price_cents', hlc)) {
      return;
    }
    _priceCents = cents;
  }

  void _setActive(bool value, Hlc hlc) {
    if (!_wins('active', hlc)) {
      return;
    }
    _active = value;
  }

  void _setGroupId(String? value, Hlc hlc) {
    if (!_wins('group_id', hlc)) {
      return;
    }
    _groupId = value;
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

/// 库存单位删除墓碑：记录被删除库存单位的删除事件、时间与原因。
final class StockUnitDeletedRecord {
  const StockUnitDeletedRecord({
    required this.stockUnitId,
    required this.deletedEventId,
    required this.hlc,
    required this.deletedAt,
    required this.reason,
    required this.barcode,
    required this.unit,
  });

  final String stockUnitId;
  final String deletedEventId;
  final Hlc hlc;
  final DateTime deletedAt;
  final String reason;
  final String barcode;
  final String unit;

  Map<String, Object?> toJson() => <String, Object?>{
    'stock_unit_id': stockUnitId,
    'deleted_event_id': deletedEventId,
    'hlc': hlc.toJson(),
    'deleted_at': deletedAt.toUtc().toIso8601String(),
    'reason': reason,
    'barcode': barcode,
    'unit': unit,
  };

  factory StockUnitDeletedRecord.fromJson(Map<String, Object?> json) {
    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('stock unit deleted hlc must be a map');
    }
    return StockUnitDeletedRecord(
      stockUnitId: projectionString(json, 'stock_unit_id'),
      deletedEventId: projectionString(json, 'deleted_event_id'),
      hlc: Hlc.fromJson(Map<String, Object?>.from(hlcJson)),
      deletedAt: DateTime.parse(projectionString(json, 'deleted_at')).toUtc(),
      reason: projectionString(json, 'reason'),
      barcode: projectionString(json, 'barcode'),
      unit: projectionString(json, 'unit'),
    );
  }
}

/// 可拆配对投影记录：源库存单位 → 目标库存单位。
final class StockUnitPairRecord {
  StockUnitPairRecord._({
    required this.pairId,
    required this.sourceStockUnitId,
    required this.targetStockUnitId,
    required bool active,
    required this.createdEventId,
    required this.createdAt,
    Hlc? lastHlc,
  }) : _active = active,
       _lastHlc = lastHlc;

  final String pairId;
  final String sourceStockUnitId;
  final String targetStockUnitId;
  bool _active;
  final String createdEventId;
  final DateTime createdAt;
  Hlc? _lastHlc;

  bool get active => _active;
  Hlc? get lastHlc => _lastHlc;

  Map<String, Object?> toJson() => <String, Object?>{
    'pair_id': pairId,
    'source_stock_unit_id': sourceStockUnitId,
    'target_stock_unit_id': targetStockUnitId,
    'active': _active,
    'created_event_id': createdEventId,
    'created_at': createdAt.toUtc().toIso8601String(),
    'last_hlc': _lastHlc?.toJson(),
  };

  factory StockUnitPairRecord.fromJson(Map<String, Object?> json) {
    final lastHlcJson = json['last_hlc'];
    return StockUnitPairRecord._(
      pairId: projectionString(json, 'pair_id'),
      sourceStockUnitId: projectionString(json, 'source_stock_unit_id'),
      targetStockUnitId: projectionString(json, 'target_stock_unit_id'),
      active: json['active'] == true,
      createdEventId: projectionString(json, 'created_event_id'),
      createdAt: DateTime.parse(projectionString(json, 'created_at')).toUtc(),
      lastHlc: lastHlcJson is Map
          ? Hlc.fromJson(Map<String, Object?>.from(lastHlcJson))
          : null,
    );
  }
}

/// 拆箱单投影记录：一条 `stock.unpacked` 原子事件。
final class StockUnpackRecord {
  const StockUnpackRecord({
    required this.unpackId,
    required this.sourceStockUnitId,
    required this.targetStockUnitId,
    required this.actualQty,
    required this.operatorId,
    required this.authorizedBy,
    required this.note,
    required this.occurredAt,
    required this.eventId,
    required this.hlc,
  });

  final String unpackId;
  final String sourceStockUnitId;
  final String targetStockUnitId;
  final int actualQty;
  final String operatorId;
  final String authorizedBy;
  final String note;
  final DateTime occurredAt;
  final String eventId;
  final Hlc hlc;

  Map<String, Object?> toJson() => <String, Object?>{
    'unpack_id': unpackId,
    'source_stock_unit_id': sourceStockUnitId,
    'target_stock_unit_id': targetStockUnitId,
    'actual_qty': actualQty,
    'operator_id': operatorId,
    'authorized_by': authorizedBy,
    'note': note,
    'occurred_at': occurredAt.toUtc().toIso8601String(),
    'event_id': eventId,
    'hlc': hlc.toJson(),
  };

  factory StockUnpackRecord.fromJson(Map<String, Object?> json) {
    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('stock unpack hlc must be a map');
    }
    return StockUnpackRecord(
      unpackId: projectionString(json, 'unpack_id'),
      sourceStockUnitId: projectionString(json, 'source_stock_unit_id'),
      targetStockUnitId: projectionString(json, 'target_stock_unit_id'),
      actualQty: (json['actual_qty'] as num?)?.toInt() ?? 0,
      operatorId: projectionString(json, 'operator_id'),
      authorizedBy: projectionString(json, 'authorized_by'),
      note: projectionString(json, 'note'),
      occurredAt: DateTime.parse(projectionString(json, 'occurred_at')).toUtc(),
      eventId: projectionString(json, 'event_id'),
      hlc: Hlc.fromJson(Map<String, Object?>.from(hlcJson)),
    );
  }
}

/// 一次库存单位售价变更的历史记录。
final class StockUnitPriceChangeRecord {
  const StockUnitPriceChangeRecord({
    required this.stockUnitId,
    required this.oldPrice,
    required this.newPrice,
    required this.effectiveAt,
    required this.operatorId,
    required this.eventId,
    required this.hlc,
    required this.occurredAt,
  });

  final String stockUnitId;
  final Money oldPrice;
  final Money newPrice;
  final String effectiveAt;
  final String operatorId;
  final String eventId;
  final Hlc hlc;
  final DateTime occurredAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'stock_unit_id': stockUnitId,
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

  factory StockUnitPriceChangeRecord.fromJson(Map<String, Object?> json) {
    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('stock unit price history hlc must be a map');
    }
    return StockUnitPriceChangeRecord(
      stockUnitId: projectionString(json, 'stock_unit_id'),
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

/// 库存单位（条码 + 单位）与可拆配对投影。
///
/// `stock.unit.created` 建立库存单位并做 (barcode, unit) 全店唯一校验：
/// 重复创建抛出 [StockUnitConflictException]，不静默覆盖。
final class StockUnitProjection {
  StockUnitProjection();

  final Map<String, StockUnitRecord> _stockUnits = <String, StockUnitRecord>{};
  final Map<String, StockUnitPairRecord> _pairs =
      <String, StockUnitPairRecord>{};
  final Map<String, StockUnpackRecord> _unpacks = <String, StockUnpackRecord>{};
  final Map<String, List<StockUnitPriceChangeRecord>> _priceHistory =
      <String, List<StockUnitPriceChangeRecord>>{};
  final Map<String, StockUnitDeletedRecord> _deletedStockUnits =
      <String, StockUnitDeletedRecord>{};
  final Set<String> _conflictUnpackEventIds = <String>{};

  /// 回放 `stock.unpacked` 时用于判断源库存是否充足的回调。
  num Function(String stockUnitId)? inventoryStockFor;

  Map<String, StockUnitRecord> get stockUnits =>
      Map<String, StockUnitRecord>.unmodifiable(_stockUnits);

  Map<String, StockUnitDeletedRecord> get deletedStockUnits =>
      Map<String, StockUnitDeletedRecord>.unmodifiable(_deletedStockUnits);

  bool isDeleted(String stockUnitId) =>
      _deletedStockUnits.containsKey(stockUnitId);

  StockUnitDeletedRecord? deletedTombstone(String stockUnitId) =>
      _deletedStockUnits[stockUnitId];

  Map<String, StockUnitPairRecord> get pairs =>
      Map<String, StockUnitPairRecord>.unmodifiable(_pairs);

  Map<String, StockUnpackRecord> get unpacks =>
      Map<String, StockUnpackRecord>.unmodifiable(_unpacks);

  List<StockUnpackRecord> get allUnpacks =>
      List<StockUnpackRecord>.unmodifiable(_unpacks.values);

  StockUnitRecord? stockUnit(String stockUnitId) => _stockUnits[stockUnitId];

  StockUnitPairRecord? pair(String pairId) => _pairs[pairId];

  StockUnpackRecord? unpack(String unpackId) => _unpacks[unpackId];

  /// 指定库存单位的价格历史，按应用顺序（HLC 升序）排列。
  List<StockUnitPriceChangeRecord> priceHistory(String stockUnitId) =>
      List<StockUnitPriceChangeRecord>.unmodifiable(
        _priceHistory[stockUnitId] ?? const <StockUnitPriceChangeRecord>[],
      );

  /// 全部库存单位的价格变更，按应用顺序（HLC 升序）排列，HLC 相同按 eventId 决胜。
  List<StockUnitPriceChangeRecord> get allPriceChanges {
    final changes = <StockUnitPriceChangeRecord>[
      for (final list in _priceHistory.values) ...list,
    ];
    changes.sort((a, b) {
      final byHlc = a.hlc.compareTo(b.hlc);
      return byHlc != 0 ? byHlc : a.eventId.compareTo(b.eventId);
    });
    return List<StockUnitPriceChangeRecord>.unmodifiable(changes);
  }

  /// 该库存单位相关的全部拆箱单（作为源或目标）。
  List<StockUnpackRecord> unpacksFor(String stockUnitId) {
    final matches = _unpacks.values
        .where(
          (StockUnpackRecord record) =>
              record.sourceStockUnitId == stockUnitId ||
              record.targetStockUnitId == stockUnitId,
        )
        .toList(growable: false);
    return List<StockUnpackRecord>.unmodifiable(matches);
  }

  /// 指定商品下的全部可拆配对（同 product 约束下按源库存单位归属）。
  List<StockUnitPairRecord> pairsForProduct(String productId) {
    final matches = _pairs.values
        .where(
          (StockUnitPairRecord record) =>
              _stockUnits[record.sourceStockUnitId]?.productId == productId,
        )
        .toList(growable: false);
    return List<StockUnitPairRecord>.unmodifiable(matches);
  }

  /// 源库存单位的全部 active 可拆配对（source → target）。
  List<StockUnitPairRecord> activePairsForSource(String sourceStockUnitId) {
    final matches = _pairs.values
        .where(
          (StockUnitPairRecord record) =>
              record.active && record.sourceStockUnitId == sourceStockUnitId,
        )
        .toList(growable: false);
    return List<StockUnitPairRecord>.unmodifiable(matches);
  }

  /// source → target 的 active 可拆配对；不存在返回 null。
  StockUnitPairRecord? activePairFor(
    String sourceStockUnitId,
    String targetStockUnitId,
  ) {
    for (final record in _pairs.values) {
      if (record.active &&
          record.sourceStockUnitId == sourceStockUnitId &&
          record.targetStockUnitId == targetStockUnitId) {
        return record;
      }
    }
    return null;
  }

  /// 只有两端规格均为 active 且存在 active 的可拆配对，才允许 stock.unpacked。
  bool hasActivePair(String sourceStockUnitId, String targetStockUnitId) =>
      _stockUnits[sourceStockUnitId]?.active == true &&
      _stockUnits[targetStockUnitId]?.active == true &&
      activePairFor(sourceStockUnitId, targetStockUnitId) != null;

  /// 该事件是否被判定为源库存不足的冲突拆箱事件（不生成拆箱单）。
  bool isConflictEvent(String eventId) =>
      _conflictUnpackEventIds.contains(eventId);

  Set<String> get conflictUnpackEventIds =>
      Set<String>.unmodifiable(_conflictUnpackEventIds);

  void recordConflictEventIds(Iterable<String> eventIds) {
    _conflictUnpackEventIds.addAll(eventIds);
  }

  void dropUnpacksByEventIds(Set<String> conflictEventIds) {
    _unpacks.removeWhere(
      (_, record) => conflictEventIds.contains(record.eventId),
    );
  }

  /// 指定商品下的全部库存单位（一货多码：同一商品可有多条库存单位）。
  List<StockUnitRecord> unitsForProduct(String productId) {
    final matches = _stockUnits.values
        .where((StockUnitRecord record) => record.productId == productId)
        .toList(growable: false);
    return List<StockUnitRecord>.unmodifiable(matches);
  }

  /// 条码命中的全部库存单位（可能多个候选项）。
  List<StockUnitRecord> unitsForBarcode(String barcode) {
    final normalized = barcode.trim();
    final matches = _stockUnits.values
        .where((StockUnitRecord record) => record.barcode == normalized)
        .toList(growable: false);
    return List<StockUnitRecord>.unmodifiable(matches);
  }

  StockUnitRecord? stockUnitByBarcodeAndUnit(String barcode, String unit) {
    for (final record in _stockUnits.values) {
      if (record.barcode == barcode && record.unit == unit) {
        return record;
      }
    }
    return null;
  }

  /// 指定同款组内的全部可售商品（平级互见，双向）。
  List<StockUnitRecord> stockUnitsForGroup(String groupId) {
    final matches = _stockUnits.values
        .where((StockUnitRecord record) => record.groupId == groupId)
        .toList(growable: false);
    return List<StockUnitRecord>.unmodifiable(matches);
  }

  /// 指定库存单位所在同款组的其它成员（不含自身）。
  List<StockUnitRecord> groupMembersFor(String stockUnitId) {
    final groupId = _stockUnits[stockUnitId]?.groupId;
    if (groupId == null) {
      return const <StockUnitRecord>[];
    }
    final matches = _stockUnits.values
        .where(
          (StockUnitRecord record) =>
              record.groupId == groupId && record.stockUnitId != stockUnitId,
        )
        .toList(growable: false);
    return List<StockUnitRecord>.unmodifiable(matches);
  }

  void apply(DomainEvent event) {
    switch (event.type) {
      case 'stock.unit.created':
        _applyCreated(event);
      case 'stock.unit.updated':
        _applyUpdated(event);
      case 'stock.unit.deactivated':
        _applyDeactivated(event);
      case 'stock.unit.reactivated':
        _applyReactivated(event);
      case 'stock.unit.deleted':
        _applyDeleted(event);
      case 'stock.unit.pair.created':
        _applyPairCreated(event);
      case 'stock.unit.pair.removed':
        _applyPairRemoved(event);
      case 'stock.unit.group.joined':
        _applyGroupJoined(event);
      case 'stock.unit.group.left':
        _applyGroupLeft(event);
      case 'stock.unpacked':
        _applyUnpacked(event);
    }
  }

  void _applyCreated(DomainEvent event) {
    final payload = event.payload;
    final stockUnitId = projectionString(payload, 'stock_unit_id');
    if (_deletedStockUnits.containsKey(stockUnitId)) {
      return;
    }
    final productId = projectionString(payload, 'product_id');
    final name = projectionString(payload, 'name').trim();
    final category = projectionString(payload, 'category').trim();
    final barcode = projectionString(payload, 'barcode').trim();
    final unit = projectionString(payload, 'unit').trim();
    if (name.isEmpty) {
      throw const FormatException('stock unit name must not be empty');
    }
    if (barcode.isEmpty) {
      throw const FormatException('stock unit barcode must not be empty');
    }
    if (unit.isEmpty) {
      throw const FormatException('stock unit unit must not be empty');
    }
    final rawPriceCents = payload['price_cents'];
    if (rawPriceCents is! int) {
      throw const FormatException('stock unit price_cents must be an integer');
    }
    if (rawPriceCents < 0) {
      throw const FormatException('stock unit price_cents must be >= 0');
    }
    for (final existing in _stockUnits.values) {
      if (existing.barcode == barcode && existing.unit == unit) {
        throw StockUnitConflictException('库存单位已存在：$barcode / $unit');
      }
    }
    final record = StockUnitRecord._(
      stockUnitId: stockUnitId,
      productId: productId,
      name: name,
      category: category,
      barcode: barcode,
      unit: unit,
      priceCents: rawPriceCents,
      active: true,
      createdEventId: '',
      createdAt: event.occurredAt,
      hasCreation: false,
      fieldVersions: <String, Hlc>{},
      lastHlc: null,
    );
    record._markCreated(event.eventId, event.occurredAt);
    record._setStringField('product_id', productId, event.hlc);
    record._setStringField('name', name, event.hlc);
    record._setStringField('category', category, event.hlc);
    record._setStringField('barcode', barcode, event.hlc);
    record._setStringField('unit', unit, event.hlc);
    record._setPriceCents(rawPriceCents, event.hlc);
    record._setActive(true, event.hlc);
    record._observe(event.hlc);
    _stockUnits[stockUnitId] = record;
  }

  void _applyUpdated(DomainEvent event) {
    final payload = event.payload;
    final stockUnitId = projectionString(payload, 'stock_unit_id');
    final record = _stockUnits[stockUnitId];
    if (record == null) {
      return;
    }
    final oldPriceCents = record.priceCents;
    final changedFields = projectionList(payload, 'changed_fields');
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
      } else if (entry is String) {
        // changed_fields 只列名时不能确定新值，忽略。
      }
    }
    for (final entry in newValues.entries) {
      final value = entry.value;
      switch (entry.key) {
        case 'barcode' || 'unit' || 'product_id' || 'name' || 'category':
          if (value is String) {
            record._setStringField(entry.key, value, event.hlc);
          }
        case 'price_cents':
          if (value is int) {
            record._setPriceCents(value, event.hlc);
          }
        case 'active':
          if (value is bool) {
            record._setActive(value, event.hlc);
          }
      }
    }
    if (record.priceCents != oldPriceCents) {
      final rawEffectiveAt = payload['effective_at'];
      final rawOperatorId = payload['operator_id'];
      _priceHistory
          .putIfAbsent(stockUnitId, () => <StockUnitPriceChangeRecord>[])
          .add(
            StockUnitPriceChangeRecord(
              stockUnitId: stockUnitId,
              oldPrice: Money.cents(oldPriceCents),
              newPrice: Money.cents(record.priceCents),
              effectiveAt: rawEffectiveAt is String && rawEffectiveAt.isNotEmpty
                  ? rawEffectiveAt
                  : event.occurredAt.toUtc().toIso8601String(),
              operatorId: rawOperatorId is String ? rawOperatorId : '',
              eventId: event.eventId,
              hlc: event.hlc,
              occurredAt: event.occurredAt,
            ),
          );
    }
    record._observe(event.hlc);
  }

  void _applyDeactivated(DomainEvent event) {
    final payload = event.payload;
    final stockUnitId = projectionString(payload, 'stock_unit_id');
    final record = _stockUnits[stockUnitId];
    if (record == null) {
      return;
    }
    record._setActive(false, event.hlc);
    record._observe(event.hlc);
  }

  void _applyReactivated(DomainEvent event) {
    final payload = event.payload;
    final stockUnitId = projectionString(payload, 'stock_unit_id');
    final record = _stockUnits[stockUnitId];
    if (record == null) {
      return;
    }
    record._setActive(true, event.hlc);
    record._observe(event.hlc);
  }

  void _applyDeleted(DomainEvent event) {
    final payload = event.payload;
    final id = projectionString(payload, 'stock_unit_id');
    final reason = projectionString(payload, 'reason');
    final existing = _deletedStockUnits[id];
    if (existing != null &&
        _compareHlcThenEventId(
              existing.hlc,
              existing.deletedEventId,
              event.hlc,
              event.eventId,
            ) <=
            0) {
      return;
    }
    final removed = _stockUnits.remove(id);
    _deletedStockUnits[id] = StockUnitDeletedRecord(
      stockUnitId: id,
      deletedEventId: event.eventId,
      hlc: event.hlc,
      deletedAt: event.occurredAt,
      reason: reason,
      barcode: removed?.barcode ?? '',
      unit: removed?.unit ?? '',
    );
    _pairs.removeWhere(
      (_, pair) => pair.sourceStockUnitId == id || pair.targetStockUnitId == id,
    );
  }

  void _applyPairCreated(DomainEvent event) {
    final payload = event.payload;
    final pairId = projectionString(payload, 'pair_id');
    final sourceStockUnitId = projectionString(payload, 'source_stock_unit_id');
    final targetStockUnitId = projectionString(payload, 'target_stock_unit_id');
    if (pairId.isEmpty) {
      throw const FormatException('stock unit pair_id must not be empty');
    }
    final existing = _pairs[pairId];
    if (existing != null &&
        existing.lastHlc != null &&
        event.hlc.compareTo(existing.lastHlc!) <= 0) {
      return;
    }
    if (sourceStockUnitId == targetStockUnitId) {
      throw const StockUnitPairException('可拆配对的源库存单位与目标库存单位不能相同');
    }
    if (_deletedStockUnits.containsKey(sourceStockUnitId) ||
        _deletedStockUnits.containsKey(targetStockUnitId)) {
      return;
    }
    final source = _stockUnits[sourceStockUnitId];
    final target = _stockUnits[targetStockUnitId];
    if (source == null || target == null) {
      return;
    }
    if (source.productId != target.productId) {
      throw const StockUnitPairException('可拆配对仅限同一商品，跨商品不允许');
    }
    if (!source.active || !target.active) {
      return;
    }
    for (final other in _pairs.values) {
      if (other.pairId != pairId &&
          other.active &&
          other.sourceStockUnitId == sourceStockUnitId &&
          other.targetStockUnitId == targetStockUnitId) {
        return;
      }
    }
    _pairs[pairId] = StockUnitPairRecord._(
      pairId: pairId,
      sourceStockUnitId: sourceStockUnitId,
      targetStockUnitId: targetStockUnitId,
      active: true,
      createdEventId: existing?.createdEventId ?? event.eventId,
      createdAt: existing?.createdAt ?? event.occurredAt,
      lastHlc: event.hlc,
    );
  }

  void _applyPairRemoved(DomainEvent event) {
    final payload = event.payload;
    final pairId = projectionString(payload, 'pair_id');
    final record = _pairs[pairId];
    if (record == null) {
      return;
    }
    if (record.lastHlc != null && event.hlc.compareTo(record.lastHlc!) <= 0) {
      return;
    }
    record._active = false;
    record._lastHlc = event.hlc;
  }

  void _applyGroupJoined(DomainEvent event) {
    final payload = event.payload;
    final stockUnitId = projectionString(payload, 'stock_unit_id');
    final groupId = projectionString(payload, 'group_id').trim();
    if (groupId.isEmpty) {
      throw const FormatException(
        'stock.unit.group.joined group_id must not be empty',
      );
    }
    if (_deletedStockUnits.containsKey(stockUnitId) ||
        !_stockUnits.containsKey(stockUnitId)) {
      return;
    }
    final record = _stockUnits[stockUnitId]!;
    final existingVersion = record.fieldVersions['group_id'];
    if (existingVersion != null && event.hlc.compareTo(existingVersion) <= 0) {
      return;
    }
    if (record.groupId != null && record.groupId != groupId) {
      throw const StockUnitGroupException('一个可售商品至多属于一个同款组');
    }
    record._setGroupId(groupId, event.hlc);
    record._observe(event.hlc);
  }

  void _applyGroupLeft(DomainEvent event) {
    final payload = event.payload;
    final stockUnitId = projectionString(payload, 'stock_unit_id');
    final groupId = projectionString(payload, 'group_id').trim();
    final record = _stockUnits[stockUnitId];
    if (record == null) {
      return;
    }
    final existingVersion = record.fieldVersions['group_id'];
    if (existingVersion != null && event.hlc.compareTo(existingVersion) <= 0) {
      return;
    }
    if (record.groupId != groupId) {
      throw const StockUnitGroupException('退组归属不匹配：库存单位不属于该同款组');
    }
    record._setGroupId(null, event.hlc);
    record._observe(event.hlc);
  }

  void _applyUnpacked(DomainEvent event) {
    final payload = event.payload;
    final unpackId = projectionString(payload, 'unpack_id');
    final sourceStockUnitId = projectionString(payload, 'source_stock_unit_id');
    final targetStockUnitId = projectionString(payload, 'target_stock_unit_id');
    final rawActualQty = payload['actual_qty'];
    if (rawActualQty is! int) {
      throw const FormatException(
        'stock.unpacked actual_qty must be an integer',
      );
    }
    if (rawActualQty < 0) {
      throw const FormatException('stock.unpacked actual_qty must be >= 0');
    }
    final rawNote = payload['note'];
    final note = rawNote is String ? rawNote.trim() : '';
    if (rawActualQty == 0 && note.isEmpty) {
      throw const FormatException('stock.unpacked actual_qty 0 requires note');
    }
    if (sourceStockUnitId == targetStockUnitId) {
      throw const FormatException(
        'stock.unpacked source and target stock unit must differ',
      );
    }
    if (isDeleted(sourceStockUnitId) || isDeleted(targetStockUnitId)) {
      return;
    }
    if (!_stockUnits.containsKey(sourceStockUnitId) ||
        !_stockUnits.containsKey(targetStockUnitId)) {
      return;
    }
    if (!_stockUnits[sourceStockUnitId]!.active ||
        !_stockUnits[targetStockUnitId]!.active) {
      return;
    }
    if (!hasActivePair(sourceStockUnitId, targetStockUnitId)) {
      return;
    }
    final stockFor = inventoryStockFor;
    if (stockFor != null && stockFor(sourceStockUnitId) < 1) {
      _conflictUnpackEventIds.add(event.eventId);
      return;
    }
    final rawAuthorizedBy = payload['authorized_by'];
    final String authorizedBy = rawAuthorizedBy is String
        ? rawAuthorizedBy
        : '';
    _unpacks[unpackId] = StockUnpackRecord(
      unpackId: unpackId,
      sourceStockUnitId: sourceStockUnitId,
      targetStockUnitId: targetStockUnitId,
      actualQty: rawActualQty,
      operatorId: projectionString(payload, 'operator_id'),
      authorizedBy: authorizedBy,
      note: note,
      occurredAt: event.occurredAt,
      eventId: event.eventId,
      hlc: event.hlc,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'stock_units': <Object?>[
      for (final record in _stockUnits.values) record.toJson(),
    ],
    'stock_unit_deleted': <Object?>[
      for (final record in _deletedStockUnits.values) record.toJson(),
    ],
    'stock_unit_pairs': <Object?>[
      for (final record in _pairs.values) record.toJson(),
    ],
    'stock_unpacks': <Object?>[
      for (final record in _unpacks.values) record.toJson(),
    ],
    'stock_unit_price_history': <Object?>[
      for (final list in _priceHistory.values)
        for (final record in list) record.toJson(),
    ],
    'conflict_unpack_event_ids': (_conflictUnpackEventIds.toList()..sort()),
  };

  factory StockUnitProjection.fromJson(Map<String, Object?> json) {
    final projection = StockUnitProjection();
    final unitsJson = json['stock_units'];
    if (unitsJson is List) {
      for (final raw in unitsJson) {
        if (raw is! Map) {
          continue;
        }
        final record = StockUnitRecord.fromJson(Map<String, Object?>.from(raw));
        projection._stockUnits[record.stockUnitId] = record;
      }
    }
    final deletedJson = json['stock_unit_deleted'];
    if (deletedJson is List) {
      for (final raw in deletedJson) {
        if (raw is! Map) {
          continue;
        }
        final record = StockUnitDeletedRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        projection._deletedStockUnits[record.stockUnitId] = record;
        projection._stockUnits.remove(record.stockUnitId);
      }
    }
    final pairsJson = json['stock_unit_pairs'];
    if (pairsJson is List) {
      for (final raw in pairsJson) {
        if (raw is! Map) {
          continue;
        }
        final record = StockUnitPairRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        projection._pairs[record.pairId] = record;
      }
    }
    final unpacksJson = json['stock_unpacks'];
    if (unpacksJson is List) {
      for (final raw in unpacksJson) {
        if (raw is! Map) {
          continue;
        }
        final record = StockUnpackRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        projection._unpacks[record.unpackId] = record;
      }
    }
    final priceHistoryJson = json['stock_unit_price_history'];
    if (priceHistoryJson is List) {
      for (final raw in priceHistoryJson) {
        if (raw is! Map) {
          continue;
        }
        final record = StockUnitPriceChangeRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        projection._priceHistory
            .putIfAbsent(
              record.stockUnitId,
              () => <StockUnitPriceChangeRecord>[],
            )
            .add(record);
      }
    }
    final conflictEventIdsJson = json['conflict_unpack_event_ids'];
    if (conflictEventIdsJson is List) {
      for (final raw in conflictEventIdsJson) {
        if (raw is String) {
          projection._conflictUnpackEventIds.add(raw);
        }
      }
    }
    return projection;
  }
}

int _compareHlcThenEventId(
  Hlc aHlc,
  String aEventId,
  Hlc bHlc,
  String bEventId,
) {
  final hlcOrder = aHlc.compareTo(bHlc);
  if (hlcOrder != 0) {
    return hlcOrder;
  }
  return aEventId.compareTo(bEventId);
}
