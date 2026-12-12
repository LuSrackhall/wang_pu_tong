import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/ledger/ledger_providers.dart';
import 'product_repository.dart';

/// 应用账本上的商品仓储。
///
/// 单机档共用 [eventStoreProvider] 提供的同一个 SQLite 账本连接；
/// 应用重启后从事件账本重建投影，保证离线数据不丢。
final productRepositoryProvider = FutureProvider<ProductRepository>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return ProductRepository.open(eventStore);
});
