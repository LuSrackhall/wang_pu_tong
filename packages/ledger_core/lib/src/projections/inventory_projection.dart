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
    required this.productId,
    required this.direction,
    required this.qty,
    required this.delta,
    required this.reason,
    required this.reference,
    required this.eventId,
    required this.hlc,
    required this.occurredAt,
    this.formId,
    this.formNameSnapshot,
    this.formPathSnapshot,
    this.leafQtySnapshot,
    this.leafQty,
  });

  final String movementId;
  final String productId;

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

  /// 包装形态快照五字段（旧事件无快照时为 null）。
  final String? formId;
  final String? formNameSnapshot;
  final List<String>? formPathSnapshot;
  final int? leafQtySnapshot;
  final num? leafQty;

  Map<String, Object?> toJson() => <String, Object?>{
    'movement_id': movementId,
    'product_id': productId,
    'direction': direction,
    'qty': qty,
    'delta': delta,
    'reason': reason,
    'reference': reference,
    'event_id': eventId,
    'hlc': hlc.toJson(),
    'occurred_at': occurredAt.toUtc().toIso8601String(),
    if (formId != null) 'form_id': formId,
    if (formNameSnapshot != null) 'form_name_snapshot': formNameSnapshot,
    if (formPathSnapshot != null) 'form_path_snapshot': formPathSnapshot,
    if (leafQtySnapshot != null) 'leaf_qty_snapshot': leafQtySnapshot,
    if (leafQty != null) 'leaf_qty': leafQty,
  };

  factory StockMovementRecord.fromJson(Map<String, Object?> json) {
    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('stock movement hlc must be a map');
    }
    final rawFormId = json['form_id'];
    final rawFormName = json['form_name_snapshot'];
    final rawFormPath = json['form_path_snapshot'];
    final rawLeafQtySnapshot = json['leaf_qty_snapshot'];
    final rawLeafQty = json['leaf_qty'];
    return StockMovementRecord(
      movementId: projectionString(json, 'movement_id'),
      productId: projectionString(json, 'product_id'),
      direction: projectionString(json, 'direction'),
      qty: projectionNumber(json, 'qty'),
      delta: projectionNumber(json, 'delta'),
      reason: projectionString(json, 'reason'),
      reference: projectionString(json, 'reference'),
      eventId: projectionString(json, 'event_id'),
      hlc: Hlc.fromJson(Map<String, Object?>.from(hlcJson)),
      occurredAt: DateTime.parse(projectionString(json, 'occurred_at')).toUtc(),
      formId: rawFormId is String ? rawFormId : null,
      formNameSnapshot: rawFormName is String ? rawFormName : null,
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
}

/// 库存流水与当前库存投影。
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

  Map<String, num> get initialStock =>
      Map<String, num>.unmodifiable(_initialStock);

  Map<String, num> get stockLevels => Map<String, num>.unmodifiable(_stock);

  num initialStockFor(String productId) => _initialStock[productId] ?? 0;

  num stockFor(String productId) => _stock[productId] ?? 0;

  List<StockMovementRecord> movementsFor(String productId) =>
      List<StockMovementRecord>.unmodifiable(
        _movements[productId] ?? const <StockMovementRecord>[],
      );

  List<StockMovementRecord> get allMovements =>
      List<StockMovementRecord>.unmodifiable(<StockMovementRecord>[
        for (final list in _movements.values) ...list,
      ]);

  void apply(DomainEvent event) {
    if (event.type != 'stock.moved') {
      return;
    }
    final payload = event.payload;
    final productId = projectionString(payload, 'product_id');
    final direction = projectionString(payload, 'direction');
    final qty = projectionNumber(payload, 'qty');
    final current = stockFor(productId);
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
    final rawFormId = payload['form_id'];
    final rawFormName = payload['form_name_snapshot'];
    final rawFormPath = payload['form_path_snapshot'];
    final rawLeafQtySnapshot = payload['leaf_qty_snapshot'];
    final rawLeafQty = payload['leaf_qty'];
    final record = StockMovementRecord(
      movementId: projectionString(payload, 'movement_id'),
      productId: productId,
      direction: direction,
      qty: qty,
      delta: delta,
      reason: projectionString(payload, 'reason'),
      reference: projectionString(payload, 'reference'),
      eventId: event.eventId,
      hlc: event.hlc,
      occurredAt: event.occurredAt,
      formId: rawFormId is String ? rawFormId : null,
      formNameSnapshot: rawFormName is String ? rawFormName : null,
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
    _movements
        .putIfAbsent(productId, () => <StockMovementRecord>[])
        .add(record);
    _stock[productId] = current + delta;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'initial_stock': <String, Object?>{
      for (final entry in _initialStock.entries) entry.key: entry.value,
    },
    'movements': <Object?>[
      for (final list in _movements.values)
        for (final record in list) record.toJson(),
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
            .putIfAbsent(record.productId, () => <StockMovementRecord>[])
            .add(record);
        projection._stock[record.productId] =
            projection.stockFor(record.productId) + record.delta;
      }
    }
    return projection;
  }
}
