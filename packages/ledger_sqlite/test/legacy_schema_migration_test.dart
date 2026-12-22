import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

/// v4 时代（W1–W4 包装形态模型）的旧投影表结构。
///
/// 关键差异：projection_stock_movements 只有 product_id、没有 stock_unit_id，
/// 也没有 projection_stock_units 等 v5 新表。
void _seedLegacyV4Database(Database db) {
  migrateLedgerDatabase(db, targetVersion: 1);
  db.userVersion = 4;
  db.execute('''
CREATE TABLE IF NOT EXISTS projection_stock_movements (
  event_id TEXT NOT NULL PRIMARY KEY,
  movement_id TEXT NOT NULL,
  product_id TEXT NOT NULL,
  direction TEXT NOT NULL,
  qty REAL NOT NULL,
  delta REAL NOT NULL,
  reason TEXT NOT NULL,
  reference TEXT NOT NULL,
  form_id TEXT,
  form_name_snapshot TEXT,
  form_path_snapshot_json TEXT,
  leaf_qty_snapshot INTEGER,
  leaf_qty REAL,
  occurred_at_ms INTEGER NOT NULL,
  hlc_physical INTEGER NOT NULL,
  hlc_logical INTEGER NOT NULL,
  hlc_device_id TEXT NOT NULL
) WITHOUT ROWID
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_projection_stock_movements_product '
    'ON projection_stock_movements (product_id, hlc_physical, hlc_logical, hlc_device_id)',
  );
  db.execute('''
CREATE TABLE IF NOT EXISTS projection_packaging_forms (
  form_id TEXT NOT NULL PRIMARY KEY,
  product_id TEXT NOT NULL,
  name TEXT NOT NULL,
  active INTEGER NOT NULL,
  price_cents INTEGER NOT NULL,
  price_version_physical INTEGER,
  price_version_logical INTEGER,
  price_version_device_id TEXT,
  created_event_id TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL,
  last_hlc_physical INTEGER,
  last_hlc_logical INTEGER,
  last_hlc_device_id TEXT
) WITHOUT ROWID
''');
  db.execute(
    "INSERT INTO ledger_meta (key, value) VALUES ('store_id', 'local-store')",
  );
  db.execute(
    "INSERT INTO ledger_meta (key, value) VALUES ('device_id', 'device-a')",
  );
}

void main() {
  test('v4 旧库升级 v5：旧 projection_stock_movements 缺 stock_unit_id 会报错，迁移自动重置后可开库', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    _seedLegacyV4Database(db);

    // 复现：在旧表上执行 v5 _ensureSchema 的同款索引语句 →
    // no such column: stock_unit_id。
    expect(
      () => db.execute(
        'CREATE INDEX IF NOT EXISTS idx_projection_stock_movements_stock_unit '
        'ON projection_stock_movements (stock_unit_id, hlc_physical, hlc_logical, hlc_device_id)',
      ),
      throwsA(isA<SqliteException>()),
    );

    // 走真实开库路径：SqliteEventStore 构造 → migrateLedgerDatabase → 自动重置。
    final store = SqliteEventStore(db);
    expect(db.userVersion, ledgerSchemaVersion);
    expect(store.count(), 0);

    // SqliteProjectionStore 构造时 _ensureSchema 不再被旧表卡住。
    final projectionStore = SqliteProjectionStore(store);
    expect(projectionStore.isBuilt, isFalse);
    expect(projectionStore.rebuild().appliedEventCount, 0);

    final columns = db
        .select('PRAGMA table_info(projection_stock_movements)')
        .map((row) => row['name'] as String)
        .toSet();
    expect(columns, contains('stock_unit_id'));
    expect(columns, isNot(contains('product_id')));
    expect(
      db.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'projection_packaging_forms'",
      ),
      isEmpty,
    );
    expect(
      db.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'projection_stock_units'",
      ),
      isNotEmpty,
    );
  });

  test('v4 旧库重置后再次 migrateLedgerDatabase 幂等', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    _seedLegacyV4Database(db);

    SqliteEventStore(db);
    expect(db.userVersion, ledgerSchemaVersion);
    expect(() => migrateLedgerDatabase(db), returnsNormally);
    expect(db.userVersion, ledgerSchemaVersion);
  });
}
