import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';

import 'stock_repository.dart';

/// 应用账本数据库上的库存仓储。
///
/// 与商品等单机档功能共用应用支持目录下的同一个 SQLite 账本文件；
/// 应用重启后从事件账本重建投影，保证离线数据不丢。
final stockRepositoryProvider = FutureProvider<StockRepository>((
  Ref ref,
) async {
  final directory = await getApplicationSupportDirectory();
  final database = openLedgerDatabase(
    '${directory.path}/wang_pu_tong_ledger.db',
  );
  ref.onDispose(database.dispose);
  return StockRepository.open(SqliteEventStore(database));
});
