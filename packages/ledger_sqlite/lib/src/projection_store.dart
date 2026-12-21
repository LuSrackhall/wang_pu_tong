import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';
import 'package:sqlite3/sqlite3.dart';

import 'event_store.dart';

/// SQLite 投影物化存储。
///
/// 投影表全部是可丢弃、可重建的派生数据：事件账本永远是权威数据源。
/// [rebuild] 从零重放全部事件；[restore] 优先从投影快照恢复并按版本向量
/// 回放快照未覆盖的事件；[refresh] 在已构建的投影上增量回放新事件。
class SqliteProjectionStore {
  SqliteProjectionStore(this.eventStore) {
    _ensureSchema();
    _initialStock = _readInitialStock();
  }

  /// 投影在快照表中的名称。
  static const String projectionName = 'ledger';

  static const String _initialStockKey = 'projection.ledger.initial_stock';
  static const String _appliedCountKey =
      'projection.ledger.applied_event_count';
  static const String _watermarkKey = 'projection.ledger.watermark';

  final SqliteEventStore eventStore;

  Database get database => eventStore.database;

  Database get _db => eventStore.database;

  LedgerProjection? _projection;
  Map<String, num> _initialStock = <String, num>{};

  /// 当前投影所基于的快照基线向量；非快照路径为空。
  Map<String, int> _baseVector = <String, int>{};

  /// 投影是否由同步快照构建（事件账本可能不覆盖快照之前的全部历史）。
  bool get isSnapshotBacked => _baseVector.isNotEmpty;

  /// 当前投影的快照基线向量。
  Map<String, int> get baseVector => Map<String, int>.unmodifiable(_baseVector);

  /// 当前已构建的投影；未构建时抛出 [StateError]。
  LedgerProjection get projection {
    final current = _projection;
    if (current == null) {
      throw StateError(
        'projection not built; call rebuild(), restore() or refresh() first',
      );
    }
    return current;
  }

  bool get isBuilt => _projection != null;

  /// 从事件账本全量重建投影，并写入投影表与快照。
  LedgerProjection rebuild({Map<String, num>? initialStock}) {
    if (initialStock != null) {
      _initialStock = Map<String, num>.from(initialStock);
      _writeMeta(
        _initialStockKey,
        jsonEncode(<String, Object?>{
          for (final entry in _initialStock.entries) entry.key: entry.value,
        }),
      );
    }
    final projection = LedgerProjection(initialStock: _initialStock);
    projection.applyAll(_readAllEvents());
    _projection = projection;
    _baseVector = <String, int>{};
    _materialize();
    _saveSnapshot(projection);
    return projection;
  }

  /// 优先从最新投影快照恢复，并回放快照水位之后的事件。
  ///
  /// 没有快照时退化为 [rebuild]。
  LedgerProjection restore() {
    final record = eventStore.latestSnapshot(projectionName);
    if (record == null) {
      return rebuild();
    }
    final LedgerProjectionSnapshot snapshot;
    try {
      snapshot = LedgerProjectionSnapshot.fromJson(<String, Object?>{
        'schema_version': record.schemaVersion,
        'watermark': record.watermark.toJson(),
        'vector': <String, Object?>{
          for (final entry in record.vector.entries) entry.key: entry.value,
        },
        'applied_event_count': _readAppliedCount(),
        'state': record.state,
      });
    } on FormatException {
      // 旧 schema 快照视为缓存未命中；事件账本永远是权威。
      return rebuild();
    }
    if (snapshot.contentHash != record.contentHash) {
      // 快照校验失败时退回全量事件回放，事件账本永远是权威。
      return rebuild();
    }
    if (_eventLedgerCoversVector(record.vector)) {
      // 事件账本已连续覆盖快照基线（快照可能由不完整账本生成、之后才补拉
      // 完整）：事件账本权威，全量重建可纳入快照基线以下的补拉事件。
      return rebuild();
    }
    final tail = _readAllEventsAfterVector(_restoreCursor(record.vector));
    _baseVector = Map<String, int>.from(record.vector);
    final projection = LedgerProjection.fromSnapshot(snapshot);
    if (tail.isNotEmpty) {
      projection.catchUp(tail);
    }
    _projection = projection;
    _materialize();
    if (tail.isNotEmpty) {
      _saveSnapshot(projection);
    }
    return projection;
  }

  /// 安装对端同步快照作为投影基线。
  ///
  /// 仅用于同步协议的新设备恢复路径：快照只加速恢复，后续事件仍按版本
  /// 向量从事件账本回放。
  void restoreFromSnapshot(LedgerProjectionSnapshot snapshot) {
    final projection = LedgerProjection.fromSnapshot(snapshot);
    _projection = projection;
    _baseVector = Map<String, int>.from(snapshot.vector);
    _adoptSnapshotInitialStock(snapshot);
    _materialize();
    _saveSnapshot(projection);
  }

  /// 在已构建的投影上增量回放账本中的新事件。
  LedgerProjection refresh() {
    final current = _projection;
    if (current == null) {
      return restore();
    }
    // 投影自身存在缺口时不信任按设备最大 seq 的增量游标：全量读取事件，
    // 依赖 event_id 幂等去重补入低 seq 事件；补齐后自动恢复增量路径。
    final cursor = current.hasGaps
        ? const <String, int>{}
        : _refreshCursor(current);
    final tail = _readAllEventsAfterVector(cursor);
    if (_containsInventoryAdjust(tail)) {
      if (_baseVector.isEmpty || _eventLedgerCoversBase()) {
        // 没有快照基线，或事件账本完整覆盖基线时，全量重建最可靠。
        return rebuild();
      }
      // 快照设备的本地账本只有尾部事件：用 payload delta 增量回放，
      // 不得按不完整账本全量重建，否则会丢失快照基线库存。
    }
    if (tail.isNotEmpty) {
      current.catchUp(tail);
      _materialize();
      _saveSnapshot(current);
    }
    return current;
  }

  /// 刷新读取游标：快照设备从事件账本全量读取（投影按基线与 event_id
  /// 去重），普通设备按已应用版本向量读起。
  VersionVector _refreshCursor(LedgerProjection projection) {
    if (_baseVector.isEmpty) {
      return projection.versionVector;
    }
    return const <String, int>{};
  }

  /// 快照恢复读取游标：事件账本未连续覆盖的设备降到本端连续水位（或 0），
  /// 使 tail 读取不会跳过补拉的低 seq 事件。
  VersionVector _restoreCursor(VersionVector snapshotVector) {
    final contiguous = eventStore.contiguousVector();
    final cursor = <String, int>{};
    for (final entry in snapshotVector.entries) {
      final contiguousSeq = contiguous[entry.key] ?? 0;
      cursor[entry.key] = contiguousSeq < entry.value
          ? contiguousSeq
          : entry.value;
    }
    return cursor;
  }

  /// 事件账本是否连续覆盖指定版本向量。
  bool _eventLedgerCoversVector(VersionVector vector) {
    final contiguous = eventStore.contiguousVector();
    for (final entry in vector.entries) {
      if ((contiguous[entry.key] ?? 0) < entry.value) {
        return false;
      }
    }
    return true;
  }

  /// 事件账本是否连续覆盖当前快照基线向量。
  bool _eventLedgerCoversBase() {
    if (_baseVector.isEmpty) {
      return true;
    }
    return _eventLedgerCoversVector(_baseVector);
  }

  void _adoptSnapshotInitialStock(LedgerProjectionSnapshot snapshot) {
    final inventory = snapshot.state['inventory'];
    if (inventory is! Map) {
      return;
    }
    final rawStock = inventory['initial_stock'];
    if (rawStock is! Map) {
      return;
    }
    _initialStock = <String, num>{
      for (final entry in rawStock.entries)
        if (entry.value is num) entry.key.toString(): entry.value as num,
    };
    _writeMeta(
      _initialStockKey,
      jsonEncode(<String, Object?>{
        for (final entry in _initialStock.entries) entry.key: entry.value,
      }),
    );
  }

  bool _containsInventoryAdjust(List<LedgerEvent> events) {
    for (final event in events) {
      if (event.type == 'stock.moved' &&
          event.payload['direction'] == 'adjust') {
        return true;
      }
    }
    return false;
  }

  List<LedgerEvent> _readAllEvents({Hlc? after}) {
    final events = <LedgerEvent>[];
    var cursor = after;
    const pageSize = 1000;
    while (true) {
      final page = eventStore.eventsByHlc(after: cursor, limit: pageSize);
      events.addAll(page);
      if (page.length < pageSize) {
        break;
      }
      cursor = page.last.hlc;
    }
    return events;
  }

  /// 按版本向量分页读取快照未覆盖的事件。
  ///
  /// 每页把各设备的最大 seq 合并进游标，直到某页不足 pageSize 为止。
  List<LedgerEvent> _readAllEventsAfterVector(VersionVector vector) {
    final events = <LedgerEvent>[];
    final cursor = <String, int>{...vector};
    const pageSize = 1000;
    while (true) {
      final page = eventStore.eventsAfter(cursor, limit: pageSize);
      events.addAll(page);
      if (page.length < pageSize) {
        break;
      }
      for (final event in page) {
        final currentSeq = cursor[event.deviceId] ?? 0;
        if (event.seq > currentSeq) {
          cursor[event.deviceId] = event.seq;
        }
      }
    }
    return events;
  }

  void _saveSnapshot(LedgerProjection projection) {
    final snapshot = projection.snapshot();
    final watermark = snapshot.watermark;
    if (watermark == null) {
      return;
    }
    final snapshotId =
        'ledger-${watermark.physical}-${watermark.logical}-${watermark.deviceId}';
    eventStore.saveSnapshot(
      snapshotId: snapshotId,
      projection: projectionName,
      watermark: watermark,
      vector: snapshot.vector,
      schemaVersion: snapshot.schemaVersion,
      contentHash: snapshot.contentHash,
      state: snapshot.state,
    );
  }

  void _materialize() {
    final projection = this.projection;
    final bool ownsTransaction = _db.autocommit;
    if (ownsTransaction) {
      _db.execute('BEGIN IMMEDIATE');
    }
    try {
      for (final table in _projectionTables) {
        _db.execute('DELETE FROM $table');
      }
      for (final record in projection.products.products.values) {
        _insertProduct(record);
      }
      for (final record in projection.products.allPriceChanges) {
        _insertPriceChange(record);
      }
      for (final record in projection.products.allProductUpdates) {
        _insertProductUpdate(record);
      }
      for (final record in projection.stockUnits.stockUnits.values) {
        _insertStockUnit(record);
      }
      for (final record in projection.stockUnits.pairs.values) {
        _insertStockUnitPair(record);
      }
      for (final record in projection.stockUnits.unpacks.values) {
        _insertStockUnpack(record);
      }
      for (final record in projection.purchases.allPurchases) {
        _insertPurchase(record);
      }
      for (final record in projection.inventory.allMovements) {
        _insertStockMovement(record);
      }
      for (final record in projection.sales.sales.values) {
        _insertSale(record);
      }
      for (final record in projection.sales.returns.values) {
        _insertReturn(record);
      }
      for (final record in projection.shifts.shifts.values) {
        _insertShift(record);
      }
      _writeMeta(_appliedCountKey, '${projection.appliedEventCount}');
      final watermark = projection.watermark;
      if (watermark != null) {
        _writeMeta(_watermarkKey, jsonEncode(watermark.toJson()));
      }
      if (ownsTransaction) {
        _db.execute('COMMIT');
      }
    } catch (_) {
      if (ownsTransaction) {
        _db.execute('ROLLBACK');
      }
      rethrow;
    }
  }

  void _insertProduct(ProductRecord record) {
    _db.execute(
      '''
INSERT INTO projection_products (
  product_id, sku, name, category, unit, current_price, active,
  created_event_id, created_at_ms,
  last_hlc_physical, last_hlc_logical, last_hlc_device_id
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        record.productId,
        record.sku,
        record.name,
        record.category,
        record.unit,
        record.currentPrice.cents,
        record.active ? 1 : 0,
        record.createdEventId,
        record.createdAt.millisecondsSinceEpoch,
        record.lastHlc?.physical,
        record.lastHlc?.logical,
        record.lastHlc?.deviceId,
      ],
    );
  }

  void _insertPriceChange(PriceChangeRecord record) {
    _db.execute(
      '''
INSERT INTO projection_price_history (
  event_id, product_id, old_price, new_price, effective_at, operator_id,
  occurred_at_ms, hlc_physical, hlc_logical, hlc_device_id
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        record.eventId,
        record.productId,
        record.oldPrice.cents,
        record.newPrice.cents,
        record.effectiveAt,
        record.operatorId,
        record.occurredAt.millisecondsSinceEpoch,
        record.hlc.physical,
        record.hlc.logical,
        record.hlc.deviceId,
      ],
    );
  }

  void _insertProductUpdate(ProductUpdateRecord record) {
    _db.execute(
      '''
INSERT INTO projection_product_updates (
  event_id, product_id, changed_fields_json, old_values_json,
  new_values_json, occurred_at_ms, hlc_physical, hlc_logical, hlc_device_id
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        record.eventId,
        record.productId,
        jsonEncode(record.changedFields),
        jsonEncode(record.oldValues),
        jsonEncode(record.newValues),
        record.occurredAt.millisecondsSinceEpoch,
        record.hlc.physical,
        record.hlc.logical,
        record.hlc.deviceId,
      ],
    );
  }

  void _insertStockUnit(StockUnitRecord record) {
    _db.execute(
      '''
INSERT INTO projection_stock_units (
  stock_unit_id, product_id, barcode, unit, price_cents, active,
  created_event_id, created_at_ms, field_versions_json,
  last_hlc_physical, last_hlc_logical, last_hlc_device_id
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        record.stockUnitId,
        record.productId,
        record.barcode,
        record.unit,
        record.priceCents,
        record.active ? 1 : 0,
        record.createdEventId,
        record.createdAt.millisecondsSinceEpoch,
        jsonEncode(<String, Object?>{
          for (final entry in record.fieldVersions.entries)
            entry.key: entry.value.toJson(),
        }),
        record.lastHlc?.physical,
        record.lastHlc?.logical,
        record.lastHlc?.deviceId,
      ],
    );
  }

  void _insertStockUnitPair(StockUnitPairRecord record) {
    _db.execute(
      '''
INSERT INTO projection_stock_unit_pairs (
  pair_id, source_stock_unit_id, target_stock_unit_id, active,
  created_event_id, created_at_ms
) VALUES (?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        record.pairId,
        record.sourceStockUnitId,
        record.targetStockUnitId,
        record.active ? 1 : 0,
        record.createdEventId,
        record.createdAt.millisecondsSinceEpoch,
      ],
    );
  }

  void _insertStockUnpack(StockUnpackRecord record) {
    _db.execute(
      '''
INSERT INTO projection_stock_unpacks (
  unpack_id, source_stock_unit_id, target_stock_unit_id, actual_qty,
  operator_id, authorized_by, note, occurred_at_ms,
  event_id, hlc_physical, hlc_logical, hlc_device_id
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        record.unpackId,
        record.sourceStockUnitId,
        record.targetStockUnitId,
        record.actualQty,
        record.operatorId,
        record.authorizedBy,
        record.note,
        record.occurredAt.millisecondsSinceEpoch,
        record.eventId,
        record.hlc.physical,
        record.hlc.logical,
        record.hlc.deviceId,
      ],
    );
  }

  void _insertPurchase(PurchaseRecord record) {
    _db.execute(
      '''
INSERT INTO projection_purchases (
  purchase_id, total_paid_cents, note, operator_id, authorized_by,
  occurred_at_ms, event_id, hlc_physical, hlc_logical, hlc_device_id,
  lines_json
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        record.purchaseId,
        record.totalPaidCents,
        record.note,
        record.operatorId,
        record.authorizedBy,
        record.occurredAt.millisecondsSinceEpoch,
        record.eventId,
        record.hlc.physical,
        record.hlc.logical,
        record.hlc.deviceId,
        jsonEncode(<Object?>[for (final line in record.lines) line.toJson()]),
      ],
    );
  }

  void _insertStockMovement(StockMovementRecord record) {
    _db.execute(
      '''
INSERT INTO projection_stock_movements (
  event_id, movement_id, stock_unit_id, direction, qty, delta, reason, reference,
  occurred_at_ms, hlc_physical, hlc_logical, hlc_device_id
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        record.eventId,
        record.movementId,
        record.stockUnitId,
        record.direction,
        record.qty,
        record.delta,
        record.reason,
        record.reference,
        record.occurredAt.millisecondsSinceEpoch,
        record.hlc.physical,
        record.hlc.logical,
        record.hlc.deviceId,
      ],
    );
  }

  void _insertSale(SaleRecord record) {
    _db.execute(
      '''
INSERT INTO projection_sales (
  event_id, sale_id, shift_id, operator_id, total, payments_json, lines_json,
  voided, void_reason, void_operator_id, void_event_id, voided_at_ms,
  occurred_at_ms, hlc_physical, hlc_logical, hlc_device_id
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        record.eventId,
        record.saleId,
        record.shiftId,
        record.operatorId,
        record.total.cents,
        jsonEncode(<Object?>[
          for (final payment in record.payments) payment.toJson(),
        ]),
        jsonEncode(<Object?>[for (final line in record.lines) line.toJson()]),
        record.voided ? 1 : 0,
        record.voidReason,
        record.voidOperatorId,
        record.voidEventId,
        record.voidedAt?.millisecondsSinceEpoch,
        record.occurredAt.millisecondsSinceEpoch,
        record.hlc.physical,
        record.hlc.logical,
        record.hlc.deviceId,
      ],
    );
  }

  void _insertReturn(ReturnRecord record) {
    _db.execute(
      '''
INSERT INTO projection_returns (
  event_id, return_id, original_sale_id, refund_method, operator_id, total,
  lines_json, occurred_at_ms, hlc_physical, hlc_logical, hlc_device_id
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        record.eventId,
        record.returnId,
        record.originalSaleId,
        record.refundMethod,
        record.operatorId,
        record.total.cents,
        jsonEncode(<Object?>[for (final line in record.lines) line.toJson()]),
        record.occurredAt.millisecondsSinceEpoch,
        record.hlc.physical,
        record.hlc.logical,
        record.hlc.deviceId,
      ],
    );
  }

  void _insertShift(ShiftRecord record) {
    _db.execute(
      '''
INSERT INTO projection_shifts (
  shift_id, operator_id, opening_cash, opened_at_ms, opened_event_id,
  closed, closed_at_ms, closing_cash, reported_expected_cash,
  reported_variance, closed_event_id
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      <Object?>[
        record.shiftId,
        record.operatorId,
        record.openingCash.cents,
        record.openedAt.millisecondsSinceEpoch,
        record.openedEventId,
        record.closed ? 1 : 0,
        record.closedAt?.millisecondsSinceEpoch,
        record.closingCash?.cents,
        record.reportedExpectedCash?.cents,
        record.reportedVariance?.cents,
        record.closedEventId,
      ],
    );
  }

  /// 查询单个库存单位当前投影库存。
  ///
  /// 库存永远由投影流水求和得到：初始库存 + Σ(入库 − 出库 + 盘点差额)，
  /// 拆箱单按源 −1、目标 +actual_qty 原子计入。
  num stockFor(String stockUnitId) {
    final rows = _db.select(
      '''
SELECT COALESCE(SUM(delta), 0) AS total
FROM projection_stock_movements WHERE stock_unit_id = ?
''',
      <Object?>[stockUnitId],
    );
    final delta = rows.first['total'] as num;
    final unpackRows = _db.select(
      '''
SELECT COALESCE(SUM(CASE WHEN target_stock_unit_id = ? THEN actual_qty ELSE 0 END), 0) AS added,
       COALESCE(SUM(CASE WHEN source_stock_unit_id = ? THEN 1 ELSE 0 END), 0) AS removed
FROM projection_stock_unpacks
''',
      <Object?>[stockUnitId, stockUnitId],
    );
    final added = unpackRows.first['added'] as num;
    final removed = unpackRows.first['removed'] as num;
    return (_initialStock[stockUnitId] ?? 0) +
        delta +
        added -
        removed +
        _purchasedQtyFor(stockUnitId);
  }

  num _purchasedQtyFor(String stockUnitId) {
    num total = 0;
    final rows = _db.select('SELECT lines_json FROM projection_purchases');
    for (final row in rows) {
      final decoded = jsonDecode(row['lines_json'] as String);
      if (decoded is! List) {
        continue;
      }
      for (final line in decoded) {
        if (line is Map &&
            line['stock_unit_id'] == stockUnitId &&
            line['qty'] is num) {
          total += line['qty'] as num;
        }
      }
    }
    return total;
  }

  /// 全部库存单位的当前投影库存。
  Map<String, num> stockLevels() {
    final levels = Map<String, num>.from(_initialStock);
    final rows = _db.select('''
SELECT stock_unit_id, COALESCE(SUM(delta), 0) AS total
FROM projection_stock_movements GROUP BY stock_unit_id
''');
    for (final row in rows) {
      final stockUnitId = row['stock_unit_id'] as String;
      levels[stockUnitId] = (levels[stockUnitId] ?? 0) + (row['total'] as num);
    }
    final unpackRows = _db.select('''
SELECT source_stock_unit_id, target_stock_unit_id, actual_qty
FROM projection_stock_unpacks
''');
    for (final row in unpackRows) {
      final source = row['source_stock_unit_id'] as String;
      final target = row['target_stock_unit_id'] as String;
      levels[source] = (levels[source] ?? 0) - 1;
      levels[target] = (levels[target] ?? 0) + (row['actual_qty'] as num);
    }
    final purchaseRows = _db.select(
      'SELECT lines_json FROM projection_purchases',
    );
    for (final row in purchaseRows) {
      final decoded = jsonDecode(row['lines_json'] as String);
      if (decoded is! List) {
        continue;
      }
      for (final line in decoded) {
        if (line is Map) {
          final stockUnitId = line['stock_unit_id'];
          final qty = line['qty'];
          if (stockUnitId is String && qty is num) {
            levels[stockUnitId] = (levels[stockUnitId] ?? 0) + qty;
          }
        }
      }
    }
    return levels;
  }

  /// 库存单位投影行；不存在返回 null。
  Map<String, Object?>? stockUnitRow(String stockUnitId) {
    final rows = _db.select(
      'SELECT * FROM projection_stock_units WHERE stock_unit_id = ?',
      <Object?>[stockUnitId],
    );
    return rows.isEmpty ? null : Map<String, Object?>.from(rows.first);
  }

  /// 全部库存单位投影行。
  List<Map<String, Object?>> stockUnitRows() {
    final rows = _db.select(
      'SELECT * FROM projection_stock_units ORDER BY product_id, stock_unit_id',
    );
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  /// 指定商品下的全部库存单位投影行。
  List<Map<String, Object?>> stockUnitsForProduct(String productId) {
    final rows = _db.select(
      '''
SELECT * FROM projection_stock_units WHERE product_id = ?
ORDER BY stock_unit_id ASC
''',
      <Object?>[productId],
    );
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  /// 条码命中的全部库存单位投影行。
  List<Map<String, Object?>> stockUnitsByBarcode(String barcode) {
    final rows = _db.select(
      '''
SELECT * FROM projection_stock_units WHERE barcode = ?
ORDER BY stock_unit_id ASC
''',
      <Object?>[barcode.trim()],
    );
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  /// 全部可拆配对投影行。
  List<Map<String, Object?>> stockUnitPairs() {
    final rows = _db.select(
      'SELECT * FROM projection_stock_unit_pairs ORDER BY pair_id ASC',
    );
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  /// 全部拆箱单投影行，按发生时间升序。
  List<Map<String, Object?>> stockUnpackRows() {
    final rows = _db.select(
      'SELECT * FROM projection_stock_unpacks ORDER BY occurred_at_ms ASC, unpack_id ASC',
    );
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  /// 指定库存单位相关的全部拆箱单投影行（作为源或目标），按发生时间升序。
  List<Map<String, Object?>> stockUnpacksFor(String stockUnitId) {
    final rows = _db.select(
      '''
SELECT * FROM projection_stock_unpacks
WHERE source_stock_unit_id = ? OR target_stock_unit_id = ?
ORDER BY occurred_at_ms ASC, unpack_id ASC
''',
      <Object?>[stockUnitId, stockUnitId],
    );
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  /// 全部进货单投影行，按发生时间升序。
  List<Map<String, Object?>> purchaseRows() {
    final rows = _db.select(
      'SELECT * FROM projection_purchases ORDER BY occurred_at_ms ASC, purchase_id ASC',
    );
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  /// 单张进货单投影行；不存在返回 null。
  Map<String, Object?>? purchaseRow(String purchaseId) {
    final rows = _db.select(
      'SELECT * FROM projection_purchases WHERE purchase_id = ?',
      <Object?>[purchaseId],
    );
    return rows.isEmpty ? null : Map<String, Object?>.from(rows.first);
  }

  /// 商品投影行；不存在返回 null。
  Map<String, Object?>? productRow(String productId) {
    final rows = _db.select(
      'SELECT * FROM projection_products WHERE product_id = ?',
      <Object?>[productId],
    );
    return rows.isEmpty ? null : Map<String, Object?>.from(rows.first);
  }

  /// 价格历史，按 HLC 升序。
  List<Map<String, Object?>> priceHistory(String productId) {
    final rows = _db.select(
      '''
SELECT * FROM projection_price_history WHERE product_id = ?
ORDER BY hlc_physical ASC, hlc_logical ASC, hlc_device_id ASC
''',
      <Object?>[productId],
    );
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  /// 库存流水，按 HLC 升序。
  List<Map<String, Object?>> stockMovements(String stockUnitId) {
    final rows = _db.select(
      '''
SELECT * FROM projection_stock_movements WHERE stock_unit_id = ?
ORDER BY hlc_physical ASC, hlc_logical ASC, hlc_device_id ASC
''',
      <Object?>[stockUnitId],
    );
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  /// 投影后的收银单行，按 HLC 升序。
  List<Map<String, Object?>> salesRows() {
    final rows = _db.select('''
SELECT * FROM projection_sales
ORDER BY hlc_physical ASC, hlc_logical ASC, hlc_device_id ASC
''');
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  /// 投影后的班次行。
  List<Map<String, Object?>> shiftRows() {
    final rows = _db.select(
      'SELECT * FROM projection_shifts ORDER BY opened_at_ms ASC',
    );
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  int _readAppliedCount() {
    final rows = _db.select(
      'SELECT value FROM projection_meta WHERE key = ?',
      <Object?>[_appliedCountKey],
    );
    if (rows.isEmpty) {
      return 0;
    }
    return int.tryParse(rows.first['value'] as String) ?? 0;
  }

  /// 已应用事件的最大 HLC 水位；投影未建立时返回 null。
  Hlc? get watermark {
    final rows = _db.select(
      'SELECT value FROM projection_meta WHERE key = ?',
      <Object?>[_watermarkKey],
    );
    if (rows.isEmpty) {
      return null;
    }
    final decoded = jsonDecode(rows.first['value'] as String);
    if (decoded is! Map) {
      return null;
    }
    return Hlc.fromJson(Map<String, Object?>.from(decoded));
  }

  Map<String, num> _readInitialStock() {
    final rows = _db.select(
      'SELECT value FROM projection_meta WHERE key = ?',
      <Object?>[_initialStockKey],
    );
    if (rows.isEmpty) {
      return <String, num>{};
    }
    final decoded = jsonDecode(rows.first['value'] as String);
    if (decoded is! Map) {
      return <String, num>{};
    }
    return <String, num>{
      for (final entry in decoded.entries)
        if (entry.value is num) entry.key.toString(): entry.value as num,
    };
  }

  void _writeMeta(String key, String value) {
    _db.execute(
      '''
INSERT INTO projection_meta (key, value) VALUES (?, ?)
ON CONFLICT (key) DO UPDATE SET value = excluded.value
''',
      <Object?>[key, value],
    );
  }

  void _ensureSchema() {
    for (final statement in _schemaStatements) {
      _db.execute(statement);
    }
  }

  static const List<String> _projectionTables = <String>[
    'projection_products',
    'projection_price_history',
    'projection_product_updates',
    'projection_stock_units',
    'projection_stock_unit_pairs',
    'projection_stock_unpacks',
    'projection_purchases',
    'projection_stock_movements',
    'projection_sales',
    'projection_returns',
    'projection_shifts',
  ];

  static const List<String> _schemaStatements = <String>[
    '''
CREATE TABLE IF NOT EXISTS projection_meta (
  key TEXT NOT NULL PRIMARY KEY,
  value TEXT NOT NULL
) WITHOUT ROWID
''',
    '''
CREATE TABLE IF NOT EXISTS projection_products (
  product_id TEXT NOT NULL PRIMARY KEY,
  sku TEXT NOT NULL,
  name TEXT NOT NULL,
  category TEXT NOT NULL,
  unit TEXT NOT NULL,
  current_price REAL NOT NULL,
  active INTEGER NOT NULL,
  created_event_id TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL,
  last_hlc_physical INTEGER,
  last_hlc_logical INTEGER,
  last_hlc_device_id TEXT
) WITHOUT ROWID
''',
    '''
CREATE TABLE IF NOT EXISTS projection_price_history (
  event_id TEXT NOT NULL PRIMARY KEY,
  product_id TEXT NOT NULL,
  old_price REAL NOT NULL,
  new_price REAL NOT NULL,
  effective_at TEXT NOT NULL,
  operator_id TEXT NOT NULL,
  occurred_at_ms INTEGER NOT NULL,
  hlc_physical INTEGER NOT NULL,
  hlc_logical INTEGER NOT NULL,
  hlc_device_id TEXT NOT NULL
) WITHOUT ROWID
''',
    'CREATE INDEX IF NOT EXISTS idx_projection_price_history_product ON projection_price_history (product_id, hlc_physical, hlc_logical, hlc_device_id)',
    '''
CREATE TABLE IF NOT EXISTS projection_product_updates (
  event_id TEXT NOT NULL PRIMARY KEY,
  product_id TEXT NOT NULL,
  changed_fields_json TEXT NOT NULL,
  old_values_json TEXT NOT NULL,
  new_values_json TEXT NOT NULL,
  occurred_at_ms INTEGER NOT NULL,
  hlc_physical INTEGER NOT NULL,
  hlc_logical INTEGER NOT NULL,
  hlc_device_id TEXT NOT NULL
) WITHOUT ROWID
''',
    '''
CREATE TABLE IF NOT EXISTS projection_stock_units (
  stock_unit_id TEXT NOT NULL PRIMARY KEY,
  product_id TEXT NOT NULL,
  barcode TEXT NOT NULL,
  unit TEXT NOT NULL,
  price_cents INTEGER NOT NULL,
  active INTEGER NOT NULL,
  created_event_id TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL,
  field_versions_json TEXT NOT NULL,
  last_hlc_physical INTEGER,
  last_hlc_logical INTEGER,
  last_hlc_device_id TEXT,
  UNIQUE (barcode, unit)
) WITHOUT ROWID
''',
    'CREATE INDEX IF NOT EXISTS idx_projection_stock_units_product ON projection_stock_units (product_id)',
    'CREATE INDEX IF NOT EXISTS idx_projection_stock_units_barcode ON projection_stock_units (barcode)',
    '''
CREATE TABLE IF NOT EXISTS projection_stock_unit_pairs (
  pair_id TEXT NOT NULL PRIMARY KEY,
  source_stock_unit_id TEXT NOT NULL,
  target_stock_unit_id TEXT NOT NULL,
  active INTEGER NOT NULL,
  created_event_id TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL
) WITHOUT ROWID
''',
    '''
CREATE TABLE IF NOT EXISTS projection_stock_unpacks (
  unpack_id TEXT NOT NULL PRIMARY KEY,
  source_stock_unit_id TEXT NOT NULL,
  target_stock_unit_id TEXT NOT NULL,
  actual_qty INTEGER NOT NULL,
  operator_id TEXT NOT NULL,
  authorized_by TEXT NOT NULL,
  note TEXT NOT NULL,
  occurred_at_ms INTEGER NOT NULL,
  event_id TEXT NOT NULL,
  hlc_physical INTEGER NOT NULL,
  hlc_logical INTEGER NOT NULL,
  hlc_device_id TEXT NOT NULL
) WITHOUT ROWID
''',
    'CREATE INDEX IF NOT EXISTS idx_projection_stock_unpacks_source ON projection_stock_unpacks (source_stock_unit_id)',
    'CREATE INDEX IF NOT EXISTS idx_projection_stock_unpacks_target ON projection_stock_unpacks (target_stock_unit_id)',
    '''
CREATE TABLE IF NOT EXISTS projection_purchases (
  purchase_id TEXT NOT NULL PRIMARY KEY,
  total_paid_cents INTEGER,
  note TEXT NOT NULL,
  operator_id TEXT NOT NULL,
  authorized_by TEXT NOT NULL,
  occurred_at_ms INTEGER NOT NULL,
  event_id TEXT NOT NULL,
  hlc_physical INTEGER NOT NULL,
  hlc_logical INTEGER NOT NULL,
  hlc_device_id TEXT NOT NULL,
  lines_json TEXT NOT NULL
) WITHOUT ROWID
''',
    'CREATE INDEX IF NOT EXISTS idx_projection_purchases_occurred ON projection_purchases (occurred_at_ms)',
    '''
CREATE TABLE IF NOT EXISTS projection_stock_movements (
  event_id TEXT NOT NULL PRIMARY KEY,
  movement_id TEXT NOT NULL,
  stock_unit_id TEXT NOT NULL,
  direction TEXT NOT NULL,
  qty REAL NOT NULL,
  delta REAL NOT NULL,
  reason TEXT NOT NULL,
  reference TEXT NOT NULL,
  occurred_at_ms INTEGER NOT NULL,
  hlc_physical INTEGER NOT NULL,
  hlc_logical INTEGER NOT NULL,
  hlc_device_id TEXT NOT NULL
) WITHOUT ROWID
''',
    'CREATE INDEX IF NOT EXISTS idx_projection_stock_movements_stock_unit ON projection_stock_movements (stock_unit_id, hlc_physical, hlc_logical, hlc_device_id)',
    '''
CREATE TABLE IF NOT EXISTS projection_sales (
  event_id TEXT NOT NULL PRIMARY KEY,
  sale_id TEXT NOT NULL,
  shift_id TEXT NOT NULL,
  operator_id TEXT NOT NULL,
  total REAL NOT NULL,
  payments_json TEXT NOT NULL,
  lines_json TEXT NOT NULL,
  voided INTEGER NOT NULL,
  void_reason TEXT,
  void_operator_id TEXT,
  void_event_id TEXT,
  voided_at_ms INTEGER,
  occurred_at_ms INTEGER NOT NULL,
  hlc_physical INTEGER NOT NULL,
  hlc_logical INTEGER NOT NULL,
  hlc_device_id TEXT NOT NULL
) WITHOUT ROWID
''',
    '''
CREATE TABLE IF NOT EXISTS projection_returns (
  event_id TEXT NOT NULL PRIMARY KEY,
  return_id TEXT NOT NULL,
  original_sale_id TEXT NOT NULL,
  refund_method TEXT NOT NULL,
  operator_id TEXT NOT NULL,
  total REAL NOT NULL,
  lines_json TEXT NOT NULL,
  occurred_at_ms INTEGER NOT NULL,
  hlc_physical INTEGER NOT NULL,
  hlc_logical INTEGER NOT NULL,
  hlc_device_id TEXT NOT NULL
) WITHOUT ROWID
''',
    '''
CREATE TABLE IF NOT EXISTS projection_shifts (
  shift_id TEXT NOT NULL PRIMARY KEY,
  operator_id TEXT NOT NULL,
  opening_cash REAL NOT NULL,
  opened_at_ms INTEGER NOT NULL,
  opened_event_id TEXT NOT NULL,
  closed INTEGER NOT NULL,
  closed_at_ms INTEGER,
  closing_cash REAL,
  reported_expected_cash REAL,
  reported_variance REAL,
  closed_event_id TEXT
) WITHOUT ROWID
''',
  ];
}
