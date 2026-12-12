import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../domain/checkout_models.dart';

/// 收银本地可变状态存储。
///
/// 未结单草稿与挂起单属于操作状态而不是账本事件，因此存放在独立的
/// 本地表里；结账成功后通过 [markCommitted] 记录幂等标记，重复提交同一
/// 笔收银单时不会再次写入 `sale.committed` 事件。
class CheckoutLocalStore {
  CheckoutLocalStore(this._db) {
    _ensureSchema();
  }

  final Database _db;

  static const List<String> _schemaStatements = <String>[
    '''
CREATE TABLE IF NOT EXISTS checkout_drafts (
  draft_id TEXT NOT NULL PRIMARY KEY,
  sale_id TEXT NOT NULL,
  status TEXT NOT NULL,
  note TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  lines_json TEXT NOT NULL
) WITHOUT ROWID
''',
    'CREATE INDEX IF NOT EXISTS idx_checkout_drafts_status ON checkout_drafts (status, updated_at_ms)',
    '''
CREATE TABLE IF NOT EXISTS checkout_committed_sales (
  sale_id TEXT NOT NULL PRIMARY KEY,
  event_id TEXT NOT NULL,
  committed_at_ms INTEGER NOT NULL,
  fingerprint TEXT
) WITHOUT ROWID
''',
  ];

  /// 当前购物车草稿；没有时返回 null。
  CartDraft? activeDraft() {
    return _queryDraft(
      "SELECT * FROM checkout_drafts WHERE status = 'active' "
      'ORDER BY updated_at_ms DESC LIMIT 1',
    );
  }

  /// 全部挂起单，按挂单时间升序（先挂先取）。
  List<CartDraft> heldDrafts() {
    final rows = _db.select(
      "SELECT * FROM checkout_drafts WHERE status = 'held' "
      'ORDER BY updated_at_ms ASC',
    );
    return List<CartDraft>.unmodifiable(
      rows.map(_draftFromRow).toList(growable: false),
    );
  }

  CartDraft? draftById(String draftId) {
    final rows = _db.select(
      'SELECT * FROM checkout_drafts WHERE draft_id = ?',
      <Object?>[draftId],
    );
    return rows.isEmpty ? null : _draftFromRow(rows.first);
  }

  void save(CartDraft draft) {
    _db.execute(
      '''
INSERT INTO checkout_drafts (
  draft_id, sale_id, status, note, created_at_ms, updated_at_ms, lines_json
) VALUES (?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (draft_id) DO UPDATE SET
  sale_id = excluded.sale_id,
  status = excluded.status,
  note = excluded.note,
  created_at_ms = excluded.created_at_ms,
  updated_at_ms = excluded.updated_at_ms,
  lines_json = excluded.lines_json
''',
      <Object?>[
        draft.draftId,
        draft.saleId,
        draft.status.wireName,
        draft.note,
        draft.createdAt.toUtc().millisecondsSinceEpoch,
        draft.updatedAt.toUtc().millisecondsSinceEpoch,
        jsonEncode(<Object?>[for (final line in draft.lines) line.toJson()]),
      ],
    );
  }

  void delete(String draftId) {
    _db.execute('DELETE FROM checkout_drafts WHERE draft_id = ?', <Object?>[
      draftId,
    ]);
  }

  /// 已提交收银单对应的事件 ID；未提交过返回 null。
  String? committedEventId(String saleId) {
    final rows = _db.select(
      'SELECT event_id FROM checkout_committed_sales WHERE sale_id = ?',
      <Object?>[saleId],
    );
    return rows.isEmpty ? null : rows.first['event_id'] as String;
  }

  /// 已提交收银单的内容指纹；旧记录无指纹时返回 null。
  String? committedFingerprint(String saleId) {
    final rows = _db.select(
      'SELECT fingerprint FROM checkout_committed_sales WHERE sale_id = ?',
      <Object?>[saleId],
    );
    if (rows.isEmpty) {
      return null;
    }
    final value = rows.first['fingerprint'];
    return value is String && value.isNotEmpty ? value : null;
  }

  void markCommitted({
    required String saleId,
    required String eventId,
    required DateTime committedAt,
    String? fingerprint,
  }) {
    _db.execute(
      '''
INSERT INTO checkout_committed_sales (
  sale_id, event_id, committed_at_ms, fingerprint
) VALUES (?, ?, ?, ?)
ON CONFLICT (sale_id) DO NOTHING
''',
      <Object?>[
        saleId,
        eventId,
        committedAt.toUtc().millisecondsSinceEpoch,
        fingerprint,
      ],
    );
  }

  CartDraft? _queryDraft(String sql) {
    final rows = _db.select(sql);
    return rows.isEmpty ? null : _draftFromRow(rows.first);
  }

  CartDraft _draftFromRow(Row row) {
    final rawLines = jsonDecode(row['lines_json'] as String);
    if (rawLines is! List) {
      throw FormatException(
        'checkout draft ${row['draft_id']} has invalid lines_json',
      );
    }
    return CartDraft(
      draftId: row['draft_id'] as String,
      saleId: row['sale_id'] as String,
      status: DraftStatus.parse(row['status'] as String),
      note: row['note'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at_ms'] as int,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at_ms'] as int,
        isUtc: true,
      ),
      lines: List<CheckoutLine>.unmodifiable(<CheckoutLine>[
        for (final raw in rawLines)
          if (raw is Map) CheckoutLine.fromJson(Map<String, Object?>.from(raw)),
      ]),
    );
  }

  void _ensureSchema() {
    for (final statement in _schemaStatements) {
      _db.execute(statement);
    }
    final columns = _db.select('PRAGMA table_info(checkout_committed_sales)');
    final hasFingerprint = columns.any(
      (Row row) => row['name'] == 'fingerprint',
    );
    if (!hasFingerprint) {
      _db.execute(
        'ALTER TABLE checkout_committed_sales ADD COLUMN fingerprint TEXT',
      );
    }
  }
}
