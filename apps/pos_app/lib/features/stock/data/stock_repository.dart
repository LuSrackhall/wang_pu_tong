import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

import '../../checkout/domain/checkout_permissions.dart';
import '../../store_identity/data/store_identity_service.dart';

bool _isSqliteBusy(SqliteException error) =>
    error.resultCode == 5 || error.resultCode == 6;

T _withSqliteBusyRetry<T>(T Function() action) {
  var attempts = 0;
  while (true) {
    try {
      return action();
    } on SqliteException catch (error) {
      attempts++;
      if (attempts >= 3 || !_isSqliteBusy(error)) {
        rethrow;
      }
    }
  }
}

/// 库存操作权限错误。
final class StockPermissionException implements Exception {
  StockPermissionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 规格删除前置校验失败错误。
final class StockUnitDeletionException implements Exception {
  StockUnitDeletionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 库存操作方向。
enum StockDirection {
  inbound('in', '入库'),
  outbound('out', '出库'),
  stocktake('adjust', '盘点');

  const StockDirection(this.wireName, this.label);

  /// 事件 payload 中的 `direction` 值。
  final String wireName;

  /// 界面展示名称。
  final String label;

  static StockDirection? tryParse(String wireName) {
    for (final StockDirection direction in values) {
      if (direction.wireName == wireName) {
        return direction;
      }
    }
    return null;
  }
}

/// 库存列表项：规格（条码 + 单位）与投影库存。
class StockItem {
  const StockItem({required this.stockUnit, required this.quantity});

  final StockUnitRecord stockUnit;
  final num quantity;
}

/// 成本核算可选模块的只读汇总。
class CostAccountingSummary {
  const CostAccountingSummary({
    required this.totalPaidCents,
    required this.rows,
  });

  final int totalPaidCents;
  final List<StockUnitCostAverage> rows;
}

/// 单个规格的成本简单平均（只读展示，不写回商品档案）。
class StockUnitCostAverage {
  const StockUnitCostAverage({
    required this.stockUnitId,
    required this.productName,
    required this.unit,
    required this.totalQty,
    required this.totalPaidCents,
    required this.averageCents,
  });

  final String stockUnitId;
  final String productName;
  final String unit;
  final int totalQty;
  final double totalPaidCents;
  final double averageCents;
}

/// 库存出入库与盘点仓储。
///
/// 库存按规格（条码 + 单位）计数：所有库存变更只追加 `stock.moved`
/// 事件（必填 `stock_unit_id`），当前库存永远由
/// `初始库存 + Σ(入库 − 出库 + 盘点差额)` 投影计算，不存可变库存字段。
class StockRepository {
  StockRepository({
    required SqliteEventStore eventStore,
    required SqliteProjectionStore projectionStore,
    required String storeId,
    required String deviceId,
    DateTime Function()? clock,
  }) : _eventStore = eventStore,
       _projectionStore = projectionStore,
       _storeId = storeId,
       _deviceId = deviceId,
       _clock = clock ?? DateTime.now,
       _permissions = CheckoutPermissions(eventStore);

  /// 从事件存储打开仓储，店铺身份由 [StoreIdentityService] 统一初始化。
  factory StockRepository.open(
    SqliteEventStore eventStore, {
    SqliteProjectionStore? projectionStore,
    DateTime Function()? clock,
  }) {
    final StoreIdentity identity = ensureStoreIdentity(eventStore);
    final String deviceId = ensureDeviceId(eventStore);
    return StockRepository(
      eventStore: eventStore,
      projectionStore: projectionStore ?? SqliteProjectionStore(eventStore),
      storeId: identity.storeId,
      deviceId: deviceId,
      clock: clock,
    );
  }

  final SqliteEventStore _eventStore;
  final SqliteProjectionStore _projectionStore;
  final CheckoutPermissions _permissions;
  final String _storeId;
  final String _deviceId;
  final DateTime Function() _clock;

  /// 当前店铺 ID。
  String get storeId => _storeId;

  /// 全部规格的库存视图，按名称、条码与单位排序。
  List<StockItem> listStockItems() {
    final LedgerProjection ledger = _ledger();
    final List<StockItem> items = <StockItem>[];
    for (final StockUnitRecord stockUnit
        in ledger.stockUnits.stockUnits.values) {
      items.add(
        StockItem(
          stockUnit: stockUnit,
          quantity: ledger.inventory.stockFor(stockUnit.stockUnitId),
        ),
      );
    }
    items.sort((StockItem a, StockItem b) {
      final int byName = a.stockUnit.name.compareTo(b.stockUnit.name);
      if (byName != 0) {
        return byName;
      }
      final int byBarcode = a.stockUnit.barcode.compareTo(b.stockUnit.barcode);
      return byBarcode != 0
          ? byBarcode
          : a.stockUnit.unit.compareTo(b.stockUnit.unit);
    });
    return List<StockItem>.unmodifiable(items);
  }

  /// 单个规格的库存视图；不存在返回 null。
  StockItem? stockItem(String stockUnitId) {
    final LedgerProjection ledger = _ledger();
    final StockUnitRecord? stockUnit = ledger.stockUnits.stockUnit(stockUnitId);
    if (stockUnit == null) {
      return null;
    }
    return StockItem(
      stockUnit: stockUnit,
      quantity: ledger.inventory.stockFor(stockUnitId),
    );
  }

  /// 指定规格的库存流水，按发生顺序（HLC）升序。
  List<StockMovementRecord> movementsFor(String stockUnitId) {
    final List<StockMovementRecord> sorted =
        _ledger().inventory.movementsFor(stockUnitId).toList()
          ..sort((StockMovementRecord a, StockMovementRecord b) {
            final int byHlc = a.hlc.compareTo(b.hlc);
            return byHlc != 0 ? byHlc : a.eventId.compareTo(b.eventId);
          });
    return List<StockMovementRecord>.unmodifiable(sorted);
  }

  /// 列出库存单位：可按同款组 [groupId] 或库存单位 [stockUnitId] 过滤。
  ///
  /// 传入 [stockUnitId] 时返回该单位所在同款组的全部成员（未入组仅返回该单位）；
  /// 只传 [groupId] 时返回组内全部成员；都不传返回全店规格。
  List<StockUnitRecord> listStockUnits({String? groupId, String? stockUnitId}) {
    final LedgerProjection ledger = _ledger();
    if (groupId == null && stockUnitId == null) {
      return List<StockUnitRecord>.unmodifiable(
        ledger.stockUnits.stockUnits.values,
      );
    }
    final StockUnitRecord? anchor = stockUnitId == null
        ? null
        : ledger.stockUnits.stockUnit(stockUnitId);
    final String? effectiveGroupId = anchor?.groupId ?? groupId;
    if (effectiveGroupId != null) {
      final List<StockUnitRecord> members = ledger.stockUnits
          .stockUnitsForGroup(effectiveGroupId);
      if (members.isNotEmpty) {
        return members;
      }
    }
    if (anchor != null) {
      return List<StockUnitRecord>.unmodifiable(<StockUnitRecord>[anchor]);
    }
    return const <StockUnitRecord>[];
  }

  /// 按条码查找规格候选（条码可对应多个候选，需显式选择）。
  List<StockUnitRecord> findStockUnitsByBarcode(String barcode) {
    return _ledger().stockUnits.unitsForBarcode(barcode);
  }

  /// 新建规格：追加 `stock.unit.created` 事件。
  ///
  /// 同一 (barcode, unit) 全店唯一：重复创建显式抛 [StockUnitConflictException]。
  StockUnitRecord createStockUnit({
    required String barcode,
    required String unit,
    required int priceCents,
    String? name,
    String? category,
    String? operatorId,
  }) {
    final LedgerProjection ledger = _ledger();
    final normalizedBarcode = barcode.trim();
    final normalizedUnit = unit.trim();
    final normalizedName = (name ?? '').trim();
    if (normalizedBarcode.isEmpty) {
      throw ArgumentError('条码不能为空');
    }
    if (normalizedUnit.isEmpty) {
      throw ArgumentError('单位不能为空');
    }
    if (normalizedName.isEmpty) {
      throw ArgumentError('名称不能为空');
    }
    if (priceCents < 0) {
      throw ArgumentError('售价不能为负数');
    }
    if (ledger.stockUnits.stockUnitByBarcodeAndUnit(
          normalizedBarcode,
          normalizedUnit,
        ) !=
        null) {
      throw StockUnitConflictException(
        '规格已存在：$normalizedBarcode / $normalizedUnit',
      );
    }
    final String stockUnitId = newEventId();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockUnitCreated.wireName,
      payload: <String, Object?>{
        'stock_unit_id': stockUnitId,
        'name': normalizedName,
        'category': (category ?? '').trim(),
        'barcode': normalizedBarcode,
        'unit': normalizedUnit,
        'price_cents': priceCents,
        'operator_id': operatorId?.trim() ?? '',
      },
      now: _clock(),
    );
    return _ledger().stockUnits.stockUnit(stockUnitId)!;
  }

  /// 修改规格：追加 `stock.unit.updated` 事件。
  StockUnitRecord updateStockUnit({
    required String stockUnitId,
    String? name,
    String? category,
    String? barcode,
    String? unit,
    int? priceCents,
    String? operatorId,
    DateTime? effectiveAt,
  }) {
    final StockUnitRecord current = _requireStockUnit(stockUnitId);
    final Map<String, Object?> changes = <String, Object?>{};
    if (name != null && name.trim() != current.name) {
      changes['name'] = name.trim();
    }
    if (category != null && category.trim() != current.category) {
      changes['category'] = category.trim();
    }
    if (barcode != null && barcode.trim() != current.barcode) {
      changes['barcode'] = barcode.trim();
    }
    if (unit != null && unit.trim() != current.unit) {
      changes['unit'] = unit.trim();
    }
    if (priceCents != null && priceCents != current.priceCents) {
      if (priceCents < 0) {
        throw ArgumentError('售价不能为负数');
      }
      changes['price_cents'] = priceCents;
    }
    if (changes.isEmpty) {
      return current;
    }
    final String? newBarcode = changes['barcode'] as String?;
    final String? newUnit = changes['unit'] as String?;
    if (newBarcode != null || newUnit != null) {
      final existing = _ledger().stockUnits.stockUnitByBarcodeAndUnit(
        newBarcode ?? current.barcode,
        newUnit ?? current.unit,
      );
      if (existing != null && existing.stockUnitId != stockUnitId) {
        throw StockUnitConflictException(
          '规格已存在：${newBarcode ?? current.barcode} / '
          '${newUnit ?? current.unit}',
        );
      }
    }
    final Map<String, Object?> oldValues = <String, Object?>{
      for (final field in changes.keys)
        field: switch (field) {
          'name' => current.name,
          'category' => current.category,
          'barcode' => current.barcode,
          'unit' => current.unit,
          'price_cents' => current.priceCents,
          _ => null,
        },
    };
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockUnitUpdated.wireName,
      payload: <String, Object?>{
        'stock_unit_id': stockUnitId,
        'changed_fields': <Object?>[
          for (final entry in changes.entries)
            <String, Object?>{entry.key: entry.value},
        ],
        'old_values': oldValues,
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
        if (effectiveAt != null)
          'effective_at': effectiveAt.toUtc().toIso8601String(),
      },
      now: _clock(),
    );
    return _requireStockUnit(stockUnitId);
  }

  /// 停用规格：追加 `stock.unit.deactivated` 事件。
  StockUnitRecord deactivateStockUnit(String stockUnitId, {String? reason}) {
    _requireStockUnit(stockUnitId);
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockUnitDeactivated.wireName,
      payload: <String, Object?>{
        'stock_unit_id': stockUnitId,
        'reason': (reason ?? '').trim(),
      },
      now: _clock(),
    );
    return _requireStockUnit(stockUnitId);
  }

  /// 启用规格：追加 `stock.unit.reactivated` 事件。
  StockUnitRecord activateStockUnit(String stockUnitId) {
    _requireStockUnit(stockUnitId);
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockUnitReactivated.wireName,
      payload: <String, Object?>{'stock_unit_id': stockUnitId},
      now: _clock(),
    );
    return _requireStockUnit(stockUnitId);
  }

  /// 删除规格：先校验全部阻塞引用，再原子追加配对关闭与墓碑事件。
  ///
  /// 不检查 active：已停用规格只要零库存且无引用即可删除。存在任一阻塞
  /// 引用时一次性列出全部命中类型并抛 [StockUnitDeletionException]。
  void deleteStockUnit(
    String stockUnitId, {
    String reason = '误建/录入错误',
    String? operatorId,
  }) {
    final LedgerProjection ledger = _ledger();
    if (ledger.stockUnits.stockUnit(stockUnitId) == null) {
      throw StockUnitDeletionException('规格不存在或已删除');
    }
    final List<String> blockers = <String>[];
    if (ledger.inventory.stockFor(stockUnitId) != 0) {
      blockers.add('当前库存余额不为 0');
    }
    if (ledger.inventory.movementsFor(stockUnitId).isNotEmpty) {
      blockers.add('存在库存流水（含期初库存）');
    }
    if (ledger.sales.sales.values.any(
      (sale) => sale.lines.any((line) => line.stockUnitId == stockUnitId),
    )) {
      blockers.add('已被销售单引用');
    }
    if (ledger.purchases.purchasesForStockUnit(stockUnitId).isNotEmpty) {
      blockers.add('已被进货单引用');
    }
    if (ledger.stockUnits.unpacksFor(stockUnitId).isNotEmpty) {
      blockers.add('已被拆箱单引用');
    }
    if (blockers.isNotEmpty) {
      throw StockUnitDeletionException(
        '该规格暂不能删除：${blockers.join('、')}。请先改用「停用」。',
      );
    }
    final String trimmedOperator = (operatorId ?? '').trim();
    final String normalizedOperatorId = trimmedOperator.isEmpty
        ? '店员'
        : trimmedOperator;
    final String trimmedReason = reason.trim();
    final String normalizedReason = trimmedReason.isEmpty
        ? '误建/录入错误'
        : trimmedReason;
    final database = _eventStore.database;
    _withSqliteBusyRetry(() {
      database.execute('BEGIN IMMEDIATE');
      try {
        final List<String> pairIds =
            _ledger().stockUnits.pairs.values
                .where(
                  (pair) =>
                      pair.active &&
                      (pair.sourceStockUnitId == stockUnitId ||
                          pair.targetStockUnitId == stockUnitId),
                )
                .map((pair) => pair.pairId)
                .toList()
              ..sort();
        for (final String pairId in pairIds) {
          _eventStore.appendNew(
            storeId: _storeId,
            deviceId: _deviceId,
            type: LedgerEventType.stockUnitPairRemoved.wireName,
            payload: <String, Object?>{'pair_id': pairId, 'reason': '关联规格删除'},
            now: _clock(),
          );
        }
        _eventStore.appendNew(
          storeId: _storeId,
          deviceId: _deviceId,
          type: LedgerEventType.stockUnitDeleted.wireName,
          payload: <String, Object?>{
            'stock_unit_id': stockUnitId,
            'reason': normalizedReason,
            'operator_id': normalizedOperatorId,
          },
          now: _clock(),
        );
        database.execute('COMMIT');
      } catch (_) {
        database.execute('ROLLBACK');
        rethrow;
      }
    });
  }

  /// 把多条已存在可售商品一次绑定为同一个同款组：单事务写一个 group_id。
  ///
  /// 成员须至少两条、互不相同且全部 groupId == null，校验在 BEGIN IMMEDIATE
  /// 事务内重做以防并发重复入组；违反 BR-014 抛 [StockUnitGroupException]。
  /// 同组不等于拆箱方向，不写 stock.unit.pair 也不建议可拆配对（BR-016）。
  List<StockUnitRecord> createStockUnitGroup(
    List<String> stockUnitIds, {
    String? operatorId,
  }) {
    final List<String> memberIds = stockUnitIds.toSet().toList();
    if (memberIds.length < 2) {
      throw const StockUnitGroupException('至少选择两条规格才能关联');
    }
    final LedgerProjection ledger = _ledger();
    for (final String memberId in memberIds) {
      if (ledger.stockUnits.stockUnit(memberId) == null) {
        throw ArgumentError('规格不存在: $memberId');
      }
    }
    final String groupId = newEventId();
    final String normalizedOperator = operatorId?.trim() ?? '';
    final database = _eventStore.database;
    _withSqliteBusyRetry(() {
      database.execute('BEGIN IMMEDIATE');
      try {
        final current = _ledger().stockUnits;
        for (final String memberId in memberIds) {
          if (current.stockUnit(memberId)?.groupId != null) {
            throw const StockUnitGroupException('一个规格只能关联一个分组');
          }
        }
        for (final String memberId in memberIds) {
          _eventStore.appendNew(
            storeId: _storeId,
            deviceId: _deviceId,
            type: LedgerEventType.stockUnitGroupJoined.wireName,
            payload: <String, Object?>{
              'stock_unit_id': memberId,
              'group_id': groupId,
              'operator_id': normalizedOperator,
            },
            now: _clock(),
          );
        }
        database.execute('COMMIT');
      } catch (_) {
        database.execute('ROLLBACK');
        rethrow;
      }
    });
    final updated = _ledger().stockUnits;
    return List<StockUnitRecord>.unmodifiable(
      memberIds.map((String id) => updated.stockUnit(id)!).toList(),
    );
  }

  /// 把未入组规格并入指定规格所在同款组；两端均未入组时新建同款组。
  ///
  /// 一个可售商品至多属于一个同款组（BR-014）：已入组的规格再与不同组的
  /// 规格关联显式抛 [StockUnitGroupException]；已在同组重复关联幂等返回。
  /// 同组不等于拆箱方向，不写 stock.unit.pair 也不建议可拆配对（BR-016）。
  List<StockUnitRecord> joinStockUnitGroup({
    required String stockUnitId,
    required String otherStockUnitId,
    String? operatorId,
  }) {
    final LedgerProjection ledger = _ledger();
    final StockUnitRecord? unit = ledger.stockUnits.stockUnit(stockUnitId);
    final StockUnitRecord? other = ledger.stockUnits.stockUnit(
      otherStockUnitId,
    );
    if (unit == null) {
      throw ArgumentError('规格不存在: $stockUnitId');
    }
    if (other == null) {
      throw ArgumentError('规格不存在: $otherStockUnitId');
    }
    if (unit.stockUnitId == other.stockUnitId) {
      throw const StockUnitGroupException('规格不能关联自身');
    }
    if (unit.groupId != null &&
        other.groupId != null &&
        unit.groupId != other.groupId) {
      throw const StockUnitGroupException('一个规格只能关联一个分组');
    }
    if (unit.groupId != null && unit.groupId == other.groupId) {
      return List<StockUnitRecord>.unmodifiable(<StockUnitRecord>[unit, other]);
    }
    final String normalizedOperator = operatorId?.trim() ?? '';
    final database = _eventStore.database;
    _withSqliteBusyRetry(() {
      database.execute('BEGIN IMMEDIATE');
      try {
        final current = _ledger().stockUnits;
        final StockUnitRecord? currentUnit = current.stockUnit(stockUnitId);
        final StockUnitRecord? currentOther = current.stockUnit(
          otherStockUnitId,
        );
        if (currentUnit == null || currentOther == null) {
          throw ArgumentError('规格不存在');
        }
        if (currentUnit.groupId != null &&
            currentOther.groupId != null &&
            currentUnit.groupId != currentOther.groupId) {
          throw const StockUnitGroupException('一个规格只能关联一个分组');
        }
        if (currentUnit.groupId != null &&
            currentUnit.groupId == currentOther.groupId) {
          database.execute('COMMIT');
          return;
        }
        final String groupId =
            currentUnit.groupId ?? currentOther.groupId ?? newEventId();
        final List<String> memberIds = <String>[
          if (currentUnit.groupId == null) stockUnitId,
          if (currentOther.groupId == null) otherStockUnitId,
        ];
        for (final memberId in memberIds) {
          _eventStore.appendNew(
            storeId: _storeId,
            deviceId: _deviceId,
            type: LedgerEventType.stockUnitGroupJoined.wireName,
            payload: <String, Object?>{
              'stock_unit_id': memberId,
              'group_id': groupId,
              'operator_id': normalizedOperator,
            },
            now: _clock(),
          );
        }
        database.execute('COMMIT');
      } catch (_) {
        database.execute('ROLLBACK');
        rethrow;
      }
    });
    final updated = _ledger().stockUnits;
    return List<StockUnitRecord>.unmodifiable(<StockUnitRecord>[
      updated.stockUnit(stockUnitId)!,
      updated.stockUnit(otherStockUnitId)!,
    ]);
  }

  /// 指定同款组内的全部可售商品（平级互见）。
  List<StockUnitRecord> listStockUnitsForGroup(String groupId) {
    return _ledger().stockUnits.stockUnitsForGroup(groupId);
  }

  /// 指定同款组或库存单位下的全部可拆配对；都不传返回全店配对。
  List<StockUnitPairRecord> listStockUnitPairs({
    String? groupId,
    String? stockUnitId,
  }) {
    final LedgerProjection ledger = _ledger();
    final StockUnitRecord? anchor = stockUnitId == null
        ? null
        : ledger.stockUnits.stockUnit(stockUnitId);
    final String? effectiveGroupId = anchor?.groupId ?? groupId;
    final List<StockUnitPairRecord> pairs = ledger.stockUnits.pairs.values
        .where((StockUnitPairRecord pair) {
          if (groupId == null && stockUnitId == null) {
            return true;
          }
          if (effectiveGroupId != null &&
              ledger.stockUnits.stockUnit(pair.sourceStockUnitId)?.groupId ==
                  effectiveGroupId) {
            return true;
          }
          return stockUnitId != null &&
              (pair.sourceStockUnitId == stockUnitId ||
                  pair.targetStockUnitId == stockUnitId);
        })
        .toList();
    pairs.sort((StockUnitPairRecord a, StockUnitPairRecord b) {
      return a.pairId.compareTo(b.pairId);
    });
    return List<StockUnitPairRecord>.unmodifiable(pairs);
  }

  /// 指定规格相关的库存冲突记录；不传 stockUnitId 返回全店冲突。
  List<InventoryConflictRecord> listInventoryConflicts({String? stockUnitId}) {
    final List<InventoryConflictRecord> conflicts = _ledger()
        .inventory
        .conflicts
        .where(
          (InventoryConflictRecord conflict) =>
              stockUnitId == null || conflict.stockUnitId == stockUnitId,
        )
        .toList();
    conflicts.sort((InventoryConflictRecord a, InventoryConflictRecord b) {
      return a.eventId.compareTo(b.eventId);
    });
    return List<InventoryConflictRecord>.unmodifiable(conflicts);
  }

  /// source → target 的 active 可拆配对是否存在：只有配对存在才允许 stock.unpacked。
  bool hasActiveStockUnitPair(
    String sourceStockUnitId,
    String targetStockUnitId,
  ) {
    return _ledger().stockUnits.hasActivePair(
      sourceStockUnitId,
      targetStockUnitId,
    );
  }

  /// 建立可拆配对：追加 `stock.unit.pair.created` 事件。
  ///
  /// 可拆配对仅限同一同款组（groupId 非空且两端相同）：跨组或未入组显式抛
  /// [StockUnitPairException]。
  StockUnitPairRecord createStockUnitPair({
    required String sourceStockUnitId,
    required String targetStockUnitId,
    String? operatorId,
    String? pairId,
  }) {
    final LedgerProjection ledger = _ledger();
    final StockUnitRecord? source = ledger.stockUnits.stockUnit(
      sourceStockUnitId,
    );
    final StockUnitRecord? target = ledger.stockUnits.stockUnit(
      targetStockUnitId,
    );
    if (source == null) {
      throw ArgumentError('源规格不存在: $sourceStockUnitId');
    }
    if (target == null) {
      throw ArgumentError('目标规格不存在: $targetStockUnitId');
    }
    if (source.stockUnitId == target.stockUnitId) {
      throw const StockUnitPairException('可拆配对的源规格与目标规格不能相同');
    }
    if (source.groupId == null || source.groupId != target.groupId) {
      throw const StockUnitPairException('可拆配对仅限同一同款组，跨商品不允许');
    }
    if (!source.active || !target.active) {
      throw const StockUnitPairException('停用规格不可新增拆箱搭配');
    }
    final String resolvedPairId = pairId ?? newEventId();
    final StockUnitPairRecord? sameId = ledger.stockUnits.pairs[resolvedPairId];
    if (sameId != null) {
      if (sameId.sourceStockUnitId != sourceStockUnitId ||
          sameId.targetStockUnitId != targetStockUnitId) {
        throw StockUnitPairException('可拆配对 ID 已存在: $resolvedPairId');
      }
      if (sameId.active) {
        return sameId;
      }
    }
    if (ledger.stockUnits.hasActivePair(sourceStockUnitId, targetStockUnitId)) {
      throw const StockUnitPairException('可拆配对已存在');
    }
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockUnitPairCreated.wireName,
      payload: <String, Object?>{
        'pair_id': resolvedPairId,
        'source_stock_unit_id': sourceStockUnitId,
        'target_stock_unit_id': targetStockUnitId,
        'operator_id': operatorId?.trim() ?? '',
      },
      now: _clock(),
    );
    return _ledger().stockUnits.pair(resolvedPairId)!;
  }

  /// 移除可拆配对：追加 `stock.unit.pair.removed` 事件（active 置 false）。
  StockUnitPairRecord removeStockUnitPair({
    required String pairId,
    String? reason,
  }) {
    final StockUnitPairRecord? current = _ledger().stockUnits.pair(pairId);
    if (current == null) {
      throw ArgumentError('可拆配对不存在: $pairId');
    }
    if (!current.active) {
      return current;
    }
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockUnitPairRemoved.wireName,
      payload: <String, Object?>{
        'pair_id': pairId,
        'reason': (reason ?? '').trim(),
      },
      now: _clock(),
    );
    return _ledger().stockUnits.pair(pairId)!;
  }

  /// 指定规格相关的拆箱单（作为源或目标），按发生时间（HLC）升序。
  List<StockUnpackRecord> stockUnpacksFor(String stockUnitId) {
    final List<StockUnpackRecord> sorted =
        _ledger().stockUnits.unpacksFor(stockUnitId).toList()
          ..sort((StockUnpackRecord a, StockUnpackRecord b) {
            final int byHlc = a.hlc.compareTo(b.hlc);
            return byHlc != 0 ? byHlc : a.eventId.compareTo(b.eventId);
          });
    return List<StockUnpackRecord>.unmodifiable(sorted);
  }

  /// 全店拆箱单，按发生时间（HLC）升序。
  List<StockUnpackRecord> listStockUnpacks() {
    final List<StockUnpackRecord> sorted =
        _ledger().stockUnits.allUnpacks.toList()
          ..sort((StockUnpackRecord a, StockUnpackRecord b) {
            final int byHlc = a.hlc.compareTo(b.hlc);
            return byHlc != 0 ? byHlc : a.eventId.compareTo(b.eventId);
          });
    return List<StockUnpackRecord>.unmodifiable(sorted);
  }

  /// 记录拆箱单：追加一条 `stock.unpacked` 原子事件。
  ///
  /// 一条事件原子生效：源规格 −1、目标规格 +actual_qty（不另写
  /// stock.moved）。前置 active 的 source → target 可拆配对存在、源库存
  /// ≥1；实点数量为 integer ≥0（0 表示空箱/全损，必填 note）。
  /// 日常拆箱只记操作人，不要求授权人、管理授权码。
  StockUnpackRecord recordStockUnpack({
    required String sourceStockUnitId,
    required String targetStockUnitId,
    required int actualQty,
    required String operatorId,
    String authorizedBy = '',
    String authorizationCode = '',
    String? note,
  }) {
    final LedgerProjection ledger = _ledger();
    final StockUnitRecord? source = ledger.stockUnits.stockUnit(
      sourceStockUnitId,
    );
    if (source == null) {
      throw ArgumentError('源规格不存在: $sourceStockUnitId');
    }
    final StockUnitRecord? target = ledger.stockUnits.stockUnit(
      targetStockUnitId,
    );
    if (target == null) {
      throw ArgumentError('目标规格不存在: $targetStockUnitId');
    }
    if (sourceStockUnitId == targetStockUnitId) {
      throw ArgumentError('拆箱单的源规格与目标规格不能相同');
    }
    if (!source.active || !target.active) {
      throw const StockUnitPairException('停用规格不可作为拆箱源或目标');
    }
    if (!ledger.stockUnits.hasActivePair(
      sourceStockUnitId,
      targetStockUnitId,
    )) {
      throw const StockUnitPairException('只有 active 的可拆配对存在才允许 stock.unpacked');
    }
    if (actualQty < 0) {
      throw ArgumentError('实点数量不能为负数');
    }
    final String normalizedNote = (note ?? '').trim();
    if (actualQty == 0 && normalizedNote.isEmpty) {
      throw ArgumentError('实点数量为 0 时必须填写备注');
    }
    final String normalizedOperator = operatorId.trim();
    if (normalizedOperator.isEmpty) {
      throw ArgumentError('操作人不能为空');
    }
    final String normalizedAuthorizer = authorizedBy.trim();
    final database = _eventStore.database;
    late String unpackId;
    _withSqliteBusyRetry(() {
      database.execute('BEGIN IMMEDIATE');
      try {
        final LedgerProjection ledgerNow = _ledger();
        final StockUnitRecord? sourceNow = ledgerNow.stockUnits.stockUnit(
          sourceStockUnitId,
        );
        final StockUnitRecord? targetNow = ledgerNow.stockUnits.stockUnit(
          targetStockUnitId,
        );
        if ((sourceNow != null && !sourceNow.active) ||
            (targetNow != null && !targetNow.active)) {
          throw const StockUnitPairException('停用规格不可作为拆箱源或目标');
        }
        if (!ledgerNow.stockUnits.hasActivePair(
          sourceStockUnitId,
          targetStockUnitId,
        )) {
          throw const StockUnitPairException(
            '只有 active 的可拆配对存在才允许 stock.unpacked',
          );
        }
        if (ledgerNow.inventory.stockFor(sourceStockUnitId) < 1) {
          throw ArgumentError('库存不足：源规格库存必须 ≥1，请先拆箱');
        }
        unpackId = newEventId();
        _eventStore.appendNew(
          storeId: _storeId,
          deviceId: _deviceId,
          type: LedgerEventType.stockUnpacked.wireName,
          payload: <String, Object?>{
            'unpack_id': unpackId,
            'source_stock_unit_id': sourceStockUnitId,
            'target_stock_unit_id': targetStockUnitId,
            'actual_qty': actualQty,
            'operator_id': normalizedOperator,
            'authorized_by': normalizedAuthorizer,
            'note': normalizedNote,
          },
          now: _clock(),
        );
        database.execute('COMMIT');
      } catch (_) {
        database.execute('ROLLBACK');
        rethrow;
      }
    });
    return _ledger().stockUnits.unpack(unpackId)!;
  }

  /// 录入一条库存变动，追加 `stock.moved` 事件。
  ///
  /// 入库/出库数量必须大于 0；盘点数量是实盘数量，可为 0。
  /// 盘点属敏感操作，必须校验管理授权码并记录授权人；入库/出库只需
  /// 记录操作人。
  StockMovementRecord recordMovement({
    required String stockUnitId,
    required StockDirection direction,
    required num qty,
    required String operatorId,
    required String authorizedBy,
    String authorizationCode = '',
    String? reason,
    String reference = '',
  }) {
    _requireStockUnit(stockUnitId);
    _validateQuantity(direction, qty);
    final String normalizedOperator = operatorId.trim();
    if (normalizedOperator.isEmpty) {
      throw ArgumentError('操作人不能为空');
    }
    final String normalizedAuthorizer = authorizedBy.trim();
    if (direction == StockDirection.stocktake && normalizedAuthorizer.isEmpty) {
      throw ArgumentError('盘点必须填写授权人');
    }
    if (direction == StockDirection.stocktake &&
        !_permissions.canPerformSensitiveOperations) {
      throw StockPermissionException('当前员工角色无盘点权限，请切换老板角色');
    }
    if (direction == StockDirection.stocktake &&
        !_permissions.verifyManagerPin(authorizationCode)) {
      throw StockPermissionException('管理授权码不正确，操作未生效');
    }
    final String movementId = newEventId();
    final String trimmedReason = reason?.trim() ?? '';
    final database = _eventStore.database;
    _withSqliteBusyRetry(() {
      database.execute('BEGIN IMMEDIATE');
      try {
        final num currentStock = _ledger().inventory.stockFor(stockUnitId);
        final num delta = switch (direction) {
          StockDirection.inbound => qty,
          StockDirection.outbound => -qty,
          StockDirection.stocktake => qty - currentStock,
        };
        if (currentStock + delta < 0) {
          throw ArgumentError(
            '库存不足：当前库存 $currentStock，本次${direction.label} $qty，请先拆箱',
          );
        }
        _eventStore.appendNew(
          storeId: _storeId,
          deviceId: _deviceId,
          type: LedgerEventType.stockMoved.wireName,
          payload: <String, Object?>{
            'movement_id': movementId,
            'stock_unit_id': stockUnitId,
            'direction': direction.wireName,
            'qty': qty,
            'delta': delta,
            'reason': trimmedReason.isEmpty ? direction.label : trimmedReason,
            'reference': reference.trim(),
            'operator_id': normalizedOperator,
            'authorized_by': normalizedAuthorizer,
          },
          now: _clock(),
        );
        database.execute('COMMIT');
      } catch (_) {
        database.execute('ROLLBACK');
        rethrow;
      }
    });
    return _ledger().inventory
        .movementsFor(stockUnitId)
        .lastWhere(
          (StockMovementRecord record) => record.movementId == movementId,
        );
  }

  /// 全店进货单，按发生时间（HLC）升序。
  List<PurchaseRecord> listPurchases() {
    final List<PurchaseRecord> sorted =
        _ledger().purchases.allPurchases.toList()
          ..sort((PurchaseRecord a, PurchaseRecord b) {
            final int byHlc = a.hlc.compareTo(b.hlc);
            return byHlc != 0 ? byHlc : a.eventId.compareTo(b.eventId);
          });
    return List<PurchaseRecord>.unmodifiable(sorted);
  }

  /// 记录进货单：追加 `purchase.received` 事件。
  ///
  /// 只记实付总额 [totalPaidCents]（可选，缺省 null），不设任何单价格 /
  /// 成本字段；apply 后每行规格 +qty（进货入库）。
  PurchaseRecord recordPurchase({
    required List<PurchaseLine> lines,
    int? totalPaidCents,
    String? note,
    required String operatorId,
    required String authorizedBy,
  }) {
    if (lines.isEmpty) {
      throw ArgumentError('进货单至少需要一行');
    }
    if (totalPaidCents != null && totalPaidCents < 0) {
      throw ArgumentError('实付总额不能为负数');
    }
    final LedgerProjection ledger = _ledger();
    for (final PurchaseLine line in lines) {
      if (line.qty <= 0) {
        throw ArgumentError('进货数量必须大于 0');
      }
      if (ledger.stockUnits.stockUnit(line.stockUnitId) == null) {
        throw ArgumentError('规格不存在: ${line.stockUnitId}');
      }
    }
    final String normalizedOperator = operatorId.trim();
    if (normalizedOperator.isEmpty) {
      throw ArgumentError('操作人不能为空');
    }
    final String normalizedAuthorizer = authorizedBy.trim();
    if (normalizedAuthorizer.isEmpty) {
      throw ArgumentError('授权人不能为空');
    }
    final String purchaseId = newEventId();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.purchaseReceived.wireName,
      payload: <String, Object?>{
        'purchase_id': purchaseId,
        'lines': <Object?>[
          for (final PurchaseLine line in lines)
            <String, Object?>{
              'stock_unit_id': line.stockUnitId,
              'qty': line.qty,
            },
        ],
        'total_paid_cents': totalPaidCents,
        'note': (note ?? '').trim(),
        'operator_id': normalizedOperator,
        'authorized_by': normalizedAuthorizer,
      },
      now: _clock(),
    );
    return _ledger().purchases.purchase(purchaseId)!;
  }

  /// 成本核算可选模块开关：`store.settings_updated` 的
  /// `cost_accounting_enabled`，默认 false。
  bool get costAccountingEnabled => _ledger().settings.costAccountingEnabled;

  /// 设置成本核算可选模块开关（`store.settings_updated` 事件）。
  void setCostAccountingEnabled(bool enabled, {String operatorId = '店长'}) {
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.storeSettingsUpdated.wireName,
      payload: <String, Object?>{
        'key': StoreSettingsProjection.costAccountingEnabledKey,
        'value': enabled,
        'operator_id': operatorId.trim(),
      },
      now: _clock(),
    );
  }

  /// 成本核算只读汇总：total_paid_cents 累计与按规格的简单平均。
  CostAccountingSummary costAccountingSummary() {
    final LedgerProjection ledger = _ledger();
    var totalPaidCents = 0;
    final Map<String, int> qtyByStockUnit = <String, int>{};
    final Map<String, double> paidByStockUnit = <String, double>{};
    for (final PurchaseRecord purchase in ledger.purchases.allPurchases) {
      final int? paid = purchase.totalPaidCents;
      if (paid == null) {
        continue;
      }
      totalPaidCents += paid;
      var totalQty = 0;
      for (final PurchaseLine line in purchase.lines) {
        totalQty += line.qty;
      }
      if (totalQty <= 0) {
        continue;
      }
      for (final PurchaseLine line in purchase.lines) {
        qtyByStockUnit[line.stockUnitId] =
            (qtyByStockUnit[line.stockUnitId] ?? 0) + line.qty;
        paidByStockUnit[line.stockUnitId] =
            (paidByStockUnit[line.stockUnitId] ?? 0) +
            paid * line.qty / totalQty;
      }
    }
    final List<StockUnitCostAverage> rows = <StockUnitCostAverage>[];
    for (final MapEntry<String, int> entry in qtyByStockUnit.entries) {
      final StockUnitRecord? stockUnit = ledger.stockUnits.stockUnit(entry.key);
      rows.add(
        StockUnitCostAverage(
          stockUnitId: entry.key,
          productName: stockUnit?.name ?? '',
          unit: stockUnit?.unit ?? '',
          totalQty: entry.value,
          totalPaidCents: paidByStockUnit[entry.key] ?? 0.0,
          averageCents: (paidByStockUnit[entry.key] ?? 0.0) / entry.value,
        ),
      );
    }
    rows.sort((StockUnitCostAverage a, StockUnitCostAverage b) {
      return a.productName.compareTo(b.productName);
    });
    return CostAccountingSummary(
      totalPaidCents: totalPaidCents,
      rows: List<StockUnitCostAverage>.unmodifiable(rows),
    );
  }

  LedgerProjection _ledger() {
    if (!_projectionStore.isBuilt) {
      return _projectionStore.restore();
    }
    return _projectionStore.refresh();
  }

  StockUnitRecord _requireStockUnit(String stockUnitId) {
    final StockUnitRecord? record = _ledger().stockUnits.stockUnit(stockUnitId);
    if (record == null) {
      throw ArgumentError('规格不存在: $stockUnitId');
    }
    return record;
  }

  static void _validateQuantity(StockDirection direction, num qty) {
    switch (direction) {
      case StockDirection.inbound:
      case StockDirection.outbound:
        if (qty <= 0) {
          throw ArgumentError('${direction.label}数量必须大于 0');
        }
      case StockDirection.stocktake:
        if (qty < 0) {
          throw ArgumentError('盘点数量不能为负数');
        }
    }
  }
}
