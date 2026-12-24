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
    ref.invalidate(stockUnitsProvider(record.productId));
    return record;
  }

  Future<List<StockUnitRecord>> updateProduct({
    required String productId,
    String? name,
    String? category,
    bool? active,
    String? operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final record = repository.updateProduct(
      productId: productId,
      name: name,
      category: category,
      active: active,
      operatorId: operatorId,
    );
    _reload(repository);
    ref.invalidate(stockProvider);
    ref.invalidate(stockUnitsProvider(productId));
    return record;
  }

  Future<List<StockUnitRecord>> setActive(
    String productId,
    bool active, {
    String? operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final record = repository.setActive(
      productId,
      active,
      operatorId: operatorId,
    );
    _reload(repository);
    ref.invalidate(stockProvider);
    ref.invalidate(stockUnitsProvider(productId));
    return record;
  }

  void _reload(ProductRepository repository) {
    state = AsyncData<List<StockUnitRecord>>(repository.listStockUnits());
  }
}

final productCatalogProvider =
    AsyncNotifierProvider<ProductCatalogController, List<StockUnitRecord>>(
      ProductCatalogController.new,
    );

/// 单个商品详情；商品列表变化时自动重读投影。
final productDetailProvider = FutureProvider.family<ProductDetail?, String>((
  Ref ref,
  String productId,
) async {
  ref.watch(productCatalogProvider);
  final repository = await ref.watch(productRepositoryProvider.future);
  return repository.productDetail(productId);
});
