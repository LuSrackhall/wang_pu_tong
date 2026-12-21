import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../checkout/domain/checkout_permissions.dart';
import '../../store_identity/data/store_identity_service.dart';

/// 库存操作权限错误。
final class StockPermissionException implements Exception {
  StockPermissionException(this.message);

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

/// 库存作业的一个包装形态录入行：按某包装形态的件数录入。
final class StockMovementLine {
  const StockMovementLine({required this.formId, required this.qty});

  final String formId;
  final num qty;
}

/// 库存列表项：商品当前资料与投影库存。
class StockItem {
  const StockItem({
    required this.product,
    required this.quantity,
    this.breakdown = const <PackagingQtyBreakdown>[],
    this.forms = const <PackagingFormRecord>[],
    this.leafQtyByForm = const <String, int>{},
  });

  final ProductRecord product;
  final num quantity;

  /// 按包装树自顶向下取整的混合展示（如 3 条 1 盒 15 支）。
  final List<PackagingQtyBreakdown> breakdown;

  /// 该货品的包装形态（旧数据为合成的旧单形态）。
  final List<PackagingFormRecord> forms;

  /// form_id → 1 个该形态等于多少个叶件（结构异常时缺省）。
  final Map<String, int> leafQtyByForm;

  /// 负库存允许存在（以货架物理现实兜底），但界面必须标红提示。
  bool get isNegative => quantity < 0;
}

/// 库存出入库与盘点仓储。
///
/// 所有库存变更只追加 `stock.moved` 事件，当前库存永远由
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
    DateTime Function()? clock,
  }) {
    final StoreIdentity identity = ensureStoreIdentity(eventStore);
    final String deviceId = ensureDeviceId(eventStore);
    return StockRepository(
      eventStore: eventStore,
      projectionStore: SqliteProjectionStore(eventStore),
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

  /// 全部商品的库存视图，按商品名称与 SKU 排序。
  List<StockItem> listStockItems() {
    final LedgerProjection ledger = _ledger();
    final List<StockItem> items =
        <StockItem>[
          for (final ProductRecord product in ledger.products.products.values)
            _stockItemFor(ledger, product),
        ]..sort((StockItem a, StockItem b) {
          final int byName = a.product.name.compareTo(b.product.name);
          return byName != 0 ? byName : a.product.sku.compareTo(b.product.sku);
        });
    return List<StockItem>.unmodifiable(items);
  }

  /// 单个商品的库存视图；商品不存在返回 null。
  StockItem? stockItem(String productId) {
    final LedgerProjection ledger = _ledger();
    final ProductRecord? product = ledger.products.product(productId);
    if (product == null) {
      return null;
    }
    return _stockItemFor(ledger, product);
  }

  StockItem _stockItemFor(LedgerProjection ledger, ProductRecord product) {
    final num quantity = ledger.inventory.stockFor(product.productId);
    final forms = ledger.products.formsForProduct(product.productId);
    final leafQtyByForm = <String, int>{};
    for (final form in forms) {
      final leaf = ledger.products.leafQtyOf(form.formId);
      if (leaf != null) {
        leafQtyByForm[form.formId] = leaf;
      }
    }
    return StockItem(
      product: product,
      quantity: quantity,
      breakdown: quantity < 0
          ? const <PackagingQtyBreakdown>[]
          : ledger.products.breakdownLeafQty(product.productId, quantity),
      forms: forms,
      leafQtyByForm: leafQtyByForm,
    );
  }

  /// 某货品的全部包装形态（旧数据为合成的旧单形态）。
  List<PackagingFormRecord> packagingForms(String productId) =>
      _ledger().products.formsForProduct(productId);

  /// 1 个该形态等于多少个叶件；结构有阻断级 issue 时返回 null。
  int? leafQtyOf(String formId) => _ledger().products.leafQtyOf(formId);

  /// 根 → 该形态的形态名数组（如 [条, 盒, 支]）。
  List<String> formPath(String formId) => _ledger().products.pathOf(formId);

  /// 指定商品的库存流水，按发生顺序（HLC）升序。
  List<StockMovementRecord> movementsFor(String productId) {
    final List<StockMovementRecord> sorted =
        _ledger().inventory.movementsFor(productId).toList()
          ..sort((StockMovementRecord a, StockMovementRecord b) {
            final int byHlc = a.hlc.compareTo(b.hlc);
            return byHlc != 0 ? byHlc : a.eventId.compareTo(b.eventId);
          });
    return List<StockMovementRecord>.unmodifiable(sorted);
  }

  /// 录入一条库存变动，追加 `stock.moved` 事件。
  ///
  /// 入库/出库数量必须大于 0；盘点数量是实盘数量，可为 0。
  /// 盘点属敏感操作，必须校验管理授权码并记录授权人；入库/出库只需
  /// 记录操作人。
  ///
  /// [formId] 是录入的包装形态：qty 是该形态的件数，按 leaf_qty_snapshot
  /// 折算为叶件数（leaf_qty = qty × leaf_qty_snapshot），delta 用叶件数。
  /// 未传 formId 时仅在商品只有一个包装形态（含旧单形态）时自动取它。
  StockMovementRecord recordMovement({
    required String productId,
    required StockDirection direction,
    required num qty,
    String? formId,
    required String operatorId,
    required String authorizedBy,
    String authorizationCode = '',
    String? reason,
    String reference = '',
  }) {
    _requireProduct(productId);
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
    final PackagingFormRecord? form = _resolveMovementForm(productId, formId);
    final int? leafQtySnapshot = form == null
        ? null
        : _ledger().products.leafQtyOf(form.formId);
    if (form != null && leafQtySnapshot == null) {
      throw ArgumentError('商品包装结构异常，无法折算');
    }
    final num leafQty = leafQtySnapshot == null ? qty : qty * leafQtySnapshot;
    final String movementId = newEventId();
    final String trimmedReason = reason?.trim() ?? '';
    final num currentStock = _ledger().inventory.stockFor(productId);
    final num delta = switch (direction) {
      StockDirection.inbound => leafQty,
      StockDirection.outbound => -leafQty,
      StockDirection.stocktake => leafQty - currentStock,
    };
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockMoved.wireName,
      payload: <String, Object?>{
        'movement_id': movementId,
        'product_id': productId,
        'direction': direction.wireName,
        'qty': qty,
        'delta': delta,
        'reason': trimmedReason.isEmpty ? direction.label : trimmedReason,
        'reference': reference.trim(),
        'operator_id': normalizedOperator,
        'authorized_by': normalizedAuthorizer,
        if (form != null) ...<String, Object?>{
          'form_id': form.formId,
          'form_name_snapshot': form.name,
          'form_path_snapshot': _ledger().products.pathOf(form.formId),
          'leaf_qty_snapshot': leafQtySnapshot,
          'leaf_qty': leafQty,
        },
      },
      now: _clock(),
    );
    return _ledger().inventory
        .movementsFor(productId)
        .lastWhere(
          (StockMovementRecord record) => record.movementId == movementId,
        );
  }

  /// 混合多形态盘点：按多个包装形态的实盘数量合计折算叶件数。
  ///
  /// 单形态盘点走 recordMovement(stocktake, formId)（带 form 快照五字段）；
  /// 多形态混合盘点没有单一 form：只写 leaf_qty = 实盘叶件数合计。
  StockMovementRecord recordStocktake({
    required String productId,
    required List<StockMovementLine> entries,
    required String operatorId,
    required String authorizedBy,
    required String authorizationCode,
    String? reason,
    String reference = '',
  }) {
    _requireProduct(productId);
    if (entries.isEmpty) {
      throw ArgumentError('请至少录入一个包装形态的实盘数量');
    }
    final String normalizedOperator = operatorId.trim();
    if (normalizedOperator.isEmpty) {
      throw ArgumentError('操作人不能为空');
    }
    final String normalizedAuthorizer = authorizedBy.trim();
    if (normalizedAuthorizer.isEmpty) {
      throw ArgumentError('盘点必须填写授权人');
    }
    if (!_permissions.canPerformSensitiveOperations) {
      throw StockPermissionException('当前员工角色无盘点权限，请切换老板角色');
    }
    if (!_permissions.verifyManagerPin(authorizationCode)) {
      throw StockPermissionException('管理授权码不正确，操作未生效');
    }
    if (entries.length == 1) {
      return recordMovement(
        productId: productId,
        direction: StockDirection.stocktake,
        qty: entries.single.qty,
        formId: entries.single.formId,
        operatorId: operatorId,
        authorizedBy: authorizedBy,
        authorizationCode: authorizationCode,
        reason: reason,
        reference: reference,
      );
    }
    final products = _ledger().products;
    num totalLeaf = 0;
    for (final entry in entries) {
      if (entry.qty < 0) {
        throw ArgumentError('盘点数量不能为负数');
      }
      final form = products.form(entry.formId);
      if (form == null) {
        throw ArgumentError('包装形态不存在: ${entry.formId}');
      }
      if (form.productId != productId) {
        throw ArgumentError('包装形态不属于该商品');
      }
      final leaf = products.leafQtyOf(entry.formId);
      if (leaf == null) {
        throw ArgumentError('商品包装结构异常，无法折算');
      }
      totalLeaf += entry.qty * leaf;
    }
    final String movementId = newEventId();
    final String trimmedReason = reason?.trim() ?? '';
    final num currentStock = _ledger().inventory.stockFor(productId);
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.stockMoved.wireName,
      payload: <String, Object?>{
        'movement_id': movementId,
        'product_id': productId,
        'direction': StockDirection.stocktake.wireName,
        'qty': totalLeaf,
        'delta': totalLeaf - currentStock,
        'reason': trimmedReason.isEmpty
            ? StockDirection.stocktake.label
            : trimmedReason,
        'reference': reference.trim(),
        'operator_id': normalizedOperator,
        'authorized_by': normalizedAuthorizer,
        'leaf_qty': totalLeaf,
      },
      now: _clock(),
    );
    return _ledger().inventory
        .movementsFor(productId)
        .lastWhere(
          (StockMovementRecord record) => record.movementId == movementId,
        );
  }

  PackagingFormRecord? _resolveMovementForm(String productId, String? formId) {
    final products = _ledger().products;
    if (formId != null) {
      final form = products.form(formId);
      if (form == null) {
        throw ArgumentError('包装形态不存在: $formId');
      }
      if (form.productId != productId) {
        throw ArgumentError('包装形态不属于该商品');
      }
      return form;
    }
    final forms = products.formsForProduct(productId);
    if (forms.length == 1) {
      return forms.single;
    }
    if (forms.length > 1) {
      throw ArgumentError('该商品有多个包装形态，请选择包装形态');
    }
    return null;
  }

  LedgerProjection _ledger() {
    if (!_projectionStore.isBuilt) {
      return _projectionStore.restore();
    }
    return _projectionStore.refresh();
  }

  ProductRecord _requireProduct(String productId) {
    final ProductRecord? product = _ledger().products.product(productId);
    if (product == null) {
      throw ArgumentError('商品不存在: $productId');
    }
    return product;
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
