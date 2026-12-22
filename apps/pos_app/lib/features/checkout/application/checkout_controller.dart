import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../../shifts/data/shift_repository_provider.dart';
import '../../stock/application/stock_controller.dart';
import '../data/checkout_repository.dart';
import '../data/checkout_repository_provider.dart';
import '../domain/checkout_models.dart';

/// 条码加入购物车的结果。
enum AddProductOutcome { added, notFound, inactive, multipleCandidates }

/// 收银界面状态：当前购物车与挂单列表。
final class CheckoutState {
  const CheckoutState({
    required this.cart,
    required this.heldOrders,
    this.stockByStockUnit = const <String, num>{},
  });

  final CartDraft cart;
  final List<CartDraft> heldOrders;

  /// 商品 ID → 当前投影库存；用于收银时提示库存不足。
  final Map<String, num> stockByStockUnit;

  /// 该行数量超过当前库存：结账会被拒绝（库存不足，请先拆箱），界面提示。
  bool isStockShort(CheckoutLine line) {
    final num? stock = stockByStockUnit[line.stockUnitId];
    return stock != null && stock < line.qty;
  }

  CheckoutState copyWith({
    CartDraft? cart,
    List<CartDraft>? heldOrders,
    Map<String, num>? stockByStockUnit,
  }) {
    return CheckoutState(
      cart: cart ?? this.cart,
      heldOrders: heldOrders ?? this.heldOrders,
      stockByStockUnit: stockByStockUnit ?? this.stockByStockUnit,
    );
  }
}

/// 收银流程控制器。
class CheckoutController extends AsyncNotifier<CheckoutState> {
  @override
  Future<CheckoutState> build() async {
    final repository = await ref.watch(checkoutRepositoryProvider.future);
    return _load(repository);
  }

  Future<CheckoutRepository> _repository() {
    return ref.read(checkoutRepositoryProvider.future);
  }

  CheckoutState _load(CheckoutRepository repository) {
    return CheckoutState(
      cart: repository.loadOrCreateActiveDraft(),
      heldOrders: repository.heldDrafts(),
      stockByStockUnit: _stockSnapshot(repository),
    );
  }

  Map<String, num> _stockSnapshot(CheckoutRepository repository) {
    return <String, num>{
      for (final StockUnitRecord unit in repository.listStockUnits())
        unit.stockUnitId: repository.stockForStockUnit(unit.stockUnitId),
    };
  }

  CheckoutState? get _current => state.value;

  /// 按条码加入库存单位；支持重复扫码累加数量。
  ///
  /// 条码命中多个 active 库存单位时返回 [AddProductOutcome.multipleCandidates]，
  /// 由收银员手工选择候选，不静默取第一个。
  Future<AddProductOutcome> addByBarcode(String barcode) async {
    final repository = await _repository();
    final units = repository.findStockUnitsByBarcode(barcode);
    if (units.isEmpty) {
      final product = repository.findProductByBarcode(barcode);
      if (product == null) {
        return AddProductOutcome.notFound;
      }
      if (!product.active) {
        return AddProductOutcome.inactive;
      }
      await addProduct(product);
      return AddProductOutcome.added;
    }
    final activeUnits = units
        .where((StockUnitRecord unit) => unit.active)
        .toList(growable: false);
    if (activeUnits.isEmpty) {
      return AddProductOutcome.inactive;
    }
    if (activeUnits.length > 1) {
      return AddProductOutcome.multipleCandidates;
    }
    await addStockUnit(activeUnits.first);
    return AddProductOutcome.added;
  }

  /// 条码候选列表（供多候选时手工选择）。
  Future<List<StockUnitRecord>> barcodeCandidates(String barcode) async {
    final repository = await _repository();
    return repository
        .findStockUnitsByBarcode(barcode)
        .where((StockUnitRecord unit) => unit.active)
        .toList(growable: false);
  }

  /// 把库存单位加入当前购物车。
  Future<void> addStockUnit(StockUnitRecord stockUnit) async {
    final repository = await _repository();
    final current = _current;
    if (current == null) {
      return;
    }
    final product = repository.listProducts().where(
      (ProductRecord item) => item.productId == stockUnit.productId,
    );
    if (product.isEmpty) {
      return;
    }
    final lines = current.cart.lines.toList();
    final index = lines.indexWhere(
      (CheckoutLine line) => line.stockUnitId == stockUnit.stockUnitId,
    );
    if (index >= 0) {
      lines[index] = lines[index].withQty(lines[index].qty + 1);
    } else {
      lines.add(CheckoutLine.fromStockUnit(stockUnit, product.first));
    }
    final cart = current.cart.copyWith(
      lines: List<CheckoutLine>.unmodifiable(lines),
      updatedAt: DateTime.now(),
    );
    repository.saveDraft(cart);
    state = AsyncData(
      current.copyWith(
        cart: cart,
        stockByStockUnit: _stockSnapshot(repository),
      ),
    );
  }

  /// 把商品加入当前购物车。
  Future<void> addProduct(ProductRecord product) async {
    final repository = await _repository();
    final current = _current;
    if (current == null) {
      return;
    }
    final List<StockUnitRecord> units = repository
        .listStockUnits()
        .where((StockUnitRecord unit) => unit.productId == product.productId)
        .toList(growable: false);
    if (units.isNotEmpty) {
      await addStockUnit(units.first);
      return;
    }
    final lines = current.cart.lines.toList();
    final index = lines.indexWhere(
      (CheckoutLine line) => line.productId == product.productId,
    );
    if (index >= 0) {
      lines[index] = lines[index].withQty(lines[index].qty + 1);
    } else {
      lines.add(CheckoutLine.fromProduct(product));
    }
    final cart = current.cart.copyWith(
      lines: List<CheckoutLine>.unmodifiable(lines),
      updatedAt: DateTime.now(),
    );
    repository.saveDraft(cart);
    state = AsyncData(
      current.copyWith(
        cart: cart,
        stockByStockUnit: _stockSnapshot(repository),
      ),
    );
  }

  /// 修改某行数量；数量不大于 0 时删除该行。
  Future<void> setQty(String productId, num qty) async {
    final repository = await _repository();
    final current = _current;
    if (current == null) {
      return;
    }
    final lines = <CheckoutLine>[
      for (final line in current.cart.lines)
        if (line.productId != productId)
          line
        else if (qty > 0)
          line.withQty(qty),
    ];
    final cart = current.cart.copyWith(
      lines: List<CheckoutLine>.unmodifiable(lines),
      updatedAt: DateTime.now(),
    );
    repository.saveDraft(cart);
    state = AsyncData(
      current.copyWith(
        cart: cart,
        stockByStockUnit: _stockSnapshot(repository),
      ),
    );
  }

  Future<void> removeLine(String productId) => setQty(productId, 0);

  /// 本单优惠价：仅老板角色可发起，且必须通过管理授权码校验并记录授权人。
  ///
  /// 只改本单当前行的成交价（随 sale.committed 的 price_override 留痕），
  /// 不修改商品档案售价，也不产生 price.changed。
  Future<void> overridePrice({
    required String productId,
    required Money newPrice,
    required String operatorId,
    required String authorizationCode,
  }) async {
    final repository = await _repository();
    if (!repository.canPerformSensitiveOperations) {
      throw CheckoutException('当前员工角色无改价权限，请切换老板角色');
    }
    if (!repository.isManagerPinConfigured) {
      throw CheckoutException('尚未设置管理授权码，请先在设置页「修改管理授权码」中设置');
    }
    if (!repository.verifyManagerPin(authorizationCode)) {
      throw CheckoutException('管理授权码不正确，本单优惠价未生效');
    }
    final current = _current;
    if (current == null) {
      return;
    }
    final line = current.cart.lineFor(productId);
    if (line == null) {
      throw CheckoutException('商品不在购物车中');
    }
    if (newPrice.isNegative) {
      throw CheckoutException('单价不能为负数');
    }
    final operator = operatorId.trim();
    if (operator.isEmpty) {
      throw CheckoutException('授权人不能为空');
    }
    final lines = <CheckoutLine>[
      for (final item in current.cart.lines)
        if (item.productId == productId)
          item.withPrice(newPrice: newPrice, authorizedBy: operator)
        else
          item,
    ];
    final cart = current.cart.copyWith(
      lines: List<CheckoutLine>.unmodifiable(lines),
      updatedAt: DateTime.now(),
    );
    repository.saveDraft(cart);
    state = AsyncData(
      current.copyWith(
        cart: cart,
        stockByStockUnit: _stockSnapshot(repository),
      ),
    );
  }

  /// 挂单并开启一张新的空购物车。
  Future<void> hold({String note = ''}) async {
    final repository = await _repository();
    final current = _current;
    if (current == null) {
      return;
    }
    repository.holdDraft(current.cart, note: note);
    final fresh = repository.createDraft();
    state = AsyncData(
      current.copyWith(
        cart: fresh,
        heldOrders: repository.heldDrafts(),
        stockByStockUnit: _stockSnapshot(repository),
      ),
    );
  }

  /// 取回一张挂单，替换当前空购物车。
  Future<void> retrieve(String draftId) async {
    final repository = await _repository();
    final current = _current;
    if (current == null) {
      return;
    }
    final draft = repository.retrieveDraft(draftId);
    if (current.cart.isEmpty) {
      repository.deleteDraft(current.cart.draftId);
    }
    state = AsyncData(
      current.copyWith(
        cart: draft,
        heldOrders: repository.heldDrafts(),
        stockByStockUnit: _stockSnapshot(repository),
      ),
    );
  }

  /// 清空当前购物车（保留新的空草稿）。
  Future<void> clear() async {
    final repository = await _repository();
    final current = _current;
    if (current == null) {
      return;
    }
    repository.deleteDraft(current.cart.draftId);
    final fresh = repository.createDraft();
    state = AsyncData(
      current.copyWith(
        cart: fresh,
        stockByStockUnit: _stockSnapshot(repository),
      ),
    );
  }

  /// 结账：生成 `sale.committed` 事件，返回结账结果。
  ///
  /// 必须先开班：收银单归属当前打开的班次；没有打开班次时给出明确提示，
  /// 不再静默写入 `local-shift`。
  Future<CommitSaleResult> checkout({
    required String operatorId,
    required List<CheckoutPayment> payments,
  }) async {
    final repository = await _repository();
    final shiftRepository = await ref.read(shiftRepositoryProvider.future);
    final ShiftRecord? shift = shiftRepository.currentOpenShift();
    if (shift == null) {
      throw CheckoutException('当前没有打开的班次，请先开班');
    }
    final current = _current;
    if (current == null) {
      throw CheckoutException('收银状态尚未就绪');
    }
    final result = repository.commitSale(
      draft: current.cart,
      operatorId: operatorId,
      payments: payments,
      shiftId: shift.shiftId,
    );
    final fresh = repository.createDraft();
    state = AsyncData(
      current.copyWith(
        cart: fresh,
        heldOrders: repository.heldDrafts(),
        stockByStockUnit: _stockSnapshot(repository),
      ),
    );
    ref.invalidate(stockProvider);
    return result;
  }
}

final checkoutControllerProvider =
    AsyncNotifierProvider<CheckoutController, CheckoutState>(
      CheckoutController.new,
      retry: (int retryCount, Object error) => null,
    );
