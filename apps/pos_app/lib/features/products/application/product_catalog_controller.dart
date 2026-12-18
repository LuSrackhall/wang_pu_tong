import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../data/product_repository.dart';
import '../data/product_repository_provider.dart';

/// 商品目录状态与写操作入口。
class ProductCatalogController extends AsyncNotifier<List<ProductRecord>> {
  @override
  Future<List<ProductRecord>> build() async {
    final repository = await ref.watch(productRepositoryProvider.future);
    return repository.listProducts();
  }

  Future<ProductRecord> createProduct({
    required String sku,
    required String name,
    required String category,
    required String unit,
    required Money initialPrice,
    num initialStock = 0,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final product = repository.createProduct(
      sku: sku,
      name: name,
      category: category,
      unit: unit,
      initialPrice: initialPrice,
      initialStock: initialStock,
    );
    _reload(repository);
    return product;
  }

  Future<ProductRecord> updateProduct({
    required String productId,
    required String sku,
    required String name,
    required String category,
    required String unit,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final product = repository.updateProduct(
      productId: productId,
      sku: sku,
      name: name,
      category: category,
      unit: unit,
    );
    _reload(repository);
    return product;
  }

  Future<ProductRecord> setActive(String productId, bool active) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final product = repository.setActive(productId, active);
    _reload(repository);
    return product;
  }

  Future<ProductRecord> changePrice({
    required String productId,
    required Money newPrice,
    required String operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final product = repository.changePrice(
      productId: productId,
      newPrice: newPrice,
      operatorId: operatorId,
    );
    _reload(repository);
    return product;
  }

  void _reload(ProductRepository repository) {
    state = AsyncData<List<ProductRecord>>(repository.listProducts());
  }
}

final productCatalogProvider =
    AsyncNotifierProvider<ProductCatalogController, List<ProductRecord>>(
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
