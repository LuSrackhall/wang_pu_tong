import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';

import 'returns_repository.dart';

/// 应用账本数据库上的退货与冲正仓储。
///
/// 与收银、商品等功能共用应用支持目录下的同一个 SQLite 账本文件；
/// 应用重启后从事件账本重建投影，退货与冲正记录不会丢失。
final returnsRepositoryProvider = FutureProvider<ReturnsRepository>((
  Ref ref,
) async {
  final directory = await getApplicationSupportDirectory();
  final database = openLedgerDatabase(
    '${directory.path}/wang_pu_tong_ledger.db',
  );
  ref.onDispose(database.dispose);
  return ReturnsRepository.open(SqliteEventStore(database));
});
