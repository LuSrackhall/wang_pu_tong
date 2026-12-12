import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/returns_repository.dart';
import '../data/returns_repository_provider.dart';
import '../domain/return_models.dart';

/// 退货与冲正列表状态及写操作入口。
class ReturnsController extends AsyncNotifier<List<SaleReturnView>> {
  @override
  Future<List<SaleReturnView>> build() async {
    final ReturnsRepository repository = await ref.watch(
      returnsRepositoryProvider.future,
    );
    return repository.listSales();
  }

  Future<ReturnAudit> commitReturn({
    required String saleId,
    required Map<String, num> quantities,
    required String refundMethod,
    required String reason,
    required String operatorId,
    required String authorizedBy,
    required String authorizationCode,
  }) async {
    final ReturnsRepository repository = await ref.read(
      returnsRepositoryProvider.future,
    );
    final ReturnAudit audit = repository.commitReturn(
      saleId: saleId,
      quantities: quantities,
      refundMethod: refundMethod,
      reason: reason,
      operatorId: operatorId,
      authorizedBy: authorizedBy,
      authorizationCode: authorizationCode,
    );
    state = AsyncData<List<SaleReturnView>>(repository.listSales());
    return audit;
  }

  Future<SaleVoidAudit> voidSale({
    required String saleId,
    required String reason,
    required String operatorId,
    required String authorizedBy,
    required String authorizationCode,
  }) async {
    final ReturnsRepository repository = await ref.read(
      returnsRepositoryProvider.future,
    );
    final SaleVoidAudit audit = repository.voidSale(
      saleId: saleId,
      reason: reason,
      operatorId: operatorId,
      authorizedBy: authorizedBy,
      authorizationCode: authorizationCode,
    );
    state = AsyncData<List<SaleReturnView>>(repository.listSales());
    return audit;
  }
}

final returnsProvider =
    AsyncNotifierProvider<ReturnsController, List<SaleReturnView>>(
      ReturnsController.new,
      retry: (int retryCount, Object error) => null,
    );

/// 单张收银单的退货视图；退货列表变化时自动重读。
final saleReturnViewProvider = FutureProvider.family<SaleReturnView?, String>((
  Ref ref,
  String saleId,
) async {
  ref.watch(returnsProvider);
  final ReturnsRepository repository = await ref.watch(
    returnsRepositoryProvider.future,
  );
  return repository.saleView(saleId);
});
