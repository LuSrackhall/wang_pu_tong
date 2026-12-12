import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';

import 'checkout_repository.dart';

/// 应用账本数据库上的收银仓储。
///
/// 与商品模块共用同一个应用支持目录账本文件；所有收银数据直接写入本地
/// SQLite，断网不影响收银流程。
final checkoutRepositoryProvider = FutureProvider<CheckoutRepository>((
  Ref ref,
) async {
  final directory = await getApplicationSupportDirectory();
  final database = openLedgerDatabase(
    '${directory.path}/wang_pu_tong_ledger.db',
  );
  ref.onDispose(database.dispose);
  return CheckoutRepository.open(SqliteEventStore(database));
}, retry: (int retryCount, Object error) => null);
