import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/ledger/ledger_providers.dart';
import 'stock_repository.dart';

/// 应用账本上的库存仓储。
///
/// 与商品等功能共用 [eventStoreProvider] 的同一个账本连接；应用重启后
/// 从事件账本重建投影，保证离线数据不丢。
final stockRepositoryProvider = FutureProvider<StockRepository>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return StockRepository.open(eventStore);
});
