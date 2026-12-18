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

/// 库存列表项：商品当前资料与投影库存。
class StockItem {
  const StockItem({required this.product, required this.quantity});

  final ProductRecord product;
  final num quantity;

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
    String? deviceId = eventStore.meta('device_id');
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = newEventId();
      eventStore.setMeta('device_id', deviceId);
    }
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
            StockItem(
              product: product,
              quantity: ledger.inventory.stockFor(product.productId),
            ),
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
    return StockItem(
      product: product,
      quantity: ledger.inventory.stockFor(productId),
    );
  }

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
  StockMovementRecord recordMovement({
    required String productId,
    required StockDirection direction,
    required num qty,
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
    final String movementId = newEventId();
    final String trimmedReason = reason?.trim() ?? '';
    final num currentStock = _ledger().inventory.stockFor(productId);
    final num delta = switch (direction) {
      StockDirection.inbound => qty,
      StockDirection.outbound => -qty,
      StockDirection.stocktake => qty - currentStock,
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
      },
      now: _clock(),
    );
    return _ledger().inventory
        .movementsFor(productId)
        .lastWhere(
          (StockMovementRecord record) => record.movementId == movementId,
        );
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
