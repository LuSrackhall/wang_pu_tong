import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../data/stock_repository.dart';
import '../data/stock_repository_provider.dart';

/// 库存视图状态与写操作入口。
class StockController extends AsyncNotifier<List<StockItem>> {
  @override
  Future<List<StockItem>> build() async {
    final repository = await ref.watch(stockRepositoryProvider.future);
    return repository.listStockItems();
  }

  Future<StockMovementRecord> recordMovement({
    required String stockUnitId,
    required StockDirection direction,
    required num qty,
    required String operatorId,
    required String authorizedBy,
    required String authorizationCode,
    String? reason,
    String reference = '',
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.recordMovement(
      stockUnitId: stockUnitId,
      direction: direction,
      qty: qty,
      operatorId: operatorId,
      authorizedBy: authorizedBy,
      authorizationCode: authorizationCode,
      reason: reason,
      reference: reference,
    );
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    return record;
  }

  Future<StockUnpackRecord> recordStockUnpack({
    required String sourceStockUnitId,
    required String targetStockUnitId,
    required int actualQty,
    required String operatorId,
    String authorizedBy = '',
    String authorizationCode = '',
    String? note,
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.recordStockUnpack(
      sourceStockUnitId: sourceStockUnitId,
      targetStockUnitId: targetStockUnitId,
      actualQty: actualQty,
      operatorId: operatorId,
      authorizedBy: authorizedBy,
      authorizationCode: authorizationCode,
      note: note,
    );
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    ref.invalidate(stockUnpacksProvider);
    return record;
  }

  Future<StockUnitRecord> createStockUnit({
    required String barcode,
    required String unit,
    required int priceCents,
    String? name,
    String? category,
    String? operatorId,
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.createStockUnit(
      barcode: barcode,
      unit: unit,
      priceCents: priceCents,
      name: name,
      category: category,
      operatorId: operatorId,
    );
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    _invalidateStockUnitIdentity(record);
    ref.invalidate(allStockUnitsProvider);
    return record;
  }

  Future<StockUnitRecord> updateStockUnit({
    required String stockUnitId,
    String? name,
    String? category,
    String? barcode,
    String? unit,
    int? priceCents,
    String? operatorId,
    DateTime? effectiveAt,
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.updateStockUnit(
      stockUnitId: stockUnitId,
      name: name,
      category: category,
      barcode: barcode,
      unit: unit,
      priceCents: priceCents,
      operatorId: operatorId,
      effectiveAt: effectiveAt,
    );
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    _invalidateStockUnitIdentity(record);
    ref.invalidate(allStockUnitsProvider);
    return record;
  }

  Future<StockUnitRecord> deactivateStockUnit(
    String stockUnitId, {
    String? reason,
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.deactivateStockUnit(stockUnitId, reason: reason);
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    _invalidateStockUnitIdentity(record);
    ref.invalidate(allStockUnitsProvider);
    ref.invalidate(allStockUnitPairsProvider);
    return record;
  }

  Future<StockUnitRecord> activateStockUnit(String stockUnitId) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.activateStockUnit(stockUnitId);
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    _invalidateStockUnitIdentity(record);
    ref.invalidate(allStockUnitsProvider);
    ref.invalidate(allStockUnitPairsProvider);
    return record;
  }

  Future<void> deleteStockUnit(
    String stockUnitId, {
    String reason = '误建/录入错误',
    String? operatorId,
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    repository.deleteStockUnit(
      stockUnitId,
      reason: reason,
      operatorId: operatorId,
    );
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    ref.invalidate(stockUnitsProvider);
    ref.invalidate(allStockUnitsProvider);
    ref.invalidate(stockUnitPairsProvider);
    ref.invalidate(allStockUnitPairsProvider);
  }

  Future<List<StockUnitRecord>> createStockUnitGroup(
    List<String> stockUnitIds, {
    String? operatorId,
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.createStockUnitGroup(
      stockUnitIds,
      operatorId: operatorId,
    );
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    for (final unit in record) {
      _invalidateStockUnitIdentity(unit);
    }
    ref.invalidate(allStockUnitsProvider);
    return record;
  }

  Future<List<StockUnitRecord>> joinStockUnitGroup({
    required String stockUnitId,
    required String otherStockUnitId,
    String? operatorId,
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.joinStockUnitGroup(
      stockUnitId: stockUnitId,
      otherStockUnitId: otherStockUnitId,
      operatorId: operatorId,
    );
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    for (final unit in record) {
      _invalidateStockUnitIdentity(unit);
    }
    ref.invalidate(allStockUnitsProvider);
    return record;
  }

  Future<StockUnitPairRecord> createStockUnitPair({
    required String sourceStockUnitId,
    required String targetStockUnitId,
    String? operatorId,
    String? pairId,
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.createStockUnitPair(
      sourceStockUnitId: sourceStockUnitId,
      targetStockUnitId: targetStockUnitId,
      operatorId: operatorId,
      pairId: pairId,
    );
    _invalidatePairIdentity(repository, record);
    ref.invalidate(allStockUnitPairsProvider);
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    return record;
  }

  Future<StockUnitPairRecord> removeStockUnitPair({
    required String pairId,
    String? reason,
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.removeStockUnitPair(
      pairId: pairId,
      reason: reason,
    );
    _invalidatePairIdentity(repository, record);
    ref.invalidate(allStockUnitPairsProvider);
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    return record;
  }

  Future<PurchaseRecord> recordPurchase({
    required List<PurchaseLine> lines,
    int? totalPaidCents,
    String? note,
    required String operatorId,
    required String authorizedBy,
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.recordPurchase(
      lines: lines,
      totalPaidCents: totalPaidCents,
      note: note,
      operatorId: operatorId,
      authorizedBy: authorizedBy,
    );
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    return record;
  }

  Future<void> setCostAccountingEnabled(bool enabled) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    repository.setCostAccountingEnabled(enabled);
    state = AsyncData<List<StockItem>>(repository.listStockItems());
  }

  void _invalidateStockUnitIdentity(StockUnitRecord record) {
    ref.invalidate(stockUnitsProvider(record.stockUnitId));
    ref.invalidate(stockUnitPairsProvider(record.stockUnitId));
    final String? groupId = record.groupId;
    if (groupId != null) {
      ref.invalidate(stockUnitsProvider(groupId));
      ref.invalidate(stockUnitPairsProvider(groupId));
    }
  }

  void _invalidatePairIdentity(
    StockRepository repository,
    StockUnitPairRecord record,
  ) {
    final String? groupId = repository
        .stockItem(record.sourceStockUnitId)
        ?.stockUnit
        .groupId;
    if (groupId != null) {
      ref.invalidate(stockUnitPairsProvider(groupId));
    }
    ref.invalidate(stockUnitPairsProvider(record.sourceStockUnitId));
    ref.invalidate(stockUnitPairsProvider(record.targetStockUnitId));
  }
}

final stockProvider = AsyncNotifierProvider<StockController, List<StockItem>>(
  StockController.new,
);

/// 成本核算可选模块是否启用（`cost_accounting_enabled`，默认 false）。
final costAccountingEnabledProvider = FutureProvider<bool>((Ref ref) async {
  ref.watch(stockProvider);
  final repository = await ref.watch(stockRepositoryProvider.future);
  return repository.costAccountingEnabled;
});

/// 成本核算可选模块的只读汇总。
final costAccountingSummaryProvider = FutureProvider<CostAccountingSummary>((
  Ref ref,
) async {
  ref.watch(stockProvider);
  final repository = await ref.watch(stockRepositoryProvider.future);
  return repository.costAccountingSummary();
});

/// 单个库存单位的库存视图；库存列表变化时自动重读投影。
final stockItemProvider = FutureProvider.family<StockItem?, String>((
  Ref ref,
  String stockUnitId,
) async {
  ref.watch(stockProvider);
  final repository = await ref.watch(stockRepositoryProvider.future);
  return repository.stockItem(stockUnitId);
});

/// 单个库存单位的库存流水（按发生顺序升序）。
final stockMovementsProvider =
    FutureProvider.family<List<StockMovementRecord>, String>((
      Ref ref,
      String stockUnitId,
    ) async {
      ref.watch(stockProvider);
      final repository = await ref.watch(stockRepositoryProvider.future);
      return repository.movementsFor(stockUnitId);
    });

/// 指定同款组（groupId）或库存单位（stockUnitId）下的库存单位列表。
final stockUnitsProvider = FutureProvider.family<List<StockUnitRecord>, String>(
  (Ref ref, String groupIdOrStockUnitId) async {
    final repository = await ref.watch(stockRepositoryProvider.future);
    return repository.listStockUnits(
      groupId: groupIdOrStockUnitId,
      stockUnitId: groupIdOrStockUnitId,
    );
  },
);

/// 指定库存单位相关的拆箱单列表。
final stockUnpacksProvider =
    FutureProvider.family<List<StockUnpackRecord>, String>((
      Ref ref,
      String stockUnitId,
    ) async {
      ref.watch(stockProvider);
      final repository = await ref.watch(stockRepositoryProvider.future);
      return repository.stockUnpacksFor(stockUnitId);
    });

/// 全店规格列表，供「添加规格」从已有规格选择。
final allStockUnitsProvider = FutureProvider<List<StockUnitRecord>>((
  Ref ref,
) async {
  final repository = await ref.watch(stockRepositoryProvider.future);
  final list = repository.listStockUnits().toList(growable: false)
    ..sort((a, b) {
      final group = (a.groupId ?? a.stockUnitId).compareTo(
        b.groupId ?? b.stockUnitId,
      );
      if (group != 0) return group;
      final barcode = a.barcode.compareTo(b.barcode);
      if (barcode != 0) return barcode;
      return a.unit.compareTo(b.unit);
    });
  return list;
});

/// 指定同款组（groupId）或库存单位（stockUnitId）下的可拆配对列表。
final stockUnitPairsProvider =
    FutureProvider.family<List<StockUnitPairRecord>, String>((
      Ref ref,
      String groupIdOrStockUnitId,
    ) async {
      final repository = await ref.watch(stockRepositoryProvider.future);
      return repository.listStockUnitPairs(
        groupId: groupIdOrStockUnitId,
        stockUnitId: groupIdOrStockUnitId,
      );
    });

/// 全店可拆配对列表。
final allStockUnitPairsProvider = FutureProvider<List<StockUnitPairRecord>>((
  Ref ref,
) async {
  final repository = await ref.watch(stockRepositoryProvider.future);
  return repository.listStockUnitPairs();
});

/// 指定规格相关的库存冲突记录（拆箱单未生效）。
final inventoryConflictsProvider =
    FutureProvider.family<List<InventoryConflictRecord>, String>((
      Ref ref,
      String stockUnitId,
    ) async {
      ref.watch(stockProvider);
      ref.watch(stockRepositoryProvider);
      final repository = await ref.watch(stockRepositoryProvider.future);
      return repository.listInventoryConflicts(stockUnitId: stockUnitId);
    });
