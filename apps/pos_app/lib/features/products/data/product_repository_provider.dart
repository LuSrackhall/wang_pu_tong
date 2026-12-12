import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';

import 'product_repository.dart';

/// 应用账本数据库上的商品仓储。
///
/// 单机档共用应用支持目录下的同一个 SQLite 账本文件；应用重启后从事件
/// 账本重建投影，保证离线数据不丢。
final productRepositoryProvider = FutureProvider<ProductRepository>((
  Ref ref,
) async {
  final directory = await getApplicationSupportDirectory();
  final database = openLedgerDatabase(
    '${directory.path}/wang_pu_tong_ledger.db',
  );
  ref.onDispose(database.dispose);
  return ProductRepository.open(SqliteEventStore(database));
});
