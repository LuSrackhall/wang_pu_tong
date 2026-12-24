import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../product_package/domain/product_package_models.dart';
import '../../store_identity/data/store_identity_service.dart';

/// 商品资料业务校验错误。
final class ProductValidationException implements Exception {
  ProductValidationException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 商品详情：当前资料与价格历史。
class ProductDetail {
  const ProductDetail({
    required this.product,
    required this.priceHistory,
  });

  final ProductRecord product;
  final List<StockUnitPriceChangeRecord> priceHistory;
}

/// 商品档案包批量导入的写入结果。
///
/// [eventCount] 为实际插入的事件数（新增行停用时同批补一条 stock.unit.deactivated），
/// [createdCount] / [updatedCount] 为实际生效的新增/更新商品数。
class ProductPackageImportWriteResult {
  const ProductPackageImportWriteResult({
    required this.createdCount,
    required this.updatedCount,
    required this.eventCount,
  });

  final int createdCount;
  final int updatedCount;
  final int eventCount;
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

  /// 全部商品，按名称排序。
  List<ProductRecord> listProducts() {
    final products = _ledger().products.products.values.toList()
      ..sort((a, b) {
        final byName = a.name.compareTo(b.name);
        return byName != 0 ? byName : a.productId.compareTo(b.productId);
      });
    return List<ProductRecord>.unmodifiable(products);
  }

  /// 指定规格当前投影库存；负库存照常返回。
  num stockForStockUnit(String stockUnitId) =>
      _ledger().inventory.stockFor(stockUnitId);

  /// 全部规格，按商品、条码与单位排序。
  List<StockUnitRecord> listStockUnits() {
    final units = _ledger().stockUnits.stockUnits.values.toList()
      ..sort((a, b) {
        final byProduct = a.productId.compareTo(b.productId);
        if (byProduct != 0) {
          return byProduct;
        }
        final byBarcode = a.barcode.compareTo(b.barcode);
        return byBarcode != 0 ? byBarcode : a.unit.compareTo(b.unit);
      });
    return List<StockUnitRecord>.unmodifiable(units);
  }

  /// 全店可售商品列表，供「加入同款组」从已有商品选择。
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

  /// 单个商品的详情；不存在返回 null。
  ProductDetail? productDetail(String productId) {
    final record = _ledger().products.product(productId);
    if (record == null) {
      return null;
    }
    return ProductDetail(
      product: record,
      priceHistory: _sortedPriceHistory(_stockUnitPriceHistory(productId)),
    );
  }

  List<StockUnitPriceChangeRecord> _stockUnitPriceHistory(String productId) {
    final ledger = _ledger();
    return <StockUnitPriceChangeRecord>[
      for (final StockUnitRecord unit in ledger.stockUnits.unitsForProduct(
        productId,
      ))
        ...ledger.stockUnits.priceHistory(unit.stockUnitId),
    ];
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
      throw StockUnitConflictException(
        '库存单位已存在：$normalizedBarcode / $normalizedUnit',
      );
    }
    final productId = newEventId();
    final String stockUnitId = newEventId();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockUnitCreated.wireName,
      payload: <String, Object?>{
        'stock_unit_id': stockUnitId,
        'product_id': productId,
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

  /// 编辑商品资料或启停状态，按 productId 下全部可售商品写 `stock.unit.*` 事件。
  ///
  /// 只有实际发生变化的字段会写入 `changed_fields`，并在 `old_values`
  /// 中保留变更前的值，供审计与字段级 LWW 合并使用。
  List<StockUnitRecord> updateProduct({
    required String productId,
    String? name,
    String? category,
    bool? active,
    String? operatorId,
  }) {
    final List<StockUnitRecord> units = _ledger()
        .stockUnits
        .unitsForProduct(productId);
    if (units.isEmpty) {
      throw ArgumentError('商品不存在: $productId');
    }
    final StockUnitRecord primary = units.first;
    final String? effectiveOperator = operatorId?.trim();
    final Map<String, Object?> changes = <String, Object?>{};
    if (name != null) {
      final String value = _requiredText(name, '商品名称');
      if (value != primary.name) {
        changes['name'] = value;
      }
    }
    if (category != null && category.trim() != primary.category) {
      changes['category'] = category.trim();
    }
    if (active != null && active != primary.active) {
      changes['active'] = active;
    }
    if (changes.isEmpty) {
      return units;
    }
    for (final StockUnitRecord unit in units) {
      final Map<String, Object?> unitChanges = <String, Object?>{
        for (final MapEntry<String, Object?> entry in changes.entries)
          if (entry.value != _unitField(unit, entry.key)) entry.key: entry.value,
      };
      if (unitChanges.isEmpty) {
        continue;
      }
      final Map<String, Object?> unitOldValues = <String, Object?>{
        for (final String field in unitChanges.keys)
          field: _unitField(unit, field),
      };
      if (unitChanges.containsKey('active')) {
        _eventStore.appendNew(
          storeId: _storeId,
          deviceId: _deviceId,
          type: unitChanges['active'] == true
              ? LedgerEventType.stockUnitReactivated.wireName
              : LedgerEventType.stockUnitDeactivated.wireName,
          payload: <String, Object?>{
            'stock_unit_id': unit.stockUnitId,
            if (unitChanges['active'] != true) 'reason': '',
          },
          now: _clock(),
        );
        unitChanges.remove('active');
      }
      if (unitChanges.isEmpty) {
        continue;
      }
      _eventStore.appendNew(
        storeId: _storeId,
        deviceId: _deviceId,
        type: LedgerEventType.stockUnitUpdated.wireName,
        payload: <String, Object?>{
          'stock_unit_id': unit.stockUnitId,
          'changed_fields': <Object?>[
            for (final MapEntry<String, Object?> entry in unitChanges.entries)
              <String, Object?>{entry.key: entry.value},
          ],
          'old_values': <String, Object?>{
            for (final String field in unitChanges.keys)
              field: unitOldValues[field],
          },
          if (effectiveOperator != null && effectiveOperator.isNotEmpty)
            'operator_id': effectiveOperator,
        },
        now: _clock(),
      );
    }
    return _ledger().stockUnits.unitsForProduct(productId);
  }

  /// 停用或启用商品下全部可售商品。
  List<StockUnitRecord> setActive(
    String productId,
    bool active, {
    String? operatorId,
  }) {
    return updateProduct(
      productId: productId,
      active: active,
      operatorId: operatorId,
    );
  }

  /// 指定商品的库存单位价格历史，按发生顺序（HLC）升序。
  List<StockUnitPriceChangeRecord> priceHistory(String productId) {
    return _sortedPriceHistory(_stockUnitPriceHistory(productId));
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
  }) {
    final List<ProductPackageProduct> createList = creates.toList(
      growable: false,
    );
    final List<ProductPackageProduct> updateList = updates.toList(
      growable: false,
    );
    if (createList.isEmpty && updateList.isEmpty) {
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

    StockUnitRecord? unitsByBarcodeAndUnit(String barcode, String unit) {
      for (final StockUnitRecord record in stockUnits) {
        if (record.barcode == barcode && record.unit == unit) {
          return record;
        }
      }
      return null;
    }

    StockUnitRecord? unitByBarcode(String barcode) {
      for (final StockUnitRecord record in stockUnits) {
        if (record.barcode == barcode) {
          return record;
        }
      }
      return null;
    }

    final List<Map<String, Object?>> payloads = <Map<String, Object?>>[];
    for (final ProductPackageProduct product in createList) {
      final String barcode = _requiredText(product.sku, '条码');
      final String name = _requiredText(product.name, '商品名称');
      final String unit = _requiredText(product.unit, '单位');
      final Money initialPrice = Money.fromYuan(product.initialPrice);
      if (initialPrice.isNegative) {
        throw ArgumentError('初始售价不能为负数');
      }
      if (unitsByBarcodeAndUnit(barcode, unit) != null) {
        throw ProductValidationException('可售商品已存在：$barcode / $unit');
      }
      final String productId = newEventId();
      final String stockUnitId = newEventId();
      payloads.add(<String, Object?>{
        'type': LedgerEventType.stockUnitCreated.wireName,
        'payload': <String, Object?>{
          'stock_unit_id': stockUnitId,
          'product_id': productId,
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
        throw ProductValidationException('可售商品已不存在：$barcode（请重新预检）');
      }
      final Map<String, Object?> changes = <String, Object?>{};
      final String name = _requiredText(product.name, '商品名称');
      if (name != current.name) {
        changes['name'] = name;
      }
      final String category = product.category.trim();
      if (category != current.category) {
        changes['category'] = category;
      }
      final String unit = product.unit.trim();
      if (unit != current.unit) {
        changes['unit'] = unit;
      }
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

    if (payloads.isEmpty) {
      return const ProductPackageImportWriteResult(
        createdCount: 0,
        updatedCount: 0,
        eventCount: 0,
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
    );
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

  ProductRecord _requireProduct(String productId) {
    final record = _ledger().products.product(productId);
    if (record == null) {
      throw ArgumentError('商品不存在: $productId');
    }
    return record;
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
      'active' => unit.active,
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
