import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../../app/ledger/ledger_providers.dart';
import 'stock_repository.dart';

/// 业务侧与同步客户端共享的投影存储，确保跨设备同步后业务读取立即可见。
final projectionStoreProvider = FutureProvider<SqliteProjectionStore>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return SqliteProjectionStore(eventStore);
});

/// 应用账本上的库存仓储。
///
/// 与商品等功能共用 [eventStoreProvider] 的同一个账本连接；应用重启后
/// 从事件账本重建投影，保证离线数据不丢。
final stockRepositoryProvider = FutureProvider<StockRepository>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  final projectionStore = await ref.watch(projectionStoreProvider.future);
  return StockRepository.open(eventStore, projectionStore: projectionStore);
});
