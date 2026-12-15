import 'package:ledger_sqlite/ledger_sqlite.dart';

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
    String? deviceId = eventStore.meta('device_id');
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = newEventId();
      eventStore.setMeta('device_id', deviceId);
    }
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

  /// 商品建档，追加 `product.created` 事件。
  ProductRecord createProduct({
    required String sku,
    required String name,
    required String category,
    required String unit,
    required num initialPrice,
    String? operatorId,
  }) {
    final normalizedSku = _requiredText(sku, 'SKU');
    final normalizedName = _requiredText(name, '商品名称');
    _requireNonNegative(initialPrice, '初始售价');
    _requireUniqueSku(normalizedSku);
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
        'unit': unit.trim(),
        'initial_price': initialPrice,
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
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
    required num newPrice,
    required String operatorId,
    DateTime? effectiveAt,
  }) {
    final current = _requireProduct(productId);
    final operator = _requiredText(operatorId, '操作人');
    _requireNonNegative(newPrice, '新价格');
    if (newPrice == current.currentPrice) {
      throw ArgumentError('新价格与当前价格相同');
    }
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.priceChanged.wireName,
      payload: <String, Object?>{
        'product_id': productId,
        'old_price': current.currentPrice,
        'new_price': newPrice,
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

  LedgerProjection _ledger() {
    if (!_projectionStore.isBuilt) {
      return _projectionStore.restore();
    }
    return _projectionStore.refresh();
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
