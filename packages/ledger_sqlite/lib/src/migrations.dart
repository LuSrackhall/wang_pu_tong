import 'package:sqlite3/sqlite3.dart';

/// Schema version stored in SQLite's `user_version` pragma.
const int ledgerSchemaVersion = 1;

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

/// Applies pending schema migrations. Safe to call on every startup.
void migrateLedgerDatabase(Database db) {
  final current = db.userVersion;
  if (current >= ledgerSchemaVersion) {
    return;
  }
  db.execute('BEGIN IMMEDIATE');
  try {
    if (current < 1) {
      for (final statement in _migrationV1) {
        db.execute(statement);
      }
      db.userVersion = 1;
    }
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}
