import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../../stock/application/stock_controller.dart';
import '../data/product_repository.dart';
import '../data/product_repository_provider.dart';

/// 可售商品（库存单位）目录状态与写操作入口。
class ProductCatalogController extends AsyncNotifier<List<StockUnitRecord>> {
  @override
  Future<List<StockUnitRecord>> build() async {
    final repository = await ref.watch(productRepositoryProvider.future);
    return repository.listStockUnits();
  }

  Future<StockUnitRecord> createStockUnit({
    required String name,
    required String category,
    required String barcode,
    required String unit,
    required Money price,
    num initialStock = 0,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final record = repository.createProduct(
      sku: barcode,
      name: name,
      category: category,
      unit: unit,
      initialPrice: price,
      initialStock: initialStock,
    );
    _reload(repository);
    ref.invalidate(stockProvider);
    _invalidateStockUnit(record);
    ref.invalidate(allStockUnitsProvider);
    return record;
  }

  Future<StockUnitRecord> updateStockUnit({
    required String stockUnitId,
    String? name,
    String? category,
    String? operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final record = repository.updateStockUnit(
      stockUnitId: stockUnitId,
      name: name,
      category: category,
      operatorId: operatorId,
    );
    _reload(repository);
    ref.invalidate(stockProvider);
    _invalidateStockUnit(record);
    ref.invalidate(allStockUnitsProvider);
    return record;
  }

  void _invalidateStockUnit(StockUnitRecord record) {
    ref.invalidate(stockUnitsProvider(record.stockUnitId));
    ref.invalidate(productDetailProvider(record.stockUnitId));
    final String? groupId = record.groupId;
    if (groupId != null) {
      ref.invalidate(stockUnitsProvider(groupId));
    }
  }

  void _reload(ProductRepository repository) {
    state = AsyncData<List<StockUnitRecord>>(repository.listStockUnits());
  }
}

final productCatalogProvider =
    AsyncNotifierProvider<ProductCatalogController, List<StockUnitRecord>>(
      ProductCatalogController.new,
    );

/// 单个可售商品详情（按 stockUnitId 定位）。
final productDetailProvider = FutureProvider.family<ProductDetail?, String>((
  Ref ref,
  String stockUnitId,
) async {
  final repository = await ref.watch(productRepositoryProvider.future);
  return repository.productDetail(stockUnitId);
});
