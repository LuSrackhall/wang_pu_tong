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
    required String productId,
    required StockDirection direction,
    required num qty,
    String? formId,
    required String operatorId,
    required String authorizedBy,
    required String authorizationCode,
    String? reason,
    String reference = '',
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.recordMovement(
      productId: productId,
      direction: direction,
      qty: qty,
      formId: formId,
      operatorId: operatorId,
      authorizedBy: authorizedBy,
      authorizationCode: authorizationCode,
      reason: reason,
      reference: reference,
    );
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    return record;
  }

  Future<StockMovementRecord> recordStocktake({
    required String productId,
    required List<StockMovementLine> entries,
    required String operatorId,
    required String authorizedBy,
    required String authorizationCode,
    String? reason,
    String reference = '',
  }) async {
    final repository = await ref.read(stockRepositoryProvider.future);
    final record = repository.recordStocktake(
      productId: productId,
      entries: entries,
      operatorId: operatorId,
      authorizedBy: authorizedBy,
      authorizationCode: authorizationCode,
      reason: reason,
      reference: reference,
    );
    state = AsyncData<List<StockItem>>(repository.listStockItems());
    return record;
  }
}

final stockProvider = AsyncNotifierProvider<StockController, List<StockItem>>(
  StockController.new,
);

/// 单个商品的库存视图；库存列表变化时自动重读投影。
final stockItemProvider = FutureProvider.family<StockItem?, String>((
  Ref ref,
  String productId,
) async {
  ref.watch(stockProvider);
  final repository = await ref.watch(stockRepositoryProvider.future);
  return repository.stockItem(productId);
});

/// 单个商品的库存流水（按发生顺序升序）。
final stockMovementsProvider =
    FutureProvider.family<List<StockMovementRecord>, String>((
      Ref ref,
      String productId,
    ) async {
      ref.watch(stockProvider);
      final repository = await ref.watch(stockRepositoryProvider.future);
      return repository.movementsFor(productId);
    });
