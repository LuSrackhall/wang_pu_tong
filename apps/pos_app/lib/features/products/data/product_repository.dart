import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../product_package/domain/product_package_models.dart';
import '../../product_package/domain/product_package_spec.dart';
import '../../store_identity/data/store_identity_service.dart';

/// 商品资料业务校验错误。
final class ProductValidationException implements Exception {
  ProductValidationException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 商品档案包导入中因目标侧组结构冲突或端点歧义而整批拒绝的错误。
///
/// 与「预检后数据变化」的 [ProductValidationException] 区分：本错误由文件声明与
/// 目标侧现有组结构（或同 `(条码, 单位)` 多条规格）的确定性矛盾触发，重试不会成功，
/// 必须在 `appendBatch` 前整批拒绝，由调用方直接展示冲突原因。
final class ProductPackageRelationConflictException implements Exception {
  ProductPackageRelationConflictException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// v2 商品档案包关联导入声明（同款组与显式拆箱搭配方向）。
class ProductPackageRelationImport {
  const ProductPackageRelationImport({
    required this.formatVersion,
    this.groups = const <ProductPackageGroup>[],
    this.pairs = const <ProductPackagePair>[],
    this.rowUnits = const <(String sku, String unit)>[],
  });

  final int formatVersion;
  final List<ProductPackageGroup> groups;
  final List<ProductPackagePair> pairs;

  /// 文件内全部有效商品行的 `(sku, unit)` 复合键（含默认 skip 的已存在行）。
  final List<(String sku, String unit)> rowUnits;
}

/// 可售商品详情：当前资料与价格历史。
class ProductDetail {
  const ProductDetail({required this.product, required this.priceHistory});

  final StockUnitRecord product;
  final List<StockUnitPriceChangeRecord> priceHistory;
}

/// 商品档案包批量导入的写入结果。
///
/// [eventCount] 为实际插入的事件数（新增行停用时同批补一条 stock.unit.deactivated，
/// v2 关联导入还包含本批追加的组与配对事件），
/// [createdCount] / [updatedCount] 为实际生效的新增/更新商品数。
class ProductPackageImportWriteResult {
  const ProductPackageImportWriteResult({
    required this.createdCount,
    required this.updatedCount,
    required this.eventCount,
    this.groupCount = 0,
    this.pairCount = 0,
    this.skippedPairCount = 0,
    this.warnings = const <String>[],
  });

  final int createdCount;
  final int updatedCount;
  final int eventCount;

  /// 本批新建并写入成员关联的同款组数量。
  final int groupCount;

  /// 实际写入 `stock.unit.pair.created` 的拆箱搭配条数。
  final int pairCount;

  /// 因端点未映射、停用或两端不同款组等原因跳过的搭配方向条数。
  final int skippedPairCount;

  /// 跳过搭配的逐条说明（`跳过拆箱搭配 $sourceSku → $targetSku：原因`）。
  final List<String> warnings;
}

/// 商品资料与价格仓储。
///
/// 所有写操作只追加领域事件，再通过投影得到当前商品状态；历史事件不可改写。
class ProductRepository {
  ProductRepository({
    required SqliteEventStore eventStore,
    required SqliteProjectionStore projectionStore,
    required String storeId,
    required String deviceId,
    DateTime Function()? clock,
  }) : _eventStore = eventStore,
       _projectionStore = projectionStore,
       _storeId = storeId,
       _deviceId = deviceId,
       _clock = clock ?? DateTime.now;

  /// 从事件存储打开仓储，店铺身份由 [StoreIdentityService] 统一初始化。
  factory ProductRepository.open(
    SqliteEventStore eventStore, {
    DateTime Function()? clock,
  }) {
    final StoreIdentity identity = ensureStoreIdentity(eventStore);
    final String deviceId = ensureDeviceId(eventStore);
    return ProductRepository(
      eventStore: eventStore,
      projectionStore: SqliteProjectionStore(eventStore),
      storeId: identity.storeId,
      deviceId: deviceId,
      clock: clock,
    );
  }

  final SqliteEventStore _eventStore;
  final SqliteProjectionStore _projectionStore;
  final String _storeId;
  final String _deviceId;
  final DateTime Function() _clock;

  /// 当前店铺 ID。
  String get storeId => _storeId;

  /// 指定规格当前投影库存；负库存照常返回。
  num stockForStockUnit(String stockUnitId) =>
      _ledger().inventory.stockFor(stockUnitId);

  /// 全部规格，按同款组、条码与单位排序。
  List<StockUnitRecord> listStockUnits() {
    final units = _ledger().stockUnits.stockUnits.values.toList()
      ..sort((a, b) {
        final byGroup = (a.groupId ?? a.stockUnitId).compareTo(
          b.groupId ?? b.stockUnitId,
        );
        if (byGroup != 0) {
          return byGroup;
        }
        final byBarcode = a.barcode.compareTo(b.barcode);
        return byBarcode != 0 ? byBarcode : a.unit.compareTo(b.unit);
      });
    return List<StockUnitRecord>.unmodifiable(units);
  }

  /// 全店规格列表，供「添加规格」从已有规格选择。
  List<StockUnitRecord> listAllStockUnits() => listStockUnits();

  /// 按条码精确查找规格候选。
  List<StockUnitRecord> findStockUnitsByBarcode(String barcode) {
    return _ledger().stockUnits.unitsForBarcode(barcode.trim());
  }

  StockUnitRecord? stockUnit(String stockUnitId) =>
      _ledger().stockUnits.stockUnit(stockUnitId);

  /// 按条码精确查询库存单位（只读）；编辑时可用 [excludeStockUnitId] 排除自身。
  List<StockUnitRecord> listStockUnitsByBarcode(
    String barcode, {
    String? excludeStockUnitId,
  }) {
    final normalized = barcode.trim();
    final matches = listStockUnits()
        .where(
          (StockUnitRecord unit) =>
              unit.stockUnitId != excludeStockUnitId &&
              unit.barcode.trim() == normalized,
        )
        .toList(growable: false);
    return List<StockUnitRecord>.unmodifiable(matches);
  }

  /// 单个可售商品（库存单位）的详情；不存在返回 null。
  ProductDetail? productDetail(String stockUnitId) {
    final record = _ledger().stockUnits.stockUnit(stockUnitId);
    if (record == null) {
      return null;
    }
    return ProductDetail(
      product: record,
      priceHistory: _sortedPriceHistory(_stockUnitPriceHistory(stockUnitId)),
    );
  }

  List<StockUnitPriceChangeRecord> _stockUnitPriceHistory(String stockUnitId) {
    return _ledger().stockUnits.priceHistory(stockUnitId);
  }

  /// 商品建档：只追加一条 `stock.unit.created` 可售商品记录。
  ///
  /// [initialStock] 大于 0 时追加一条 `stock.moved` 期初库存事件，
  /// 让新建商品可以同时录入期初库存；库存仍由事件投影计算。
  StockUnitRecord createProduct({
    required String sku,
    required String name,
    required String category,
    required String unit,
    required Money initialPrice,
    num initialStock = 0,
    String? operatorId,
  }) {
    final normalizedBarcode = _requiredText(sku, '条码');
    final normalizedName = _requiredText(name, '商品名称');
    final normalizedUnit = _requiredText(unit, '单位');
    if (initialPrice.isNegative) {
      throw ArgumentError('初始售价不能为负数');
    }
    _requireNonNegative(initialStock, '初始库存');
    if (_ledger().stockUnits.stockUnitByBarcodeAndUnit(
          normalizedBarcode,
          normalizedUnit,
        ) !=
        null) {
      throw StockUnitConflictException('条码已存在：$normalizedBarcode');
    }
    final String stockUnitId = newEventId();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockUnitCreated.wireName,
      payload: <String, Object?>{
        'stock_unit_id': stockUnitId,
        'name': normalizedName,
        'category': category.trim(),
        'barcode': normalizedBarcode,
        'unit': normalizedUnit,
        'price_cents': initialPrice.cents,
        'operator_id': operatorId?.trim() ?? '',
      },
    );
    if (initialStock > 0) {
      _eventStore.appendNew(
        storeId: _storeId,
        deviceId: _deviceId,
        type: LedgerEventType.stockMoved.wireName,
        payload: <String, Object?>{
          'movement_id': newEventId(),
          'stock_unit_id': stockUnitId,
          'direction': 'in',
          'qty': initialStock,
          'delta': initialStock,
          'reason': '期初库存',
          'reference': '',
          if (operatorId != null && operatorId.trim().isNotEmpty)
            'operator_id': operatorId.trim(),
        },
      );
    }
    return _ledger().stockUnits.stockUnit(stockUnitId)!;
  }

  /// 编辑可售商品资料，写单条 `stock.unit.updated` 事件。
  ///
  /// 只有实际发生变化的字段会写入 `changed_fields`，并在 `old_values`
  /// 中保留变更前的值，供审计与字段级 LWW 合并使用。
  StockUnitRecord updateStockUnit({
    required String stockUnitId,
    String? name,
    String? category,
    String? operatorId,
  }) {
    final StockUnitRecord? current = _ledger().stockUnits.stockUnit(
      stockUnitId,
    );
    if (current == null) {
      throw ArgumentError('规格不存在: $stockUnitId');
    }
    final String? effectiveOperator = operatorId?.trim();
    final Map<String, Object?> changes = <String, Object?>{};
    if (name != null) {
      final String value = _requiredText(name, '商品名称');
      if (value != current.name) {
        changes['name'] = value;
      }
    }
    if (category != null && category.trim() != current.category) {
      changes['category'] = category.trim();
    }
    if (changes.isEmpty) {
      return current;
    }
    final Map<String, Object?> oldValues = <String, Object?>{
      for (final String field in changes.keys)
        field: _unitField(current, field),
    };
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockUnitUpdated.wireName,
      payload: <String, Object?>{
        'stock_unit_id': stockUnitId,
        'changed_fields': <Object?>[
          for (final MapEntry<String, Object?> entry in changes.entries)
            <String, Object?>{entry.key: entry.value},
        ],
        'old_values': oldValues,
        if (effectiveOperator != null && effectiveOperator.isNotEmpty)
          'operator_id': effectiveOperator,
      },
      now: _clock(),
    );
    return _ledger().stockUnits.stockUnit(stockUnitId)!;
  }

  /// 指定可售商品的库存单位价格历史，按发生顺序（HLC）升序。
  List<StockUnitPriceChangeRecord> priceHistory(String stockUnitId) {
    return _sortedPriceHistory(_stockUnitPriceHistory(stockUnitId));
  }

  /// 确认导入商品档案包：把新增/更新行转成领域事件，同批事务写入。
  ///
  /// 新增行写 `stock.unit.created`（可售商品 = 库存单位），状态为停用时同批补
  /// 一条 `stock.unit.deactivated`。更新行转 `stock.unit.updated`，
  /// `changed_fields`/`old_values` 只允许 name/category/unit，
  /// 绝不携带价格字段，只写 `stock.unit.updated`。
  ///
  /// 事件序号从 [SqliteEventStore.nextSeq] 连续分配，HLC 以 [Hlc.now] 串行推进，
  /// 与 [SqliteEventStore.appendNewBatch] 口径一致；整批 [SqliteEventStore.appendBatch]
  /// 单事务写入，任一步异常回滚，绝不直接改投影。
  ///
  /// 提交前按最新投影重新核验：更新行的条码必须仍存在，新增行的 (条码, 单位)
  /// 必须仍未被占用，否则抛出 [ProductValidationException] 要求重新预检。
  ProductPackageImportWriteResult importProductPackageRows({
    required Iterable<ProductPackageProduct> creates,
    Iterable<ProductPackageProduct> updates = const <ProductPackageProduct>[],
    String? operatorId,
    ProductPackageRelationImport? relations,
  }) {
    final List<ProductPackageProduct> createList = creates.toList(
      growable: false,
    );
    final List<ProductPackageProduct> updateList = updates.toList(
      growable: false,
    );
    final bool hasRelations = relations != null && relations.formatVersion >= 2;
    if (createList.isEmpty && updateList.isEmpty && !hasRelations) {
      return const ProductPackageImportWriteResult(
        createdCount: 0,
        updatedCount: 0,
        eventCount: 0,
      );
    }

    final List<StockUnitRecord> stockUnits = _ledger()
        .stockUnits
        .stockUnits
        .values
        .toList(growable: false);

    final Map<(String, String), List<StockUnitRecord>>
    existingByBarcodeAndUnit = <(String, String), List<StockUnitRecord>>{};
    for (final StockUnitRecord record in stockUnits) {
      existingByBarcodeAndUnit
          .putIfAbsent((record.barcode, record.unit), () => <StockUnitRecord>[])
          .add(record);
    }

    List<StockUnitRecord> matchingByBarcodeAndUnit(
      String barcode,
      String unit,
    ) {
      return List<StockUnitRecord>.unmodifiable(
        existingByBarcodeAndUnit[(barcode, unit)] ?? const <StockUnitRecord>[],
      );
    }

    StockUnitRecord? unitsByBarcodeAndUnit(String barcode, String unit) {
      final List<StockUnitRecord> matches = matchingByBarcodeAndUnit(
        barcode,
        unit,
      );
      return matches.isEmpty ? null : matches.first;
    }

    StockUnitRecord? unitByBarcode(String barcode) {
      for (final StockUnitRecord record in stockUnits) {
        if (record.barcode == barcode) {
          return record;
        }
      }
      return null;
    }

    // 本批内存待提交状态：stockUnitId -> (groupId, active)。
    final Map<String, String?> pendingGroupIds = <String, String?>{
      for (final StockUnitRecord record in stockUnits)
        record.stockUnitId: record.groupId,
    };
    final Map<String, bool> pendingActive = <String, bool>{
      for (final StockUnitRecord record in stockUnits)
        record.stockUnitId: record.active,
    };

    final List<Map<String, Object?>> payloads = <Map<String, Object?>>[];
    final Map<(String sku, String unit), String> barcodeToStockUnitId =
        <(String sku, String unit), String>{};
    final Set<String> createdKeys = <String>{};

    for (final ProductPackageProduct product in createList) {
      final String barcode = _requiredText(product.sku, '条码');
      final String name = _requiredText(product.name, '商品名称');
      final String unit = _requiredText(product.unit, '单位');
      final Money initialPrice = Money.fromYuan(product.initialPrice);
      if (initialPrice.isNegative) {
        throw ArgumentError('初始售价不能为负数');
      }
      if (unitsByBarcodeAndUnit(barcode, unit) != null) {
        throw ProductValidationException('规格已存在：$barcode / $unit');
      }
      if (!createdKeys.add('$barcode\u0000$unit')) {
        throw ProductValidationException('同批新增重复规格：$barcode / $unit');
      }
      final String stockUnitId = newEventId();
      barcodeToStockUnitId[(barcode, unit)] = stockUnitId;
      pendingGroupIds[stockUnitId] = null;
      pendingActive[stockUnitId] = product.active;
      payloads.add(<String, Object?>{
        'type': LedgerEventType.stockUnitCreated.wireName,
        'payload': <String, Object?>{
          'stock_unit_id': stockUnitId,
          'name': name,
          'category': product.category.trim(),
          'barcode': barcode,
          'unit': unit,
          'price_cents': initialPrice.cents,
          'operator_id': operatorId?.trim() ?? '',
        },
      });
      if (!product.active) {
        payloads.add(<String, Object?>{
          'type': LedgerEventType.stockUnitDeactivated.wireName,
          'payload': <String, Object?>{
            'stock_unit_id': stockUnitId,
            'reason': '',
          },
        });
      }
    }

    for (final ProductPackageProduct product in updateList) {
      final String barcode = _requiredText(product.sku, '条码');
      final StockUnitRecord? current = unitByBarcode(barcode);
      if (current == null) {
        throw ProductValidationException('规格已不存在：$barcode（请重新预检）');
      }
      final String unit = product.unit.trim().isEmpty
          ? current.unit
          : product.unit.trim();
      final List<StockUnitRecord> unitMatches = matchingByBarcodeAndUnit(
        barcode,
        unit,
      );
      if (hasRelations && unitMatches.length > 1) {
        throw ProductPackageRelationConflictException(
          '规格 $barcode / $unit 在目标侧匹配到多条记录（含 groupId：'
          '${unitMatches.map((StockUnitRecord u) => u.groupId ?? u.stockUnitId).join('、')}），'
          '无法唯一确定关联规格，整批未导入',
        );
      }
      final String effectiveStockUnitId = unitMatches.isNotEmpty
          ? unitMatches.first.stockUnitId
          : current.stockUnitId;
      final Map<String, Object?> changes = <String, Object?>{};
      final String name = _requiredText(product.name, '商品名称');
      if (name != current.name) {
        changes['name'] = name;
      }
      final String category = product.category.trim();
      if (category != current.category) {
        changes['category'] = category;
      }
      if (unit != current.unit) {
        changes['unit'] = unit;
      }
      barcodeToStockUnitId[(barcode, unit)] = effectiveStockUnitId;
      pendingGroupIds[effectiveStockUnitId] = current.groupId;
      pendingActive[effectiveStockUnitId] = current.active;
      if (changes.isEmpty) {
        continue;
      }
      final Map<String, Object?> oldValues = <String, Object?>{
        for (final String field in changes.keys)
          field: switch (field) {
            'name' => current.name,
            'category' => current.category,
            'unit' => current.unit,
            _ => null,
          },
      };
      payloads.add(<String, Object?>{
        'type': LedgerEventType.stockUnitUpdated.wireName,
        'payload': <String, Object?>{
          'stock_unit_id': current.stockUnitId,
          'changed_fields': <Object?>[
            for (final MapEntry<String, Object?> entry in changes.entries)
              <String, Object?>{entry.key: entry.value},
          ],
          'old_values': oldValues,
          if (operatorId != null && operatorId.trim().isNotEmpty)
            'operator_id': operatorId.trim(),
        },
      });
    }

    // existing/skip 行不进入 creates/updates，按 `(sku, unit)` 复合键补全目标侧映射。
    if (relations != null) {
      for (final (String sku, String unit) in relations.rowUnits) {
        final (String, String) key = (sku.trim(), unit.trim());
        if (barcodeToStockUnitId.containsKey(key)) {
          continue;
        }
        final List<StockUnitRecord> matches = matchingByBarcodeAndUnit(
          key.$1,
          key.$2,
        );
        if (matches.length > 1) {
          throw ProductPackageRelationConflictException(
            '规格 ${key.$1} / ${key.$2} 在目标侧匹配到多条记录（含 groupId：'
            '${matches.map((StockUnitRecord u) => u.groupId ?? u.stockUnitId).join('、')}），'
            '无法唯一确定关联规格，整批未导入',
          );
        }
        if (matches.length == 1) {
          final StockUnitRecord record = matches.first;
          barcodeToStockUnitId[key] = record.stockUnitId;
          pendingGroupIds[record.stockUnitId] = record.groupId;
          pendingActive[record.stockUnitId] = record.active;
        }
      }
    }

    int groupCount = 0;
    int pairCount = 0;
    int skippedPairCount = 0;
    final List<String> warnings = <String>[];

    if (hasRelations) {
      // 目标侧现有组：按 groupId 分组后用成员条码集合重算 group_key。
      final Map<String, List<StockUnitRecord>> existingGroups =
          <String, List<StockUnitRecord>>{};
      for (final StockUnitRecord record in stockUnits) {
        final String? groupId = record.groupId;
        if (groupId != null && groupId.isNotEmpty) {
          existingGroups
              .putIfAbsent(groupId, () => <StockUnitRecord>[])
              .add(record);
        }
      }
      final Map<String, List<String>> existingGroupIdsByKey =
          <String, List<String>>{};
      final Map<String, Set<String>> existingBarcodesByGroupId =
          <String, Set<String>>{};
      existingGroups.forEach((String groupId, List<StockUnitRecord> members) {
        final Set<String> barcodes = <String>{
          for (final StockUnitRecord member in members) member.barcode,
        };
        existingBarcodesByGroupId[groupId] = barcodes;
        final String key = productPackageGroupKeyFor(barcodes);
        existingGroupIdsByKey.putIfAbsent(key, () => <String>[]).add(groupId);
      });

      // 关联端点解析：优先按行 (sku, unit) 映射；同条码在本批映射到多个不同
      // stockUnitId（多单位规格）时不静默取首条，仅映射唯一时才回退到条码键。
      final Map<String, Set<String>> stockUnitIdsByBarcode =
          <String, Set<String>>{};
      barcodeToStockUnitId.forEach((
        (String sku, String unit) key,
        String stockUnitId,
      ) {
        stockUnitIdsByBarcode
            .putIfAbsent(key.$1, () => <String>{})
            .add(stockUnitId);
      });

      List<String> resolveGroupStockUnitIds(String sku) {
        final List<String> ids = <String>{
          ...?stockUnitIdsByBarcode[sku.trim()],
        }.toList()..sort();
        return ids;
      }

      String? resolvePairStockUnitId(String sku) {
        final Set<String> candidates =
            stockUnitIdsByBarcode[sku.trim()] ?? const <String>{};
        return candidates.length == 1 ? candidates.first : null;
      }

      final List<ProductPackageGroup> sortedGroups = relations.groups.toList()
        ..sort(
          (ProductPackageGroup a, ProductPackageGroup b) =>
              a.groupKey.compareTo(b.groupKey),
        );
      for (final ProductPackageGroup group in sortedGroups) {
        final List<String> membersSorted = <String>[
          for (final String sku in group.skus) ...resolveGroupStockUnitIds(sku),
        ]..sort();
        final List<String> mappedMembers = <String>[];
        for (final String id in membersSorted) {
          if (mappedMembers.isEmpty || mappedMembers.last != id) {
            mappedMembers.add(id);
          }
        }
        final Set<String> memberBarcodes = <String>{
          for (final String sku in group.skus) sku.trim(),
        };
        final Set<String> pendingGroupIdsForMembers = <String>{
          for (final String id in mappedMembers)
            if (pendingGroupIds[id] case final String groupId) groupId,
        };

        if (existingGroupIdsByKey[group.groupKey] case final List<String> ids
            when ids.isNotEmpty) {
          final String targetGroupId = ids.first;
          final Set<String> existingBarcodes =
              existingBarcodesByGroupId[targetGroupId] ?? const <String>{};
          if (pendingGroupIdsForMembers.isNotEmpty &&
              (pendingGroupIdsForMembers.length != 1 ||
                  !pendingGroupIdsForMembers.contains(targetGroupId))) {
            final String conflictId = _firstOtherGroupMember(
              mappedMembers,
              pendingGroupIds,
              targetGroupId,
            );
            final String conflictBarcode = _barcodeForStockUnit(
              stockUnits,
              conflictId,
            );
            throw ProductPackageRelationConflictException(
              '同款组冲突：条码 $conflictBarcode 已属于其它同款组（目标 groupId：'
              '$targetGroupId，该条码所在 groupId：'
              '${pendingGroupIds[conflictId] ?? '无'}），与文件组 $memberBarcodes '
              '不一致，整批未导入',
            );
          }
          if (!_setEquals(existingBarcodes, memberBarcodes)) {
            throw ProductPackageRelationConflictException(
              '同款组冲突：文件同款组成员（$memberBarcodes）与目标侧同标识组 '
              '（$targetGroupId）成员集合（$existingBarcodes）不一致，整批未导入',
            );
          }
          // 成员集合完全一致：复用目标 groupId；仅已为该组的成员跳过 group.joined。
          for (final String id in mappedMembers) {
            if (pendingGroupIds[id] != targetGroupId) {
              payloads.add(<String, Object?>{
                'type': LedgerEventType.stockUnitGroupJoined.wireName,
                'payload': <String, Object?>{
                  'stock_unit_id': id,
                  'group_id': targetGroupId,
                  'operator_id': operatorId?.trim() ?? '',
                },
              });
              groupCount++;
              pendingGroupIds[id] = targetGroupId;
            }
          }
          continue;
        }

        final String? occupiedByOtherGroup = _firstMemberWithGroup(
          mappedMembers,
          pendingGroupIds,
        );
        if (occupiedByOtherGroup != null) {
          final String otherGroupId = pendingGroupIds[occupiedByOtherGroup]!;
          throw ProductPackageRelationConflictException(
            '同款组冲突：条码 ${_barcodeForStockUnit(stockUnits, occupiedByOtherGroup)} '
            '已属于其它同款组（目标 groupId：$otherGroupId），无法加入新组 '
            '（成员：$memberBarcodes），整批未导入',
          );
        }

        // 无同 key 的组且待归并成员均无其它 groupId：分配新 groupId 并入组。
        if (mappedMembers.length >= 2) {
          final String newGroupId = newEventId();
          for (final String id in mappedMembers) {
            pendingGroupIds[id] = newGroupId;
            payloads.add(<String, Object?>{
              'type': LedgerEventType.stockUnitGroupJoined.wireName,
              'payload': <String, Object?>{
                'stock_unit_id': id,
                'group_id': newGroupId,
                'operator_id': operatorId?.trim() ?? '',
              },
            });
          }
          groupCount++;
        }
      }

      // 拆箱搭配：按 source→target 排序，前置状态只看本批内存待提交状态。
      final List<ProductPackagePair> sortedPairs = relations.pairs.toList()
        ..sort((ProductPackagePair a, ProductPackagePair b) {
          final int bySource = a.sourceSku.compareTo(b.sourceSku);
          return bySource != 0 ? bySource : a.targetSku.compareTo(b.targetSku);
        });
      final Set<String> seenDirections = <String>{};
      final Set<String> queuedPairEdges = <String>{};
      final Set<String> existingActivePairEdges = <String>{
        for (final StockUnitPairRecord pair
            in _ledger().stockUnits.pairs.values)
          if (pair.active)
            '${pair.sourceStockUnitId}\u0000${pair.targetStockUnitId}',
      };

      for (final ProductPackagePair pair in sortedPairs) {
        final String sourceSku = pair.sourceSku.trim();
        final String targetSku = pair.targetSku.trim();
        if (!seenDirections.add('$sourceSku\u0000$targetSku')) {
          continue;
        }
        final String? sourceId = resolvePairStockUnitId(sourceSku);
        final String? targetId = resolvePairStockUnitId(targetSku);
        String? skipReason;
        if (sourceId == null || targetId == null) {
          skipReason = '源或目标条码未在本批导入范围或目标侧唯一匹配中';
        } else if (sourceId == targetId) {
          skipReason = '源规格与目标规格相同';
        } else {
          final String? sourceGroupId = pendingGroupIds[sourceId];
          final String? targetGroupId = pendingGroupIds[targetId];
          if (pendingActive[sourceId] != true) {
            skipReason = '源规格为停用状态';
          } else if (pendingActive[targetId] != true) {
            skipReason = '目标规格为停用状态';
          } else if (sourceGroupId == null && targetGroupId == null) {
            skipReason = '两端均未加入同款组';
          } else if (sourceGroupId == null) {
            skipReason = '源规格未加入同款组';
          } else if (targetGroupId == null) {
            skipReason = '目标规格未加入同款组';
          } else if (sourceGroupId != targetGroupId) {
            skipReason = '两端不在同一同款组';
          } else {
            final String edge = '$sourceId\u0000$targetId';
            if (queuedPairEdges.contains(edge) ||
                existingActivePairEdges.contains(edge)) {
              skipReason = '该方向的可拆搭配已存在';
            } else {
              queuedPairEdges.add(edge);
              payloads.add(<String, Object?>{
                'type': LedgerEventType.stockUnitPairCreated.wireName,
                'payload': <String, Object?>{
                  'pair_id': newEventId(),
                  'source_stock_unit_id': sourceId,
                  'target_stock_unit_id': targetId,
                  'operator_id': operatorId?.trim() ?? '',
                },
              });
              pairCount++;
            }
          }
        }
        if (skipReason != null) {
          skippedPairCount++;
          warnings.add('跳过拆箱搭配 $sourceSku → $targetSku：$skipReason');
        }
      }
    }

    if (payloads.isEmpty) {
      return ProductPackageImportWriteResult(
        createdCount: createList.length,
        updatedCount: updateList.length,
        eventCount: 0,
        groupCount: groupCount,
        pairCount: pairCount,
        skippedPairCount: skippedPairCount,
        warnings: List<String>.unmodifiable(warnings),
      );
    }

    final DateTime base = _clock();
    final int startSeq = _eventStore.nextSeq(_deviceId);
    Hlc? previous = _localHlcWatermark();
    final List<LedgerEvent> events = <LedgerEvent>[];
    for (var index = 0; index < payloads.length; index++) {
      final Hlc hlc = Hlc.now(
        deviceId: _deviceId,
        previous: previous,
        now: base,
      );
      previous = hlc;
      events.add(
        LedgerEvent.create(
          storeId: _storeId,
          deviceId: _deviceId,
          seq: startSeq + index,
          type: payloads[index]['type']! as String,
          payload: payloads[index]['payload']! as Map<String, Object?>,
          hlc: hlc,
          now: base,
        ),
      );
    }
    final int inserted = _eventStore.appendBatch(events);
    return ProductPackageImportWriteResult(
      createdCount: createList.length,
      updatedCount: updateList.length,
      eventCount: inserted,
      groupCount: groupCount,
      pairCount: pairCount,
      skippedPairCount: skippedPairCount,
      warnings: List<String>.unmodifiable(warnings),
    );
  }

  static String _barcodeForStockUnit(
    List<StockUnitRecord> stockUnits,
    String stockUnitId,
  ) {
    for (final StockUnitRecord record in stockUnits) {
      if (record.stockUnitId == stockUnitId) {
        return record.barcode;
      }
    }
    return stockUnitId;
  }

  static String? _firstMemberWithGroup(
    List<String> mappedMembers,
    Map<String, String?> pendingGroupIds,
  ) {
    String? conflict;
    for (final String id in mappedMembers) {
      if (pendingGroupIds[id] != null) {
        if (conflict == null || id.compareTo(conflict) < 0) {
          conflict = id;
        }
      }
    }
    return conflict;
  }

  static String _firstOtherGroupMember(
    List<String> mappedMembers,
    Map<String, String?> pendingGroupIds,
    String targetGroupId,
  ) {
    final List<String> conflicts = <String>[
      for (final String id in mappedMembers)
        if (pendingGroupIds[id] != null && pendingGroupIds[id] != targetGroupId)
          id,
    ]..sort();
    return conflicts.isEmpty ? '' : conflicts.first;
  }

  static bool _setEquals(Set<String> a, Set<String> b) {
    if (a.length != b.length) {
      return false;
    }
    return a.containsAll(b);
  }

  LedgerProjection _ledger() {
    if (!_projectionStore.isBuilt) {
      return _projectionStore.restore();
    }
    return _projectionStore.refresh();
  }

  /// 本地 HLC 水位 = max(持久化 hlc.physical/hlc.logical, 本设备已存最大 HLC)。
  ///
  /// 与 [SqliteEventStore] 内部推进规则对齐，确保批量导入事件的 HLC 串行递增。
  Hlc? _localHlcWatermark() {
    final int? physical = int.tryParse(_eventStore.meta('hlc.physical') ?? '');
    final int? logical = int.tryParse(_eventStore.meta('hlc.logical') ?? '');
    final Hlc? persisted = (physical != null && logical != null)
        ? Hlc(physical: physical, logical: logical, deviceId: _deviceId)
        : null;
    final Hlc? latest = _eventStore.currentHlcWatermark();
    if (persisted == null) {
      return latest;
    }
    if (latest == null) {
      return persisted;
    }
    return latest.compareTo(persisted) > 0 ? latest : persisted;
  }

  List<StockUnitPriceChangeRecord> _sortedPriceHistory(
    List<StockUnitPriceChangeRecord> history,
  ) {
    final sorted = history.toList()
      ..sort((a, b) {
        final byHlc = a.hlc.compareTo(b.hlc);
        return byHlc != 0 ? byHlc : a.eventId.compareTo(b.eventId);
      });
    return List<StockUnitPriceChangeRecord>.unmodifiable(sorted);
  }

  static Object? _unitField(StockUnitRecord unit, String field) {
    return switch (field) {
      'name' => unit.name,
      'category' => unit.category,
      _ => null,
    };
  }

  static String _requiredText(String value, String field) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('$field不能为空');
    }
    return trimmed;
  }

  static void _requireNonNegative(num value, String field) {
    if (value < 0) {
      throw ArgumentError('$field不能为负数');
    }
  }
}
