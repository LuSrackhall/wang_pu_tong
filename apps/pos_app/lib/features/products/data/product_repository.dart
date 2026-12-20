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

/// 新建商品时提交的一个包装形态草稿。
///
/// [parentIndex] 指向同一草稿列表里的上级形态（null 表示根形态）；
/// [qty] 是「1 个上级形态 = qty 个本形态」的相对含量。
class PackagingFormDraft {
  const PackagingFormDraft({
    required this.name,
    required this.initialPrice,
    this.barcodes = const <String>[],
    this.parentIndex,
    this.qty,
  });

  final String name;
  final Money initialPrice;
  final List<String> barcodes;
  final int? parentIndex;
  final int? qty;
}

/// 商品详情：当前资料、价格历史与资料变更历史，以及包装形态树。
class ProductDetail {
  const ProductDetail({
    required this.product,
    required this.priceHistory,
    required this.updateHistory,
    this.forms = const <PackagingFormRecord>[],
    this.edges = const <PackagingEdgeRecord>[],
    this.bindings = const <BarcodeBindingRecord>[],
    this.integrityIssues = const <PackagingIntegrityIssue>[],
  });

  final ProductRecord product;
  final List<PriceChangeRecord> priceHistory;
  final List<ProductUpdateRecord> updateHistory;

  /// 该货品的包装形态（旧数据为合成的旧单形态）。
  final List<PackagingFormRecord> forms;

  /// 该货品的包装层级边。
  final List<PackagingEdgeRecord> edges;

  /// 该货品的条码绑定。
  final List<BarcodeBindingRecord> bindings;

  /// 包装结构完整性问题（显式提示，不静默）。
  final List<PackagingIntegrityIssue> integrityIssues;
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

  /// 指定商品当前投影库存；负库存照常返回。
  num stockForProduct(String productId) =>
      _ledger().inventory.stockFor(productId);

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
      forms: products.formsForProduct(productId),
      edges: products.edgesForProduct(productId),
      bindings: products.bindingsForProduct(productId),
      integrityIssues: products.integrityIssuesForProduct(productId),
    );
  }

  /// 某货品的全部包装形态（旧数据返回合成的旧单形态）。
  List<PackagingFormRecord> packagingForms(String productId) =>
      _ledger().products.formsForProduct(productId);

  /// 按 form_id 查包装形态（含旧单形态合成记录）。
  PackagingFormRecord? packagingForm(String formId) =>
      _ledger().products.form(formId);

  /// 某货品的全部包装层级边。
  List<PackagingEdgeRecord> packagingEdges(String productId) =>
      _ledger().products.edgesForProduct(productId);

  /// 某货品的全部条码绑定。
  List<BarcodeBindingRecord> barcodeBindings(String productId) =>
      _ledger().products.bindingsForProduct(productId);

  /// 某货品的包装结构完整性问题。
  List<PackagingIntegrityIssue> packagingIntegrityIssues(String productId) =>
      _ledger().products.integrityIssuesForProduct(productId);

  /// 1 个该形态等于多少个叶件；结构有阻断级 issue 时返回 null。
  int? leafQtyOf(String formId) => _ledger().products.leafQtyOf(formId);

  /// 根 → 该形态的形态名数组（如 [条, 盒, 支]）。
  List<String> formPath(String formId) => _ledger().products.pathOf(formId);

  /// 按条码找候选绑定（冲突时全列，绝不静默选第一个）。
  List<BarcodeBindingRecord> barcodeCandidates(String barcode) =>
      _ledger().products.barcodeCandidates(barcode);

  /// 指定包装形态的价格历史（按发生顺序 HLC 升序）。
  List<PriceChangeRecord> formPriceHistory(String formId) =>
      _sortedPriceHistory(_ledger().products.formPriceHistory(formId));

  /// 按形态名 / 条码 / 货品名搜索商品。
  List<ProductRecord> searchProducts(String query) {
    final keyword = query.trim().toLowerCase();
    if (keyword.isEmpty) {
      return listProducts();
    }
    final products = _ledger().products;
    final matches = <ProductRecord>[];
    for (final record in products.products.values) {
      final haystack = <String>[
        record.name,
        record.category,
        record.sku,
        for (final form in products.formsForProduct(record.productId))
          form.name,
        for (final binding in products.bindingsForProduct(record.productId))
          binding.barcode,
      ];
      if (haystack.any((value) => value.toLowerCase().contains(keyword))) {
        matches.add(record);
      }
    }
    matches.sort((a, b) {
      final byName = a.name.compareTo(b.name);
      return byName != 0 ? byName : a.sku.compareTo(b.sku);
    });
    return List<ProductRecord>.unmodifiable(matches);
  }

  /// 商品建档，追加 `product.created` 事件。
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
    if (initialPrice.isNegative) {
      throw ArgumentError('初始售价不能为负数');
    }
    _requireNonNegative(initialStock, '初始库存');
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
        'initial_price': initialPrice.toYuan(),
        'initial_price_cents': initialPrice.cents,
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
    if (initialStock > 0) {
      _eventStore.appendNew(
        storeId: _storeId,
        deviceId: _deviceId,
        type: LedgerEventType.stockMoved.wireName,
        payload: <String, Object?>{
          'movement_id': newEventId(),
          'product_id': productId,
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

  // ---------------------------------------------------------------------------
  // 包装形态（PackagingForm）、包装层级（PackagingEdge）、条码绑定（BarcodeBinding）
  // ---------------------------------------------------------------------------

  /// 新建货品 + 完整包装形态树（货品本体 + 形态 + 层级边 + 条码绑定）。
  ///
  /// 新模型的建档入口：`product.created` 只承载货品本体（旧 sku/unit 兼容字段
  /// 只作旧读视图，不再作为权威语义），包装形态由 `packaging.form.created` 等事件承载。
  ProductRecord createProductWithPackaging({
    required String name,
    String category = '',
    required List<PackagingFormDraft> forms,
    num initialStock = 0,
    String? operatorId,
  }) {
    final normalizedName = _requiredText(name, '商品名称');
    _requireNonNegative(initialStock, '初始库存');
    _validatePackagingDrafts(forms);
    final operator = operatorId?.trim();
    final hasOperator = operator != null && operator.isNotEmpty;

    var legacySku = '';
    for (final draft in forms) {
      for (final barcode in draft.barcodes) {
        if (barcode.trim().isNotEmpty) {
          legacySku = barcode.trim();
          break;
        }
      }
      if (legacySku.isNotEmpty) {
        break;
      }
    }
    final rootDraft = forms.firstWhere((draft) => draft.parentIndex == null);
    final leafDraft = forms[_singleLeafIndex(forms)];
    final productId = newEventId();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.productCreated.wireName,
      payload: <String, Object?>{
        'product_id': productId,
        // 旧 schema 的必填兼容字段：新模型下不再作为权威语义，仅作旧读视图。
        'sku': legacySku,
        'name': normalizedName,
        'category': category.trim(),
        'unit': leafDraft.name.trim(),
        'initial_price': rootDraft.initialPrice.toYuan(),
        'initial_price_cents': rootDraft.initialPrice.cents,
        if (hasOperator) 'operator_id': operator,
      },
    );

    final formIds = <String>[];
    for (final draft in forms) {
      final formId = newEventId();
      formIds.add(formId);
      _eventStore.appendNew(
        storeId: _storeId,
        deviceId: _deviceId,
        type: LedgerEventType.packagingFormCreated.wireName,
        payload: <String, Object?>{
          'form_id': formId,
          'product_id': productId,
          'name': draft.name.trim(),
          'initial_price': draft.initialPrice.toYuan(),
          'initial_price_cents': draft.initialPrice.cents,
          'active': true,
          if (hasOperator) 'operator_id': operator,
        },
      );
    }
    for (var index = 0; index < forms.length; index++) {
      final draft = forms[index];
      if (draft.parentIndex == null) {
        continue;
      }
      _eventStore.appendNew(
        storeId: _storeId,
        deviceId: _deviceId,
        type: LedgerEventType.packagingEdgeCreated.wireName,
        payload: <String, Object?>{
          'edge_id': newEventId(),
          'parent_form_id': formIds[draft.parentIndex!],
          'child_form_id': formIds[index],
          'qty': draft.qty!,
          if (hasOperator) 'operator_id': operator,
        },
      );
    }
    for (var index = 0; index < forms.length; index++) {
      for (final rawBarcode in forms[index].barcodes) {
        final barcode = rawBarcode.trim();
        if (barcode.isEmpty) {
          continue;
        }
        _eventStore.appendNew(
          storeId: _storeId,
          deviceId: _deviceId,
          type: LedgerEventType.barcodeBindingCreated.wireName,
          payload: <String, Object?>{
            'binding_id': newEventId(),
            'barcode': barcode,
            'form_id': formIds[index],
            if (hasOperator) 'operator_id': operator,
          },
        );
      }
    }
    if (initialStock > 0) {
      final leafIndex = _singleLeafIndex(forms);
      _eventStore.appendNew(
        storeId: _storeId,
        deviceId: _deviceId,
        type: LedgerEventType.stockMoved.wireName,
        payload: <String, Object?>{
          'movement_id': newEventId(),
          'product_id': productId,
          'direction': 'in',
          'qty': initialStock,
          'delta': initialStock,
          'reason': '期初库存',
          'reference': '',
          'form_id': formIds[leafIndex],
          'form_name_snapshot': forms[leafIndex].name.trim(),
          'form_path_snapshot': _draftPathNames(forms, leafIndex),
          'leaf_qty_snapshot': 1,
          'leaf_qty': initialStock,
          if (hasOperator) 'operator_id': operator,
        },
      );
    }
    return _requireProduct(productId);
  }

  /// 新增一个包装形态（`packaging.form.created`）。
  PackagingFormRecord createPackagingForm({
    required String productId,
    required String name,
    required Money initialPrice,
    bool active = true,
    String? operatorId,
  }) {
    _requireProduct(productId);
    final normalizedName = _requiredText(name, '包装形态名称');
    if (initialPrice.isNegative) {
      throw ArgumentError('初始售价不能为负数');
    }
    final formId = newEventId();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.packagingFormCreated.wireName,
      payload: <String, Object?>{
        'form_id': formId,
        'product_id': productId,
        'name': normalizedName,
        'initial_price': initialPrice.toYuan(),
        'initial_price_cents': initialPrice.cents,
        'active': active,
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
    return _requireForm(formId);
  }

  /// 修改包装形态的 name / active（`packaging.form.updated`）。
  PackagingFormRecord updatePackagingForm({
    required String formId,
    String? name,
    bool? active,
    String? operatorId,
  }) {
    final current = _requireExplicitForm(formId);
    final changes = <String, Object?>{};
    if (name != null) {
      final value = _requiredText(name, '包装形态名称');
      if (value != current.name) {
        changes['name'] = value;
      }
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
          'name' => current.name,
          'active' => current.active,
          _ => null,
        },
    };
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.packagingFormUpdated.wireName,
      payload: <String, Object?>{
        'form_id': formId,
        'changed_fields': <Object?>[
          for (final entry in changes.entries)
            <String, Object?>{entry.key: entry.value},
        ],
        'old_values': oldValues,
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
    return _requireForm(formId);
  }

  /// 停用包装形态（`packaging.form.deactivated`，只置 active=false，不删除）。
  PackagingFormRecord deactivatePackagingForm({
    required String formId,
    String? reason,
    String? operatorId,
  }) {
    final current = _requireExplicitForm(formId);
    if (!current.active) {
      return current;
    }
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.packagingFormDeactivated.wireName,
      payload: <String, Object?>{
        'form_id': formId,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
    return _requireForm(formId);
  }

  /// 新增包装层级边（`packaging.edge.created`）。
  ///
  /// 写入前校验：两端同货品、不能自环、qty ≥2、单父、无环。
  PackagingEdgeRecord createPackagingEdge({
    required String parentFormId,
    required String childFormId,
    required int qty,
    String? operatorId,
  }) {
    final parent = _requireExplicitForm(parentFormId);
    final child = _requireExplicitForm(childFormId);
    if (parent.productId != child.productId) {
      throw ProductValidationException('包装层级边两端必须属于同一货品');
    }
    if (parentFormId == childFormId) {
      throw ProductValidationException('包装层级不能指向自己');
    }
    if (qty < 2) {
      throw ProductValidationException('包装含量 qty 必须为 ≥2 的整数');
    }
    final edges = _ledger().products.edgesForProduct(parent.productId);
    for (final edge in edges) {
      if (!edge.removed && edge.childFormId == childFormId) {
        throw ProductValidationException('该包装形态已有上级形态（单父约束）');
      }
    }
    if (_reachableByEdges(edges, childFormId, parentFormId)) {
      throw ProductValidationException('包装层级不能成环');
    }
    final edgeId = newEventId();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.packagingEdgeCreated.wireName,
      payload: <String, Object?>{
        'edge_id': edgeId,
        'parent_form_id': parentFormId,
        'child_form_id': childFormId,
        'qty': qty,
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
    return _requireEdge(edgeId);
  }

  /// 修改包装层级边的含量 qty（`packaging.edge.updated`，只影响未来）。
  PackagingEdgeRecord updatePackagingEdge({
    required String edgeId,
    required int qty,
    String? operatorId,
  }) {
    final current = _requireEdge(edgeId);
    if (qty < 2) {
      throw ProductValidationException('包装含量 qty 必须为 ≥2 的整数');
    }
    if (qty == current.qty) {
      return current;
    }
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.packagingEdgeUpdated.wireName,
      payload: <String, Object?>{
        'edge_id': edgeId,
        'changed_fields': <Object?>[
          <String, Object?>{'qty': qty},
        ],
        'old_values': <String, Object?>{'qty': current.qty},
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
    return _requireEdge(edgeId);
  }

  /// 移除包装层级边（`packaging.edge.removed`，tombstone 不物理删除）。
  PackagingEdgeRecord removePackagingEdge({
    required String edgeId,
    String? reason,
    String? operatorId,
  }) {
    final current = _requireEdge(edgeId);
    if (current.removed) {
      return current;
    }
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.packagingEdgeRemoved.wireName,
      payload: <String, Object?>{
        'edge_id': edgeId,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
    return _requireEdge(edgeId);
  }

  /// 给包装形态新增一条条码绑定（`barcode.binding.created`）。
  ///
  /// 全店 active 条码唯一：同条码已被其它形态占用时抛出显式冲突。
  BarcodeBindingRecord addBarcodeBinding({
    required String formId,
    required String barcode,
    String? operatorId,
  }) {
    _requireExplicitForm(formId);
    final normalized = barcode.trim();
    if (normalized.isEmpty) {
      throw ArgumentError('条码不能为空');
    }
    for (final candidate in _ledger().products.barcodeCandidates(normalized)) {
      if (candidate.formId == formId) {
        throw ProductValidationException('该包装形态已绑定条码：$normalized');
      }
      throw ProductValidationException(
        '条码冲突：$normalized 已被「${_formLabel(candidate.formId)}」占用（全店条码唯一）',
      );
    }
    final bindingId = newEventId();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.barcodeBindingCreated.wireName,
      payload: <String, Object?>{
        'binding_id': bindingId,
        'barcode': normalized,
        'form_id': formId,
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
    return _ledger().products.barcodeBindings[bindingId]!;
  }

  /// 移除一条条码绑定（`barcode.binding.removed`，tombstone 不物理删除）。
  BarcodeBindingRecord removeBarcodeBinding({
    required String bindingId,
    String? reason,
    String? operatorId,
  }) {
    final current = _ledger().products.barcodeBindings[bindingId];
    if (current == null) {
      throw ArgumentError('条码绑定不存在: $bindingId');
    }
    if (current.removed) {
      return current;
    }
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.barcodeBindingRemoved.wireName,
      payload: <String, Object?>{
        'binding_id': bindingId,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        if (operatorId != null && operatorId.trim().isNotEmpty)
          'operator_id': operatorId.trim(),
      },
    );
    return _ledger().products.barcodeBindings[bindingId]!;
  }

  /// 按包装形态改价（`price.changed` 带 form_id），价格历史按形态索引。
  PackagingFormRecord changeFormPrice({
    required String formId,
    required Money newPrice,
    required String operatorId,
    DateTime? effectiveAt,
  }) {
    final form = _requireExplicitForm(formId);
    final operator = _requiredText(operatorId, '操作人');
    if (newPrice.isNegative) {
      throw ArgumentError('新价格不能为负数');
    }
    if (newPrice.cents == form.priceCents) {
      throw ArgumentError('新价格与当前价格相同');
    }
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.priceChanged.wireName,
      payload: <String, Object?>{
        'product_id': form.productId,
        'form_id': formId,
        'old_price': form.price.toYuan(),
        'old_price_cents': form.price.cents,
        'new_price': newPrice.toYuan(),
        'new_price_cents': newPrice.cents,
        'effective_at': (effectiveAt ?? _clock()).toUtc().toIso8601String(),
        'operator_id': operator,
      },
    );
    return _requireForm(formId);
  }

  PackagingFormRecord _requireForm(String formId) {
    final record = _ledger().products.form(formId);
    if (record == null) {
      throw ArgumentError('包装形态不存在: $formId');
    }
    return record;
  }

  PackagingFormRecord _requireExplicitForm(String formId) {
    if (formId.startsWith('legacy:')) {
      throw ProductValidationException('旧单形态只读，不能编辑');
    }
    return _requireForm(formId);
  }

  PackagingEdgeRecord _requireEdge(String edgeId) {
    final record = _ledger().products.packagingEdges[edgeId];
    if (record == null) {
      throw ArgumentError('包装层级边不存在: $edgeId');
    }
    return record;
  }

  String _formLabel(String formId) {
    final form = _ledger().products.form(formId);
    if (form == null) {
      return formId;
    }
    final product = _ledger().products.product(form.productId);
    final productName = product?.name ?? '';
    return productName.isEmpty ? form.name : '$productName·${form.name}';
  }

  bool _reachableByEdges(
    List<PackagingEdgeRecord> edges,
    String from,
    String target,
  ) {
    final byParent = <String, List<String>>{};
    for (final edge in edges) {
      if (edge.removed) {
        continue;
      }
      byParent
          .putIfAbsent(edge.parentFormId, () => <String>[])
          .add(edge.childFormId);
    }
    final stack = <String>[from];
    final seen = <String>{from};
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      if (current == target) {
        return true;
      }
      for (final child in byParent[current] ?? const <String>[]) {
        if (seen.add(child)) {
          stack.add(child);
        }
      }
    }
    return false;
  }

  void _validatePackagingDrafts(List<PackagingFormDraft> forms) {
    if (forms.isEmpty) {
      throw ProductValidationException('至少需要一个包装形态');
    }
    for (var index = 0; index < forms.length; index++) {
      final draft = forms[index];
      if (draft.name.trim().isEmpty) {
        throw ProductValidationException('包装形态名称不能为空');
      }
      if (draft.initialPrice.isNegative) {
        throw ArgumentError('初始售价不能为负数');
      }
      if (draft.parentIndex != null) {
        if (draft.parentIndex! < 0 || draft.parentIndex! >= forms.length) {
          throw ProductValidationException('包装形态的上级形态不存在');
        }
        if (draft.parentIndex == index) {
          throw ProductValidationException('包装层级不能指向自己');
        }
        if (draft.qty == null || draft.qty! < 2) {
          throw ProductValidationException(
            '包装形态「${draft.name.trim()}」的含量必须是 ≥2 的整数',
          );
        }
      }
      var current = index;
      final seen = <int>{current};
      while (forms[current].parentIndex != null) {
        current = forms[current].parentIndex!;
        if (!seen.add(current)) {
          throw ProductValidationException('包装层级不能成环');
        }
      }
    }
    final rootCount = forms.where((draft) => draft.parentIndex == null).length;
    if (rootCount != 1) {
      throw ProductValidationException('包装层级必须只有一个根形态');
    }
    if (_singleLeafIndex(forms) < 0) {
      throw ProductValidationException('包装层级必须只有一个叶节点（最小可售形态）');
    }
    final seenBarcodes = <String>{};
    for (final draft in forms) {
      for (final raw in draft.barcodes) {
        final barcode = raw.trim();
        if (barcode.isEmpty) {
          continue;
        }
        if (!seenBarcodes.add(barcode)) {
          throw ProductValidationException('条码重复：$barcode');
        }
        if (_ledger().products.barcodeCandidates(barcode).isNotEmpty) {
          throw ProductValidationException('条码冲突：$barcode 已被占用（全店条码唯一）');
        }
      }
    }
  }

  int _singleLeafIndex(List<PackagingFormDraft> forms) {
    final hasChild = List<bool>.filled(forms.length, false);
    for (final draft in forms) {
      if (draft.parentIndex != null) {
        hasChild[draft.parentIndex!] = true;
      }
    }
    final leaves = <int>[
      for (var index = 0; index < forms.length; index++)
        if (!hasChild[index]) index,
    ];
    return leaves.length == 1 ? leaves.single : -1;
  }

  List<String> _draftPathNames(List<PackagingFormDraft> forms, int index) {
    final names = <String>[forms[index].name.trim()];
    var current = index;
    final seen = <int>{current};
    while (forms[current].parentIndex != null) {
      final parent = forms[current].parentIndex!;
      if (!seen.add(parent)) {
        break;
      }
      names.insert(0, forms[parent].name.trim());
      current = parent;
    }
    return names;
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
