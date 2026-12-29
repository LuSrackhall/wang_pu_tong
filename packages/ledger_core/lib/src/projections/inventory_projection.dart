import '../event.dart';
import '../hlc.dart';
import 'projection_support.dart';

/// 一条库存流水记录。
///
/// [delta] 是该流水对库存的确定性影响：入库为正、出库为负、盘点为
/// 「盘点数 − 当时库存」的差额。库存永远由初始库存与全部 [delta] 求和得到。
final class StockMovementRecord {
  const StockMovementRecord({
    required this.movementId,
    required this.stockUnitId,
    required this.direction,
    required this.qty,
    required this.delta,
    required this.reason,
    required this.reference,
    required this.eventId,
    required this.hlc,
    required this.occurredAt,
  });

  final String movementId;
  final String stockUnitId;

  /// 事件中的方向：`in`、`out` 或 `adjust`。
  final String direction;

  /// 事件中申报的数量（盘点时为盘点后的数量）。
  final num qty;

  /// 对库存的确定性影响。
  final num delta;

  final String reason;
  final String reference;
  final String eventId;
  final Hlc hlc;
  final DateTime occurredAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'movement_id': movementId,
    'stock_unit_id': stockUnitId,
    'direction': direction,
    'qty': qty,
    'delta': delta,
    'reason': reason,
    'reference': reference,
    'event_id': eventId,
    'hlc': hlc.toJson(),
    'occurred_at': occurredAt.toUtc().toIso8601String(),
  };

  factory StockMovementRecord.fromJson(Map<String, Object?> json) {
    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('stock movement hlc must be a map');
    }
    return StockMovementRecord(
      movementId: projectionString(json, 'movement_id'),
      stockUnitId: projectionString(json, 'stock_unit_id'),
      direction: projectionString(json, 'direction'),
      qty: projectionNumber(json, 'qty'),
      delta: projectionNumber(json, 'delta'),
      reason: projectionString(json, 'reason'),
      reference: projectionString(json, 'reference'),
      eventId: projectionString(json, 'event_id'),
      hlc: Hlc.fromJson(Map<String, Object?>.from(hlcJson)),
      occurredAt: DateTime.parse(projectionString(json, 'occurred_at')).toUtc(),
    );
  }
}

/// 库存回放冲突记录。
///
/// 同步回放按 HLC 全序进行：若一条 `stock.unpacked` 到达时源库存单位
/// 已不足（< 1），该事件记为 conflict 且不生效（不改库存）。
final class InventoryConflictRecord {
  const InventoryConflictRecord({
    required this.eventId,
    required this.type,
    required this.stockUnitId,
    required this.available,
    required this.requiredQty,
    required this.reason,
  });

  final String eventId;
  final String type;
  final String stockUnitId;
  final num available;
  final num requiredQty;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
    'event_id': eventId,
    'type': type,
    'stock_unit_id': stockUnitId,
    'available': available,
    'required_qty': requiredQty,
    'reason': reason,
  };

  factory InventoryConflictRecord.fromJson(Map<String, Object?> json) {
    return InventoryConflictRecord(
      eventId: projectionString(json, 'event_id'),
      type: projectionString(json, 'type'),
      stockUnitId: projectionString(json, 'stock_unit_id'),
      available: projectionNumber(json, 'available'),
      requiredQty: projectionNumber(json, 'required_qty'),
      reason: projectionString(json, 'reason'),
    );
  }
}

/// 库存流水与当前库存投影。
///
/// 库存按可售商品（库存单位，条码 + 单位）计数：`_stock` 的键是 `stock_unit_id`，
/// 不再有 product 级共享池，也不做任何固定换算。
///
/// 不存在可变的库存字段：当前库存始终等于
/// `初始库存 + Σ(入库 − 出库 + 盘点差额)`，可从库存流水完整重建。
///
/// 事件持久化的 `delta` 是权威值：创建 `stock.moved` 时即固化对库存的
/// 确定性影响，投影按 payload 的 `delta` 求和，不再依赖应用顺序。旧事件
/// 没有 `delta` 时保留原有 `qty − 当时库存` 回退语义。
final class InventoryProjection {
  InventoryProjection({Map<String, num> initialStock = const <String, num>{}})
    : _initialStock = Map<String, num>.from(initialStock) {
    for (final entry in _initialStock.entries) {
      _stock[entry.key] = entry.value;
    }
  }

  final Map<String, num> _initialStock;
  final Map<String, List<StockMovementRecord>> _movements =
      <String, List<StockMovementRecord>>{};
  final Map<String, num> _stock = <String, num>{};
  final List<Map<String, Object?>> _unpackEffects = <Map<String, Object?>>[];
  final List<Map<String, Object?>> _purchaseEffects = <Map<String, Object?>>[];
  final List<InventoryConflictRecord> _conflicts = <InventoryConflictRecord>[];

  bool Function(String stockUnitId)? isStockUnitDeleted;
  bool Function(String sourceStockUnitId, String targetStockUnitId)?
  hasActiveStockUnitPair;
  bool Function(String eventId)? isStockUnitUnpackSuppressed;

  Map<String, num> get initialStock =>
      Map<String, num>.unmodifiable(_initialStock);

  Map<String, num> get stockLevels => Map<String, num>.unmodifiable(_stock);

  /// 回放时因库存不足而不生效的冲突记录（按发生顺序）。
  List<InventoryConflictRecord> get conflicts =>
      List<InventoryConflictRecord>.unmodifiable(_conflicts);

  int get conflictCount => _conflicts.length;

  num initialStockFor(String stockUnitId) => _initialStock[stockUnitId] ?? 0;

  num stockFor(String stockUnitId) => _stock[stockUnitId] ?? 0;

  List<StockMovementRecord> movementsFor(String stockUnitId) =>
      List<StockMovementRecord>.unmodifiable(
        _movements[stockUnitId] ?? const <StockMovementRecord>[],
      );

  List<StockMovementRecord> get allMovements =>
      List<StockMovementRecord>.unmodifiable(<StockMovementRecord>[
        for (final list in _movements.values) ...list,
      ]);

  void apply(DomainEvent event) {
    switch (event.type) {
      case 'stock.moved':
        _applyStockMoved(event);
      case 'stock.unpacked':
        _applyStockUnpacked(event);
      case 'purchase.received':
        _applyPurchaseReceived(event);
    }
  }

  void _applyStockMoved(DomainEvent event) {
    final payload = event.payload;
    final stockUnitId = projectionString(payload, 'stock_unit_id');
    final direction = projectionString(payload, 'direction');
    final qty = projectionNumber(payload, 'qty');
    final current = stockFor(stockUnitId);
    final payloadDelta = payload['delta'];
    final num delta;
    if (payloadDelta is num) {
      delta = payloadDelta;
    } else {
      switch (direction) {
        case 'in':
          delta = qty;
        case 'out':
          delta = -qty;
        case 'adjust':
          delta = qty - current;
        default:
          throw FormatException('unsupported stock direction "$direction"');
      }
    }
    final record = StockMovementRecord(
      movementId: projectionString(payload, 'movement_id'),
      stockUnitId: stockUnitId,
      direction: direction,
      qty: qty,
      delta: delta,
      reason: projectionString(payload, 'reason'),
      reference: projectionString(payload, 'reference'),
      eventId: event.eventId,
      hlc: event.hlc,
      occurredAt: event.occurredAt,
    );
    _movements
        .putIfAbsent(stockUnitId, () => <StockMovementRecord>[])
        .add(record);
    _stock[stockUnitId] = current + delta;
  }

  void _applyStockUnpacked(DomainEvent event) {
    final payload = event.payload;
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
    if (sourceStockUnitId == targetStockUnitId) {
      throw const FormatException(
        'stock.unpacked source and target stock unit must differ',
      );
    }
    final deletedChecker = isStockUnitDeleted;
    if (deletedChecker != null &&
        (deletedChecker(sourceStockUnitId) ||
            deletedChecker(targetStockUnitId))) {
      return;
    }
    final pairChecker = hasActiveStockUnitPair;
    if (pairChecker != null &&
        !pairChecker(sourceStockUnitId, targetStockUnitId)) {
      return;
    }
    final num sourceAvailable = stockFor(sourceStockUnitId);
    if (sourceAvailable < 1) {
      _conflicts.add(
        InventoryConflictRecord(
          eventId: event.eventId,
          type: event.type,
          stockUnitId: sourceStockUnitId,
          available: sourceAvailable,
          requiredQty: 1,
          reason: '库存不足',
        ),
      );
      return;
    }
    if (isStockUnitUnpackSuppressed?.call(event.eventId) ?? false) {
      return;
    }
    _stock[sourceStockUnitId] = sourceAvailable - 1;
    _stock[targetStockUnitId] = stockFor(targetStockUnitId) + rawActualQty;
    _unpackEffects.add(<String, Object?>{
      'source_stock_unit_id': sourceStockUnitId,
      'target_stock_unit_id': targetStockUnitId,
      'actual_qty': rawActualQty,
    });
  }

  void _applyPurchaseReceived(DomainEvent event) {
    final payload = event.payload;
    final purchaseId = projectionString(payload, 'purchase_id');
    final lines = projectionMapList(payload, 'lines');
    if (lines.isEmpty) {
      throw const FormatException('purchase.received lines must not be empty');
    }
    for (final line in lines) {
      final stockUnitId = projectionString(line, 'stock_unit_id');
      final rawQty = line['qty'];
      if (rawQty is! int) {
        throw const FormatException(
          'purchase.received line qty must be an integer',
        );
      }
      if (rawQty <= 0) {
        throw const FormatException('purchase.received line qty must be > 0');
      }
      _stock[stockUnitId] = stockFor(stockUnitId) + rawQty;
      _purchaseEffects.add(<String, Object?>{
        'purchase_id': purchaseId,
        'stock_unit_id': stockUnitId,
        'qty': rawQty,
      });
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'initial_stock': <String, Object?>{
      for (final entry in _initialStock.entries) entry.key: entry.value,
    },
    'movements': <Object?>[
      for (final list in _movements.values)
        for (final record in list) record.toJson(),
    ],
    'stock_unpacks': <Object?>[for (final effect in _unpackEffects) effect],
    'purchase_receipts': <Object?>[
      for (final effect in _purchaseEffects) effect,
    ],
    'conflicts': <Object?>[
      for (final conflict in _conflicts) conflict.toJson(),
    ],
  };

  factory InventoryProjection.fromJson(Map<String, Object?> json) {
    final initialStockJson = json['initial_stock'];
    final initialStock = <String, num>{};
    if (initialStockJson is Map) {
      for (final entry in initialStockJson.entries) {
        final value = entry.value;
        if (value is num) {
          initialStock[entry.key.toString()] = value;
        }
      }
    }
    final projection = InventoryProjection(initialStock: initialStock);
    final movementsJson = json['movements'];
    if (movementsJson is List) {
      for (final raw in movementsJson) {
        if (raw is! Map) {
          continue;
        }
        final record = StockMovementRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        projection._movements
            .putIfAbsent(record.stockUnitId, () => <StockMovementRecord>[])
            .add(record);
        projection._stock[record.stockUnitId] =
            projection.stockFor(record.stockUnitId) + record.delta;
      }
    }
    final stockUnpacksJson = json['stock_unpacks'];
    if (stockUnpacksJson is List) {
      for (final raw in stockUnpacksJson) {
        if (raw is! Map) {
          continue;
        }
        final effect = Map<String, Object?>.from(raw);
        final source = effect['source_stock_unit_id'];
        final target = effect['target_stock_unit_id'];
        final actualQty = effect['actual_qty'];
        if (source is String && target is String && actualQty is num) {
          projection._unpackEffects.add(effect);
          projection._stock[source] = projection.stockFor(source) - 1;
          projection._stock[target] = projection.stockFor(target) + actualQty;
        }
      }
    }
    final purchaseReceiptsJson = json['purchase_receipts'];
    if (purchaseReceiptsJson is List) {
      for (final raw in purchaseReceiptsJson) {
        if (raw is! Map) {
          continue;
        }
        final effect = Map<String, Object?>.from(raw);
        final stockUnitId = effect['stock_unit_id'];
        final qty = effect['qty'];
        if (stockUnitId is String && qty is num) {
          projection._purchaseEffects.add(effect);
          projection._stock[stockUnitId] =
              projection.stockFor(stockUnitId) + qty;
        }
      }
    }
    final conflictsJson = json['conflicts'];
    if (conflictsJson is List) {
      for (final raw in conflictsJson) {
        if (raw is Map) {
          projection._conflicts.add(
            InventoryConflictRecord.fromJson(Map<String, Object?>.from(raw)),
          );
        }
      }
    }
    return projection;
  }
}
