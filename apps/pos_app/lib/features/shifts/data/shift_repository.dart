import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../checkout/data/checkout_local_store.dart';
import '../../store_identity/data/store_identity_service.dart';

/// 班次业务错误。
final class ShiftException implements Exception {
  ShiftException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 班次生命周期仓储。
///
/// 开班/关班只追加 `shift.opened`/`shift.closed` 事件；班次现金汇总由
/// 事件投影实时计算，不存可变字段。
class ShiftRepository {
  ShiftRepository({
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

  /// 从事件存储打开班次仓储，店铺身份由 [StoreIdentityService] 统一初始化。
  factory ShiftRepository.open(
    SqliteEventStore eventStore, {
    DateTime Function()? clock,
  }) {
    final StoreIdentity identity = ensureStoreIdentity(eventStore);
    String? deviceId = eventStore.meta('device_id');
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = newEventId();
      eventStore.setMeta('device_id', deviceId);
    }
    return ShiftRepository(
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

  /// 最新未关班的班次；没有打开班次时返回 null。
  ShiftRecord? currentOpenShift() {
    final List<ShiftRecord> open = _ledger().shifts.openShifts.toList()
      ..sort((ShiftRecord a, ShiftRecord b) {
        final int byOpenedAt = b.openedAt.compareTo(a.openedAt);
        return byOpenedAt != 0 ? byOpenedAt : b.shiftId.compareTo(a.shiftId);
      });
    return open.isEmpty ? null : open.first;
  }

  /// 全部班次，按开班时间倒序。
  List<ShiftRecord> listShifts() {
    final List<ShiftRecord> shifts =
        _ledger().shifts.shifts.values.toList(growable: false)..sort((
          ShiftRecord a,
          ShiftRecord b,
        ) {
          final int byOpenedAt = b.openedAt.compareTo(a.openedAt);
          return byOpenedAt != 0 ? byOpenedAt : b.shiftId.compareTo(a.shiftId);
        });
    return List<ShiftRecord>.unmodifiable(shifts);
  }

  /// 指定班次的当前应有现金（开班现金 + 该班次现金净额）。
  Money? expectedCashFor(String shiftId) {
    return _ledger().shiftReport(shiftId)?.expectedCash;
  }

  /// 指定班次的班结汇总（班次、销售汇总与应有现金）。
  ShiftReport? shiftReportFor(String shiftId) {
    return _ledger().shiftReport(shiftId);
  }

  /// 开班：校验操作人与开班现金，写入 `shift.opened`。
  ShiftRecord openShift({
    required String operatorId,
    required Money openingCash,
  }) {
    final String operator = operatorId.trim();
    if (operator.isEmpty) {
      throw ShiftException('操作人不能为空');
    }
    if (openingCash.isNegative) {
      throw ShiftException('开班现金不能为负数');
    }
    if (currentOpenShift() != null) {
      throw ShiftException('已有打开的班次，请先关班');
    }
    final String shiftId = newEventId();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.shiftOpened.wireName,
      payload: <String, Object?>{
        'shift_id': shiftId,
        'operator_id': operator,
        'opening_cash': openingCash.toYuan(),
        'opening_cash_cents': openingCash.cents,
      },
      now: _clock(),
    );
    return _ledger().shifts.shift(shiftId)!;
  }

  /// 关班：计算应有现金与差异，写入 `shift.closed`。
  ///
  /// 当前购物车还有未结商品时拒绝关班，避免未结草稿被带入下一班次。
  ShiftRecord closeShift({
    required String shiftId,
    required Money closingCash,
    String? varianceReason,
  }) {
    final LedgerProjection ledger = _ledger();
    final ShiftRecord? shift = ledger.shifts.shift(shiftId);
    if (shift == null) {
      throw ShiftException('班次不存在');
    }
    if (shift.closed) {
      throw ShiftException('该班次已关班');
    }
    if (closingCash.isNegative) {
      throw ShiftException('实收现金不能为负数');
    }
    final CheckoutLocalStore checkoutStore = CheckoutLocalStore(
      _eventStore.database,
    );
    final draft = checkoutStore.activeDraft();
    if (draft != null && draft.lines.isNotEmpty) {
      throw ShiftException('购物车还有未结商品，请先挂单或清空后再关班');
    }
    final ShiftReport? report = ledger.shiftReport(shiftId);
    final Money expectedCash = report?.expectedCash ?? shift.openingCash;
    final Money variance = closingCash - expectedCash;
    final String? reason = varianceReason?.trim();
    _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.shiftClosed.wireName,
      payload: <String, Object?>{
        'shift_id': shiftId,
        'closing_cash': closingCash.toYuan(),
        'closing_cash_cents': closingCash.cents,
        'expected_cash': expectedCash.toYuan(),
        'expected_cash_cents': expectedCash.cents,
        'variance': variance.toYuan(),
        'variance_cents': variance.cents,
        if (reason != null && reason.isNotEmpty) 'variance_reason': reason,
      },
      now: _clock(),
    );
    return _ledger().shifts.shift(shiftId)!;
  }

  LedgerProjection _ledger() {
    if (!_projectionStore.isBuilt) {
      return _projectionStore.restore();
    }
    return _projectionStore.refresh();
  }
}
