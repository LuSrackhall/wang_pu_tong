import 'package:sqlite3/sqlite3.dart';

import 'projection_store.dart';

/// 账本数据库当前 schema 版本，存储在 SQLite 的 `user_version` pragma 中。
///
/// v6：可售商品 = 库存单位新基线——`projection_stock_units` 承载
/// name / category / group_id，删除 product 级重复列与旧价格历史表。
/// 旧 v1–v5 库与 v6 不兼容、无数据迁移：迁移时整库重置为新库（旧数据清空）。
/// v7：新增 projection_stock_unit_deleted 墓碑投影表（纯新增派生表，v6 库原地建表保留全部事件，不清库）。
const int ledgerSchemaVersion = 7;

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

/// 旧 v1–v5 账本的投影表是否还是可售商品 = 库存单位新基线之前的旧结构。
///
/// v5 的 projection_stock_units 没有 name / category / group_id 列，
/// v6 的 _ensureSchema 会在它上面建带新列的索引/查询时直接报
/// `no such column`。命中该结构即视为无法原地升级的旧库。
bool _hasLegacyProjectionSchema(Database db) {
  final table = db.select(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'projection_stock_units'",
  );
  if (table.isEmpty) {
    return false;
  }
  final columns = db
      .select('PRAGMA table_info(projection_stock_units)')
      .map((row) => row['name'] as String)
      .toSet();
  return !columns.contains('group_id') ||
      !columns.contains('name') ||
      !columns.contains('category');
}

/// 把 v6 之前的旧账本整库清空，按新库重建（ADR-0010：无数据迁移）。
void _resetLegacyLedgerDatabase(Database db) {
  final tableNames = db
      .select(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
      )
      .map((row) => row['name'] as String)
      .toList(growable: false);
  for (final name in tableNames) {
    db.execute('DROP TABLE IF EXISTS "$name"');
  }
  db.userVersion = 0;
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
    if (version > 0 &&
        version < ledgerSchemaVersion &&
        targetVersion >= ledgerSchemaVersion &&
        _hasLegacyProjectionSchema(db)) {
      // v6 是可售商品 = 库存单位新基线：旧 v1–v5 投影结构不兼容，整库重置为新库。
      _resetLegacyLedgerDatabase(db);
      version = 0;
    }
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
    if (version < ledgerSchemaVersion && targetVersion >= ledgerSchemaVersion) {
      for (final statement
          in SqliteProjectionStore.projectionSchemaStatements) {
        db.execute(statement);
      }
      version = ledgerSchemaVersion;
      db.userVersion = ledgerSchemaVersion;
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
