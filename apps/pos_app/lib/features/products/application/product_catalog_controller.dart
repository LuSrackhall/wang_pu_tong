import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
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

  Future<ProductRecord> updateProductInfo({
    required String productId,
    required String name,
    required String category,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final product = repository.updateProduct(
      productId: productId,
      name: name,
      category: category,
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

  Future<ProductRecord> createProductWithPackaging({
    required String name,
    String category = '',
    required List<PackagingFormDraft> forms,
    num initialStock = 0,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final product = repository.createProductWithPackaging(
      name: name,
      category: category,
      forms: forms,
      initialStock: initialStock,
    );
    _reload(repository);
    return product;
  }

  Future<PackagingFormRecord> createPackagingForm({
    required String productId,
    required String name,
    required Money initialPrice,
    String? operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final form = repository.createPackagingForm(
      productId: productId,
      name: name,
      initialPrice: initialPrice,
      operatorId: operatorId,
    );
    _reload(repository);
    return form;
  }

  Future<PackagingFormRecord> updatePackagingForm({
    required String formId,
    String? name,
    bool? active,
    String? operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final form = repository.updatePackagingForm(
      formId: formId,
      name: name,
      active: active,
      operatorId: operatorId,
    );
    _reload(repository);
    return form;
  }

  Future<PackagingFormRecord> deactivatePackagingForm({
    required String formId,
    String? reason,
    String? operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final form = repository.deactivatePackagingForm(
      formId: formId,
      reason: reason,
      operatorId: operatorId,
    );
    _reload(repository);
    return form;
  }

  Future<PackagingEdgeRecord> createPackagingEdge({
    required String parentFormId,
    required String childFormId,
    required int qty,
    String? operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final edge = repository.createPackagingEdge(
      parentFormId: parentFormId,
      childFormId: childFormId,
      qty: qty,
      operatorId: operatorId,
    );
    _reload(repository);
    return edge;
  }

  Future<PackagingEdgeRecord> updatePackagingEdge({
    required String edgeId,
    required int qty,
    String? operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final edge = repository.updatePackagingEdge(
      edgeId: edgeId,
      qty: qty,
      operatorId: operatorId,
    );
    _reload(repository);
    return edge;
  }

  Future<PackagingEdgeRecord> removePackagingEdge({
    required String edgeId,
    String? reason,
    String? operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final edge = repository.removePackagingEdge(
      edgeId: edgeId,
      reason: reason,
      operatorId: operatorId,
    );
    _reload(repository);
    return edge;
  }

  Future<BarcodeBindingRecord> addBarcodeBinding({
    required String formId,
    required String barcode,
    String? operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final binding = repository.addBarcodeBinding(
      formId: formId,
      barcode: barcode,
      operatorId: operatorId,
    );
    _reload(repository);
    return binding;
  }

  Future<BarcodeBindingRecord> removeBarcodeBinding({
    required String bindingId,
    String? reason,
    String? operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final binding = repository.removeBarcodeBinding(
      bindingId: bindingId,
      reason: reason,
      operatorId: operatorId,
    );
    _reload(repository);
    return binding;
  }

  Future<PackagingFormRecord> changeFormPrice({
    required String formId,
    required Money newPrice,
    required String operatorId,
  }) async {
    final repository = await ref.read(productRepositoryProvider.future);
    final form = repository.changeFormPrice(
      formId: formId,
      newPrice: newPrice,
      operatorId: operatorId,
    );
    _reload(repository);
    return form;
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

/// 商品列表搜索词（形态名 / 条码 / 商品名）。
final productSearchQueryProvider = StateProvider<String>((Ref ref) => '');

/// 按形态名 / 条码 / 商品名搜索商品。
final productSearchProvider =
    FutureProvider.family<List<ProductRecord>, String>((
      Ref ref,
      String query,
    ) async {
      ref.watch(productCatalogProvider);
      final repository = await ref.watch(productRepositoryProvider.future);
      return repository.searchProducts(query);
    });
