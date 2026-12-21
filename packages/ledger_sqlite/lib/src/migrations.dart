import 'package:sqlite3/sqlite3.dart';

/// 账本数据库当前 schema 版本，存储在 SQLite 的 `user_version` pragma 中。
const int ledgerSchemaVersion = 4;

const List<String> _migrationV1 = <String>[
  '''
CREATE TABLE IF NOT EXISTS events (
  event_id TEXT NOT NULL PRIMARY KEY,
  store_id TEXT NOT NULL,
  device_id TEXT NOT NULL,
  seq INTEGER NOT NULL,
  type TEXT NOT NULL,
  schema_version INTEGER NOT NULL,
  hlc_physical INTEGER NOT NULL,
  hlc_logical INTEGER NOT NULL,
  occurred_at_ms INTEGER NOT NULL,
  received_at_ms INTEGER NOT NULL,
  payload_json TEXT NOT NULL,
  UNIQUE (device_id, seq)
) WITHOUT ROWID
''',
  'CREATE INDEX IF NOT EXISTS idx_events_hlc ON events (hlc_physical, hlc_logical, device_id)',
  'CREATE INDEX IF NOT EXISTS idx_events_received ON events (received_at_ms)',
  '''
CREATE TABLE IF NOT EXISTS ledger_meta (
  key TEXT NOT NULL PRIMARY KEY,
  value TEXT NOT NULL
) WITHOUT ROWID
''',
  '''
CREATE TABLE IF NOT EXISTS import_batches (
  batch_id TEXT NOT NULL PRIMARY KEY,
  source TEXT NOT NULL,
  imported_at_ms INTEGER NOT NULL,
  event_count INTEGER NOT NULL,
  duplicate_count INTEGER NOT NULL,
  content_hash TEXT
) WITHOUT ROWID
''',
];

const List<String> _migrationV2 = <String>[
  '''
CREATE TABLE IF NOT EXISTS snapshots (
  snapshot_id TEXT NOT NULL PRIMARY KEY,
  projection TEXT NOT NULL,
  hlc_physical INTEGER NOT NULL,
  hlc_logical INTEGER NOT NULL,
  hlc_device_id TEXT NOT NULL,
  vector_json TEXT NOT NULL,
  schema_version INTEGER NOT NULL,
  content_hash TEXT NOT NULL,
  state_json TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL
) WITHOUT ROWID
''',
  'CREATE INDEX IF NOT EXISTS idx_snapshots_projection_hlc ON snapshots (projection, hlc_physical, hlc_logical, hlc_device_id)',
  'CREATE INDEX IF NOT EXISTS idx_import_batches_imported ON import_batches (imported_at_ms)',
];

const List<String> _migrationV3 = <String>[
  '''
CREATE TABLE IF NOT EXISTS sync_streams (
  device_id TEXT NOT NULL PRIMARY KEY,
  contiguous_seq INTEGER NOT NULL DEFAULT 0
) WITHOUT ROWID
''',
  '''
CREATE TABLE IF NOT EXISTS sync_gaps (
  device_id TEXT NOT NULL,
  start_seq INTEGER NOT NULL,
  end_seq INTEGER NOT NULL,
  PRIMARY KEY (device_id, start_seq)
) WITHOUT ROWID
''',
];

const List<String> _migrationV4 = <String>[
  '''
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
''',
  'CREATE INDEX IF NOT EXISTS idx_projection_packaging_forms_product ON projection_packaging_forms (product_id)',
  '''
CREATE TABLE IF NOT EXISTS projection_packaging_edges (
  edge_id TEXT NOT NULL PRIMARY KEY,
  parent_form_id TEXT NOT NULL,
  child_form_id TEXT NOT NULL,
  qty INTEGER NOT NULL,
  removed INTEGER NOT NULL,
  created_event_id TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL,
  last_hlc_physical INTEGER,
  last_hlc_logical INTEGER,
  last_hlc_device_id TEXT
) WITHOUT ROWID
''',
  'CREATE INDEX IF NOT EXISTS idx_projection_packaging_edges_parent ON projection_packaging_edges (parent_form_id)',
  'CREATE INDEX IF NOT EXISTS idx_projection_packaging_edges_child ON projection_packaging_edges (child_form_id)',
  '''
CREATE TABLE IF NOT EXISTS projection_barcode_bindings (
  binding_id TEXT NOT NULL PRIMARY KEY,
  barcode TEXT NOT NULL,
  form_id TEXT NOT NULL,
  removed INTEGER NOT NULL,
  created_event_id TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL,
  last_hlc_physical INTEGER,
  last_hlc_logical INTEGER,
  last_hlc_device_id TEXT
) WITHOUT ROWID
''',
  'CREATE INDEX IF NOT EXISTS idx_projection_barcode_bindings_barcode ON projection_barcode_bindings (barcode)',
];

/// v4 的列级迁移：投影表可能尚未建立（全新库只建了事件表），需按表存在
/// 与否分别处理；只加列，不改写任何 events 行。
void _migrationV4Columns(Database db) {
  final tableNames = db
      .select("SELECT name FROM sqlite_master WHERE type = 'table'")
      .map((row) => row['name'] as String)
      .toSet();

  void addColumnIfMissing(String table, String column, String definition) {
    if (!tableNames.contains(table)) return;
    final columns = db
        .select('PRAGMA table_info($table)')
        .map((row) => row['name'] as String)
        .toSet();
    if (!columns.contains(column)) {
      db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  addColumnIfMissing('projection_price_history', 'form_id', 'TEXT');
  addColumnIfMissing('projection_stock_movements', 'form_id', 'TEXT');
  addColumnIfMissing(
    'projection_stock_movements',
    'form_name_snapshot',
    'TEXT',
  );
  addColumnIfMissing(
    'projection_stock_movements',
    'form_path_snapshot_json',
    'TEXT',
  );
  addColumnIfMissing(
    'projection_stock_movements',
    'leaf_qty_snapshot',
    'INTEGER',
  );
  addColumnIfMissing('projection_stock_movements', 'leaf_qty', 'REAL');
}

/// 应用待执行的 schema 迁移，可安全重复调用。
///
/// [targetVersion] 默认迁移到最新版本；测试和排查时可只迁移到指定版本。
/// 迁移在一个事务内完成，任一步失败都会回滚，保证不丢数据。
void migrateLedgerDatabase(
  Database db, {
  int targetVersion = ledgerSchemaVersion,
}) {
  if (targetVersion < 0 || targetVersion > ledgerSchemaVersion) {
    throw ArgumentError.value(
      targetVersion,
      'targetVersion',
      'must be between 0 and $ledgerSchemaVersion',
    );
  }
  var version = db.userVersion;
  if (version >= targetVersion) {
    return;
  }
  db.execute('BEGIN IMMEDIATE');
  try {
    if (version < 1 && targetVersion >= 1) {
      for (final statement in _migrationV1) {
        db.execute(statement);
      }
      version = 1;
      db.userVersion = 1;
    }
    if (version < 2 && targetVersion >= 2) {
      for (final statement in _migrationV2) {
        db.execute(statement);
      }
      version = 2;
      db.userVersion = 2;
    }
    if (version < 3 && targetVersion >= 3) {
      for (final statement in _migrationV3) {
        db.execute(statement);
      }
      rebuildSyncStreamState(db);
      version = 3;
      db.userVersion = 3;
    }
    if (version < 4 && targetVersion >= 4) {
      for (final statement in _migrationV4) {
        db.execute(statement);
      }
      _migrationV4Columns(db);
      version = 4;
      db.userVersion = 4;
    }
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}

/// 按既有事件重建每台设备的连续水位与缺口（迁移与测试辅助使用）。
void rebuildSyncStreamState(Database db) {
  db.execute('DELETE FROM sync_streams');
  db.execute('DELETE FROM sync_gaps');
  final devices = db.select('SELECT DISTINCT device_id FROM events');
  for (final device in devices) {
    final deviceId = device['device_id'] as String;
    final rows = db.select(
      'SELECT seq FROM events WHERE device_id = ? ORDER BY seq ASC',
      <Object?>[deviceId],
    );
    final seqs = <int>[for (final row in rows) row['seq'] as int];
    var contiguous = 0;
    for (final seq in seqs) {
      if (seq == contiguous + 1) {
        contiguous = seq;
      } else if (seq > contiguous + 1) {
        break;
      }
    }
    var expected = contiguous + 1;
    for (final seq in seqs) {
      if (seq < expected) {
        continue;
      }
      if (seq > expected) {
        db.execute(
          'INSERT INTO sync_gaps (device_id, start_seq, end_seq) VALUES (?, ?, ?)',
          <Object?>[deviceId, expected, seq - 1],
        );
      }
      expected = seq + 1;
    }
    db.execute(
      'INSERT INTO sync_streams (device_id, contiguous_seq) VALUES (?, ?)',
      <Object?>[deviceId, contiguous],
    );
  }
}
