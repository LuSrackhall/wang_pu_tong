import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// 应用唯一的账本数据库连接。
///
/// 所有仓储与报表共享同一个 SQLite 文件与连接，避免多连接锁竞争；
/// 打开后启用 WAL 与 busy_timeout（内存库或不支持的平台忽略失败）。
final ledgerDatabaseProvider = FutureProvider<Database>((Ref ref) async {
  final directory = await getApplicationSupportDirectory();
  final database = openLedgerDatabase(
    '${directory.path}/wang_pu_tong_ledger.db',
  );
  try {
    database.execute('PRAGMA journal_mode=WAL');
  } catch (_) {
    // 内存库或平台不支持 WAL 时保持默认日志模式。
  }
  try {
    database.execute('PRAGMA busy_timeout=5000');
  } catch (_) {
    // busy_timeout 不受支持时忽略，由 SQLite 默认行为兜底。
  }
  ref.onDispose(database.dispose);
  return database;
});

/// 应用共享的事件存储。
final eventStoreProvider = FutureProvider<SqliteEventStore>((Ref ref) async {
  final database = await ref.watch(ledgerDatabaseProvider.future);
  return SqliteEventStore(database);
});
