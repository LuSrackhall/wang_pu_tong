import 'dart:convert';

import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../checkout/domain/checkout_permissions.dart';
import '../../store_identity/data/store_identity_service.dart';
import '../domain/return_models.dart';

/// 退货与冲正仓储。
///
/// 所有业务修正都只追加事件：按原单退货写 `return.committed`，作废收银单
/// 写 `sale.voided`。历史 `sale.committed` 事件永远不会被修改或删除。
class ReturnsRepository {
  ReturnsRepository({
    required SqliteEventStore eventStore,
    required SqliteProjectionStore projectionStore,
    required CheckoutPermissions permissions,
    required String storeId,
    required String deviceId,
    DateTime Function()? clock,
  }) : _eventStore = eventStore,
       _projectionStore = projectionStore,
       _permissions = permissions,
       _storeId = storeId,
       _deviceId = deviceId,
       _clock = clock ?? DateTime.now;

  /// 从事件存储打开退货仓储，店铺身份由 [StoreIdentityService] 统一初始化。
  factory ReturnsRepository.open(
    SqliteEventStore eventStore, {
    DateTime Function()? clock,
  }) {
    final StoreIdentity identity = ensureStoreIdentity(eventStore);
    final String deviceId = ensureDeviceId(eventStore);
    return ReturnsRepository(
      eventStore: eventStore,
      projectionStore: SqliteProjectionStore(eventStore),
      permissions: CheckoutPermissions(eventStore),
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

  /// 全部收银单及其退货/冲正状态，按收银时间倒序。
  List<SaleReturnView> listSales() {
    final LedgerProjection ledger = _ledger();
    final Map<String, List<ReturnAudit>> returnsBySale =
        <String, List<ReturnAudit>>{};
    for (final ReturnAudit record in _loadReturnAudits()) {
      returnsBySale
          .putIfAbsent(record.originalSaleId, () => <ReturnAudit>[])
          .add(record);
    }
    final Map<String, SaleVoidAudit> voids = _loadVoidAudits();
    final List<SaleReturnView> views = <SaleReturnView>[
      for (final SaleRecord sale in ledger.sales.sales.values)
        SaleReturnView.fromRecords(
          sale: sale,
          returns: returnsBySale[sale.saleId] ?? const <ReturnAudit>[],
          voidRecord: voids[sale.saleId],
        ),
    ];
    views.sort((SaleReturnView a, SaleReturnView b) {
      final int byTime = b.sale.occurredAt.compareTo(a.sale.occurredAt);
      return byTime != 0 ? byTime : a.sale.saleId.compareTo(b.sale.saleId);
    });
    return List<SaleReturnView>.unmodifiable(views);
  }

  /// 单张收银单的退货视图；不存在返回 null。
  SaleReturnView? saleView(String saleId) {
    final SaleRecord? sale = _ledger().sales.sale(saleId);
    if (sale == null) {
      return null;
    }
    return SaleReturnView.fromRecords(
      sale: sale,
      returns: _loadReturnAudits()
          .where((ReturnAudit record) => record.originalSaleId == saleId)
          .toList(growable: false),
      voidRecord: _loadVoidAudits()[saleId],
    );
  }

  /// 校验管理授权码。
  bool verifyManagerPin(String pin) => _permissions.verifyManagerPin(pin);

  /// 按原收银单发起退货，追加 `return.committed` 事件。
  ///
  /// [quantities] 的键是原单行标识 `lineId`，值是本次退货数量；同一商品
  /// 多行时按行独立统计，只允许退原单中存在且尚未退完的行，累计退货数量
  /// 不得超过该行原单数量。
  ReturnAudit commitReturn({
    required String saleId,
    required Map<String, num> quantities,
    required String refundMethod,
    required String reason,
    required String operatorId,
    required String authorizedBy,
    required String authorizationCode,
  }) {
    _requirePermission(authorizationCode);
    final String normalizedMethod = _requiredText(refundMethod, '退款方式');
    final String normalizedReason = _requiredText(reason, '退货原因');
    final String normalizedOperator = _requiredText(operatorId, '操作人');
    final String normalizedAuthorizer = _requiredText(authorizedBy, '授权人');

    final SaleReturnView? view = saleView(saleId);
    if (view == null) {
      throw ReturnsException('原收银单不存在');
    }
    if (view.isVoided) {
      throw ReturnsException('该收银单已作废，不能再退货');
    }

    final List<Map<String, Object?>> lines = <Map<String, Object?>>[];
    var selectedCount = 0;
    for (final ReturnableLine line in view.lines) {
      final num qty = quantities[line.lineId] ?? 0;
      if (qty == 0) {
        continue;
      }
      if (qty < 0) {
        throw ReturnsException('退货数量不能为负数');
      }
      if (qty > line.remainingQty) {
        throw ReturnsException(
          '商品「${line.line.name}」退货数量超过可退数量 '
          '${line.remainingQty}',
        );
      }
      selectedCount++;
      final bool fullLine = qty == line.remainingQty;
      final Money discount = fullLine
          ? line.remainingDiscount
          : line.remainingDiscount * qty / line.remainingQty;
      lines.add(<String, Object?>{
        'line_id': line.lineId,
        'stock_unit_id': line.line.stockUnitId,
        if (line.line.groupId != null) 'group_id': line.line.groupId,
        'sku': line.line.sku,
        'name': line.line.name,
        'qty': qty,
        'unit_price': line.line.unitPrice.toYuan(),
        'unit_price_cents': line.line.unitPrice.cents,
        'discount': discount.toYuan(),
        'discount_cents': discount.cents,
      });
    }
    if (selectedCount == 0) {
      throw ReturnsException('请选择至少一件商品并填写退货数量');
    }

    final String returnId = newEventId();
    final database = _eventStore.database;
    database.execute('BEGIN IMMEDIATE');
    late final LedgerEvent event;
    try {
      final LedgerProjection ledger = _ledger();
      for (final line in lines) {
        final String stockUnitId = (line['stock_unit_id'] as String?) ?? '';
        if (stockUnitId.isNotEmpty &&
            ledger.stockUnits.isDeleted(stockUnitId)) {
          throw ReturnsException('该商品规格已删除，历史单据仅可查看，不能退货：${line['name']}');
        }
      }
      event = _eventStore.appendNew(
        storeId: _storeId,
        deviceId: _deviceId,
        type: LedgerEventType.returnCommitted.wireName,
        payload: <String, Object?>{
          'return_id': returnId,
          'original_sale_id': saleId,
          'lines': lines,
          'refund_method': normalizedMethod,
          'operator_id': normalizedOperator,
          'authorized_by': normalizedAuthorizer,
          'reason': normalizedReason,
          'authorization_method': 'manager_pin',
        },
        now: _clock(),
      );
      for (final line in lines) {
        final String stockUnitId = line['stock_unit_id'] as String? ?? '';
        if (stockUnitId.isEmpty) {
          continue;
        }
        _eventStore.appendNew(
          storeId: _storeId,
          deviceId: _deviceId,
          type: LedgerEventType.stockMoved.wireName,
          payload: <String, Object?>{
            'movement_id': newEventId(),
            'stock_unit_id': stockUnitId,
            'direction': 'in',
            'qty': line['qty'],
            'delta': line['qty'],
            'reason': '退货回库存',
            'reference': returnId,
            'operator_id': normalizedOperator,
            'authorized_by': normalizedAuthorizer,
          },
          now: _clock(),
        );
      }
      database.execute('COMMIT');
    } catch (_) {
      database.execute('ROLLBACK');
      rethrow;
    }
    return ReturnAudit.fromEvent(event);
  }

  /// 作废收银单（冲正），追加 `sale.voided` 事件。
  ///
  /// 同一张收银单只能冲正一次；已发生退货的收银单不允许直接作废，避免
  /// 账目重复冲减。
  SaleVoidAudit voidSale({
    required String saleId,
    required String reason,
    required String operatorId,
    required String authorizedBy,
    required String authorizationCode,
  }) {
    _requirePermission(authorizationCode);
    final String normalizedReason = _requiredText(reason, '冲正原因');
    final String normalizedOperator = _requiredText(operatorId, '操作人');
    final String normalizedAuthorizer = _requiredText(authorizedBy, '授权人');

    final SaleReturnView? view = saleView(saleId);
    if (view == null) {
      throw ReturnsException('收银单不存在');
    }
    if (view.isVoided) {
      throw ReturnsException('该收银单已作废，不能重复冲正');
    }
    if (view.hasReturns) {
      throw ReturnsException('该收银单已发生退货，不能作废；请通过退货流程处理');
    }

    final LedgerEvent event = _eventStore.appendNew(
      storeId: _storeId,
      deviceId: _deviceId,
      type: LedgerEventType.saleVoided.wireName,
      payload: <String, Object?>{
        'sale_id': saleId,
        'reason': normalizedReason,
        'operator_id': normalizedOperator,
        'authorized_by': normalizedAuthorizer,
        'authorization_method': 'manager_pin',
      },
      now: _clock(),
    );
    return SaleVoidAudit.fromEvent(event);
  }

  LedgerProjection _ledger() {
    if (!_projectionStore.isBuilt) {
      return _projectionStore.restore();
    }
    return _projectionStore.refresh();
  }

  List<ReturnAudit> _loadReturnAudits() {
    final rows = _eventStore.database.select(
      'SELECT event_id, occurred_at_ms, payload_json FROM events '
      'WHERE type = ? '
      'ORDER BY hlc_physical ASC, hlc_logical ASC, device_id ASC',
      <Object?>[LedgerEventType.returnCommitted.wireName],
    );
    return <ReturnAudit>[
      for (final row in rows)
        ReturnAudit.fromPayload(
          Map<String, Object?>.from(
            jsonDecode(row['payload_json'] as String) as Map,
          ),
          eventId: row['event_id'] as String,
          occurredAt: DateTime.fromMillisecondsSinceEpoch(
            row['occurred_at_ms'] as int,
            isUtc: true,
          ),
        ),
    ];
  }

  Map<String, SaleVoidAudit> _loadVoidAudits() {
    final rows = _eventStore.database.select(
      'SELECT event_id, occurred_at_ms, payload_json FROM events '
      'WHERE type = ? '
      'ORDER BY hlc_physical ASC, hlc_logical ASC, device_id ASC',
      <Object?>[LedgerEventType.saleVoided.wireName],
    );
    final Map<String, SaleVoidAudit> audits = <String, SaleVoidAudit>{};
    for (final row in rows) {
      final SaleVoidAudit audit = SaleVoidAudit.fromPayload(
        Map<String, Object?>.from(
          jsonDecode(row['payload_json'] as String) as Map,
        ),
        eventId: row['event_id'] as String,
        occurredAt: DateTime.fromMillisecondsSinceEpoch(
          row['occurred_at_ms'] as int,
          isUtc: true,
        ),
      );
      audits[audit.saleId] = audit;
    }
    return audits;
  }

  void _requirePermission(String authorizationCode) {
    if (!_permissions.canPerformSensitiveOperations) {
      throw ReturnsException('当前员工角色无退货权限，请切换老板角色');
    }
    if (!_permissions.verifyManagerPin(authorizationCode)) {
      throw ReturnsException('管理授权码不正确，操作未生效');
    }
  }

  static String _requiredText(String value, String label) {
    final String normalized = value.trim();
    if (normalized.isEmpty) {
      throw ReturnsException('$label不能为空');
    }
    return normalized;
  }
}
