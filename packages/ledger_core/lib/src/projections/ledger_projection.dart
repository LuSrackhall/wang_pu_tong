import '../event.dart';
import '../hlc.dart';
import '../money.dart';
import 'inventory_projection.dart';
import 'product_projection.dart';
import 'projection_snapshot.dart';
import 'projection_support.dart';
import 'purchase_projection.dart';
import 'sales_projection.dart';
import 'shift_projection.dart';
import 'stock_unit_projection.dart';
import 'store_settings_projection.dart';

/// 班结视图：班次自身信息 + 销售汇总 + 按现金支付计算的应有现金。
final class ShiftReport {
  const ShiftReport({
    required this.shift,
    required this.sales,
    required this.expectedCash,
  });

  final ShiftRecord shift;
  final SalesSummary sales;

  /// 应有现金 = 开班现金 + 该班次现金净额（现金收银 − 现金退货 − 现金冲正）。
  final Money expectedCash;
}

/// 账本投影聚合。
///
/// 按 HLC 全序重放事件，得到商品/价格历史、库存流水与当前库存、销售汇总
/// （收银/退货/冲正）、班次与日结视图。投影是纯函数式重建结果：相同事件
/// 集合无论输入顺序如何，重建结果都确定一致。
final class LedgerProjection {
  factory LedgerProjection({
    Map<String, num> initialStock = const <String, num>{},
  }) {
    final stockUnits = StockUnitProjection();
    return LedgerProjection._(
      stockUnits: stockUnits,
      products: ProductProjection(stockUnits),
      inventory: InventoryProjection(initialStock: initialStock),
      sales: SalesProjection(),
      shifts: ShiftProjection(),
      purchases: PurchaseProjection(),
      settings: StoreSettingsProjection(),
    );
  }

  LedgerProjection._({
    required this.stockUnits,
    required this.products,
    required this.inventory,
    required this.sales,
    required this.shifts,
    required this.purchases,
    required this.settings,
  }) {
    inventory.isStockUnitDeleted = stockUnits.isDeleted;
    inventory.hasActiveStockUnitPair = stockUnits.hasActivePair;
    stockUnits.inventoryStockFor = (String stockUnitId) =>
        inventory.stockFor(stockUnitId);
    inventory.isStockUnitUnpackSuppressed = stockUnits.isConflictEvent;
  }

  final ProductProjection products;
  final StockUnitProjection stockUnits;
  final InventoryProjection inventory;
  final SalesProjection sales;
  final ShiftProjection shifts;
  final PurchaseProjection purchases;
  final StoreSettingsProjection settings;

  final Set<String> _appliedEventIds = <String>{};
  final Map<String, int> _vector = <String, int>{};

  /// 快照基线向量：这些 seq 已包含在快照状态中，回放时直接跳过。
  final Map<String, int> _baseVector = <String, int>{};
  Hlc? _watermark;
  int _appliedEventCount = 0;

  /// 已应用事件的最大 HLC；空投影返回 null。
  Hlc? get watermark => _watermark;

  /// 已应用事件的版本向量：设备 ID -> 已见最大 seq。
  Map<String, int> get versionVector => Map<String, int>.unmodifiable(_vector);

  /// 已应用的事件数量。
  int get appliedEventCount => _appliedEventCount;

  /// 已应用事件是否存在缺口。
  ///
  /// 以 `版本向量 − 快照基线向量` 作为应已应用的连续事件数上限：存在缺口
  /// 时已应用数量必然小于该值（重复事件按 event_id 去重，不计入数量）。
  bool get hasGaps {
    var expected = 0;
    for (final entry in _vector.entries) {
      expected += entry.value - (_baseVector[entry.key] ?? 0);
    }
    return _appliedEventCount < expected;
  }

  bool hasApplied(String eventId) => _appliedEventIds.contains(eventId);

  /// 应用单个事件。重复 event_id 会被幂等忽略；对于从快照恢复的投影，
  /// 已包含在快照基线向量 `(device_id, seq)` 中的事件跳过，其余低 seq
  /// 的补拉事件仍会应用（快照之后才发现缺口时可回填投影）。
  void apply(DomainEvent event) {
    final baseSeq = _baseVector[event.deviceId] ?? 0;
    if (event.seq <= baseSeq) {
      return;
    }
    if (!_appliedEventIds.add(event.eventId)) {
      return;
    }
    try {
      stockUnits.apply(event);
    } catch (_) {
      _appliedEventIds.remove(event.eventId);
      rethrow;
    }
    inventory.apply(event);
    sales.apply(event);
    shifts.apply(event);
    purchases.apply(event);
    settings.apply(event);
    final currentWatermark = _watermark;
    if (currentWatermark == null || event.hlc.compareTo(currentWatermark) > 0) {
      _watermark = event.hlc;
    }
    final currentSeq = _vector[event.deviceId] ?? 0;
    if (event.seq > currentSeq) {
      _vector[event.deviceId] = event.seq;
    }
    _appliedEventCount++;
  }

  /// 应用一批事件。默认先按 HLC 全序排序，保证任意输入顺序结果一致。
  void applyAll(Iterable<DomainEvent> events, {bool sortByHlc = true}) {
    final list = events.toList(growable: false);
    if (sortByHlc) {
      list.sort(compareDomainEvents);
    }
    for (final event in list) {
      apply(event);
    }
  }

  /// 从零重建投影。
  static LedgerProjection rebuild(
    Iterable<DomainEvent> events, {
    Map<String, num> initialStock = const <String, num>{},
  }) {
    final projection = LedgerProjection(initialStock: initialStock);
    projection.applyAll(events);
    return projection;
  }

  /// 生成当前投影快照。
  LedgerProjectionSnapshot snapshot() => LedgerProjectionSnapshot(
    schemaVersion: LedgerProjectionSnapshot.currentSchemaVersion,
    watermark: _watermark,
    vector: _vector,
    baseVector: _baseVector,
    appliedEventCount: _appliedEventCount,
    state: <String, Object?>{
      'stock_units': stockUnits.toJson(),
      'inventory': inventory.toJson(),
      'sales': sales.toJson(),
      'shifts': shifts.toJson(),
      'purchases': purchases.toJson(),
      'settings': settings.toJson(),
    },
  );

  /// 从快照恢复投影（尚未回放快照水位之后的事件）。
  static LedgerProjection fromSnapshot(LedgerProjectionSnapshot snapshot) {
    Map<String, Object?> section(String key) {
      final value = snapshot.state[key];
      return value is Map
          ? Map<String, Object?>.from(value)
          : <String, Object?>{};
    }

    final stockUnits = StockUnitProjection.fromJson(section('stock_units'));
    final projection = LedgerProjection._(
      products: ProductProjection(stockUnits),
      stockUnits: stockUnits,
      inventory: InventoryProjection.fromJson(section('inventory')),
      sales: SalesProjection.fromJson(section('sales')),
      shifts: ShiftProjection.fromJson(section('shifts')),
      purchases: PurchaseProjection.fromJson(section('purchases')),
      settings: StoreSettingsProjection.fromJson(section('settings')),
    );
    projection._watermark = snapshot.watermark;
    projection._vector.addAll(snapshot.vector);
    projection._baseVector.addAll(snapshot.vector);
    projection._appliedEventCount = snapshot.appliedEventCount;
    final conflictEventIds = projection.inventory.conflicts
        .map((conflict) => conflict.eventId)
        .toSet();
    projection.stockUnits.dropUnpacksByEventIds(conflictEventIds);
    projection.stockUnits.recordConflictEventIds(conflictEventIds);
    return projection;
  }

  /// 回放快照未覆盖的事件，把投影补齐到最新状态。
  ///
  /// 按版本向量与 event_id 幂等去重，低 HLC 的晚到事件也会被应用。
  void catchUp(Iterable<DomainEvent> events) {
    applyAll(events);
  }

  /// 指定班次的班结视图；班次不存在返回 null。
  ShiftReport? shiftReport(String shiftId) {
    final shift = shifts.shift(shiftId);
    if (shift == null) {
      return null;
    }
    final summary = sales.summaryForShift(shiftId);
    final Money cash = summary.paymentTotals['cash'] ?? Money.zero;
    return ShiftReport(
      shift: shift,
      sales: summary,
      expectedCash: shift.openingCash + cash,
    );
  }

  /// 按自然日分组的销售汇总（透传 [SalesProjection.dailySummaries]）。
  Map<String, SalesSummary> dailySummaries({int utcOffsetMinutes = 0}) =>
      sales.dailySummaries(utcOffsetMinutes: utcOffsetMinutes);
}
