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

/// 商品详情：当前资料、价格历史与资料变更历史。
class ProductDetail {
  const ProductDetail({
    required this.product,
    required this.priceHistory,
    required this.updateHistory,
  });

  final ProductRecord product;
  final List<PriceChangeRecord> priceHistory;
  final List<ProductUpdateRecord> updateHistory;
}

/// 商品档案包批量导入的写入结果。
///
/// [eventCount] 为实际插入的事件数（新增行停用时同批补一条 product.updated），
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

  /// 全部商品，按名称与 SKU 排序。
  List<ProductRecord> listProducts() {
    final products = _ledger().products.products.values.toList()
      ..sort((a, b) {
        final byName = a.name.compareTo(b.name);
        return byName != 0 ? byName : a.sku.compareTo(b.sku);
      });
    return List<ProductRecord>.unmodifiable(products);
  }

  /// 指定库存单位当前投影库存；负库存照常返回。
  num stockForStockUnit(String stockUnitId) =>
      _ledger().inventory.stockFor(stockUnitId);

  /// 全部库存单位，按商品、条码与单位排序。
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

  /// 按条码精确查找库存单位候选。
  List<StockUnitRecord> findStockUnitsByBarcode(String barcode) {
    return _ledger().stockUnits.unitsForBarcode(barcode.trim());
  }

  StockUnitRecord? stockUnit(String stockUnitId) =>
      _ledger().stockUnits.stockUnit(stockUnitId);

  /// 按 SKU 精确查询商品（只读）；编辑时可用 [excludeProductId] 排除自身。
  List<ProductRecord> listProductsBySku(
    String sku, {
    String? excludeProductId,
  }) {
    final normalized = sku.trim();
    final matches = listProducts()
        .where(
          (ProductRecord product) =>
              product.productId != excludeProductId &&
              product.sku.trim() == normalized,
        )
        .toList(growable: false);
    return List<ProductRecord>.unmodifiable(matches);
  }

  /// 单个商品的详情；不存在返回 null。
  ProductDetail? productDetail(String productId) {
    final products = _ledger().products;
    final record = products.product(productId);
    if (record == null) {
      return null;
    }
    return ProductDetail(
      product: record,
      priceHistory: _sortedPriceHistory(products.priceHistory(productId)),
      updateHistory: _sortedUpdateHistory(products.updateHistory(productId)),
    );
  }

  /// 商品建档，追加 `product.created` 事件，并自动建立同条码同单位的库存单位。
  ///
  /// [initialStock] 大于 0 时追加一条 `stock.moved` 期初库存事件，
  /// 让新建商品可以同时录入期初库存；库存仍由事件投影计算。
  ProductRecord createProduct({
    required String sku,
    required String name,
    required String category,
    required String unit,
    required Money initialPrice,
    num initialStock = 0,
    String? operatorId,
  }) {
    final normalizedSku = _requiredText(sku, 'SKU');
    final normalizedName = _requiredText(name, '商品名称');
    final normalizedUnit = _requiredText(unit, '单位');
    if (initialPrice.isNegative) {
      throw ArgumentError('初始售价不能为负数');
    }
    _requireNonNegative(initialStock, '初始库存');
    _requireUniqueSku(normalizedSku);
    if (_ledger().stockUnits.stockUnitByBarcodeAndUnit(
          normalizedSku,
          normalizedUnit,
        ) !=
        null) {
      throw StockUnitConflictException(
        '库存单位已存在：$normalizedSku / $normalizedUnit',
      );
    }
    final productId = newEventId();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.productCreated.wireName,
      payload: <String, Object?>{
        'product_id': productId,
        'sku': normalizedSku,
        'name': normalizedName,
        'category': category.trim(),
        'unit': normalizedUnit,
        'initial_price': initialPrice.toYuan(),
        'initial_price_cents': initialPrice.cents,
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
    final String stockUnitId = newEventId();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockUnitCreated.wireName,
      payload: <String, Object?>{
        'stock_unit_id': stockUnitId,
        'product_id': productId,
        'barcode': normalizedSku,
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
    return _requireProduct(productId);
  }

  /// 编辑商品资料或启停状态，追加 `product.updated` 事件。
  ///
  /// 只有实际发生变化的字段会写入 `changed_fields`，并在 `old_values`
  /// 中保留变更前的值，供审计与字段级 LWW 合并使用。
  ProductRecord updateProduct({
    required String productId,
    String? sku,
    String? name,
    String? category,
    String? unit,
    bool? active,
    String? operatorId,
  }) {
    final current = _requireProduct(productId);
    final changes = <String, Object?>{};
    if (sku != null) {
      final value = _requiredText(sku, 'SKU');
      if (value != current.sku) {
        _requireUniqueSku(value, excludeProductId: productId);
        changes['sku'] = value;
      }
    }
    if (name != null) {
      final value = _requiredText(name, '商品名称');
      if (value != current.name) {
        changes['name'] = value;
      }
    }
    if (category != null && category.trim() != current.category) {
      changes['category'] = category.trim();
    }
    if (unit != null && unit.trim() != current.unit) {
      changes['unit'] = unit.trim();
    }
    if (active != null && active != current.active) {
      changes['active'] = active;
    }
    if (changes.isEmpty) {
      return current;
    }
    final oldValues = <String, Object?>{
      for (final field in changes.keys)
        field: switch (field) {
          'sku' => current.sku,
          'name' => current.name,
          'category' => current.category,
          'unit' => current.unit,
          'active' => current.active,
          _ => null,
        },
    };
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.productUpdated.wireName,
      payload: <String, Object?>{
        'product_id': productId,
        'changed_fields': <Object?>[
          for (final entry in changes.entries)
            <String, Object?>{entry.key: entry.value},
        ],
        'old_values': oldValues,
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
    return _requireProduct(productId);
  }

  /// 停用或启用商品。
  ProductRecord setActive(String productId, bool active, {String? operatorId}) {
    return updateProduct(
      productId: productId,
      active: active,
      operatorId: operatorId,
    );
  }

  /// 改价：追加 `price.changed` 事件，保留旧价、新价与操作人。
  ProductRecord changePrice({
    required String productId,
    required Money newPrice,
    required String operatorId,
    DateTime? effectiveAt,
  }) {
    final current = _requireProduct(productId);
    final operator = _requiredText(operatorId, '操作人');
    if (newPrice.isNegative) {
      throw ArgumentError('新价格不能为负数');
    }
    if (newPrice == current.currentPrice) {
      throw ArgumentError('新价格与当前价格相同');
    }
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.priceChanged.wireName,
      payload: <String, Object?>{
        'product_id': productId,
        'old_price': current.currentPrice.toYuan(),
        'old_price_cents': current.currentPrice.cents,
        'new_price': newPrice.toYuan(),
        'new_price_cents': newPrice.cents,
        'effective_at': (effectiveAt ?? _clock()).toUtc().toIso8601String(),
        'operator_id': operator,
      },
    );
    return _requireProduct(productId);
  }

  /// 指定商品的价格历史，按发生顺序（HLC）升序。
  List<PriceChangeRecord> priceHistory(String productId) {
    return _sortedPriceHistory(_ledger().products.priceHistory(productId));
  }

  /// 指定商品的资料变更历史，按发生顺序（HLC）升序。
  List<ProductUpdateRecord> updateHistory(String productId) {
    return _sortedUpdateHistory(_ledger().products.updateHistory(productId));
  }

  /// 确认导入商品档案包：把新增/更新行转成领域事件，同批事务写入。
  ///
  /// 新增行转 `product.created`（payload 与 [createProduct] 等价）；新增行状态
  /// 为停用时，同批补一条 `product.updated`（`changed_fields: [{active: false}]`）。
  /// 更新行转 `product.updated`，`changed_fields`/`old_values` 只允许
  /// name/category/unit，绝不携带价格字段、也不产生 `price.changed`。
  ///
  /// 事件序号从 [SqliteEventStore.nextSeq] 连续分配，HLC 以 [Hlc.now] 串行推进，
  /// 与 [SqliteEventStore.appendNewBatch] 口径一致；整批 [SqliteEventStore.appendBatch]
  /// 单事务写入，任一步异常回滚，绝不直接改投影。
  ///
  /// 提交前按最新投影重新核验：更新行的 SKU 必须仍存在，新增行的 SKU 必须仍未被
  /// 占用，否则抛出 [ProductValidationException] 要求重新预检。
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

    final Map<String, ProductRecord> productsBySku = <String, ProductRecord>{
      for (final ProductRecord product in _ledger().products.products.values)
        product.sku.trim(): product,
    };

    final List<Map<String, Object?>> payloads = <Map<String, Object?>>[];
    for (final ProductPackageProduct product in createList) {
      final String sku = _requiredText(product.sku, 'SKU');
      final String name = _requiredText(product.name, '商品名称');
      final Money initialPrice = Money.fromYuan(product.initialPrice);
      if (initialPrice.isNegative) {
        throw ArgumentError('初始售价不能为负数');
      }
      if (productsBySku.containsKey(sku)) {
        throw ProductValidationException('SKU 已存在：$sku');
      }
      final String productId = newEventId();
      payloads.add(<String, Object?>{
        'type': LedgerEventType.productCreated.wireName,
        'payload': <String, Object?>{
          'product_id': productId,
          'sku': sku,
          'name': name,
          'category': product.category.trim(),
          'unit': product.unit.trim(),
          'initial_price': initialPrice.toYuan(),
          'initial_price_cents': initialPrice.cents,
          if (operatorId != null && operatorId.trim().isNotEmpty)
            'operator_id': operatorId.trim(),
        },
      });
      if (!product.active) {
        payloads.add(<String, Object?>{
          'type': LedgerEventType.productUpdated.wireName,
          'payload': <String, Object?>{
            'product_id': productId,
            'changed_fields': <Object?>[
              <String, Object?>{'active': false},
            ],
            'old_values': <String, Object?>{'active': true},
            if (operatorId != null && operatorId.trim().isNotEmpty)
              'operator_id': operatorId.trim(),
          },
        });
      }
    }

    for (final ProductPackageProduct product in updateList) {
      final String sku = _requiredText(product.sku, 'SKU');
      final ProductRecord? current = productsBySku[sku];
      if (current == null) {
        throw ProductValidationException('商品已不存在：$sku（请重新预检）');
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
        'type': LedgerEventType.productUpdated.wireName,
        'payload': <String, Object?>{
          'product_id': current.productId,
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

  List<PriceChangeRecord> _sortedPriceHistory(List<PriceChangeRecord> history) {
    final sorted = history.toList()
      ..sort((a, b) {
        final byHlc = a.hlc.compareTo(b.hlc);
        return byHlc != 0 ? byHlc : a.eventId.compareTo(b.eventId);
      });
    return List<PriceChangeRecord>.unmodifiable(sorted);
  }

  List<ProductUpdateRecord> _sortedUpdateHistory(
    List<ProductUpdateRecord> history,
  ) {
    final sorted = history.toList()
      ..sort((a, b) {
        final byHlc = a.hlc.compareTo(b.hlc);
        return byHlc != 0 ? byHlc : a.eventId.compareTo(b.eventId);
      });
    return List<ProductUpdateRecord>.unmodifiable(sorted);
  }

  static String _requiredText(String value, String field) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('$field不能为空');
    }
    return trimmed;
  }

  void _requireUniqueSku(String sku, {String? excludeProductId}) {
    final bool duplicated = _ledger().products.products.values.any(
      (ProductRecord product) =>
          product.productId != excludeProductId && product.sku.trim() == sku,
    );
    if (duplicated) {
      throw ProductValidationException('SKU 已存在：$sku');
    }
  }

  static void _requireNonNegative(num value, String field) {
    if (value < 0) {
      throw ArgumentError('$field不能为负数');
    }
  }
}
