import 'dart:convert';

import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

import '../../products/data/product_repository.dart';
import '../../store_identity/data/store_identity_service.dart';
import '../domain/checkout_permissions.dart';
import '../domain/checkout_models.dart';
import '../domain/receipt.dart';
import 'checkout_local_store.dart';

bool _isSqliteBusy(SqliteException error) =>
    error.resultCode == 5 || error.resultCode == 6;

T _withSqliteBusyRetry<T>(T Function() action) {
  var attempts = 0;
  while (true) {
    try {
      return action();
    } on SqliteException catch (error) {
      attempts++;
      if (attempts >= 3 || !_isSqliteBusy(error)) {
        rethrow;
      }
    }
  }
}

/// 结账结果。
final class CommitSaleResult {
  const CommitSaleResult({
    required this.saleId,
    required this.eventId,
    required this.duplicate,
    required this.receipt,
  });

  final String saleId;
  final String eventId;

  /// true 表示这笔收银单之前已提交过，本次没有重复写入事件。
  final bool duplicate;

  final ReceiptDocument receipt;
}

/// 收银仓储：草稿持久化、商品条码查询与 `sale.committed` 事件提交。
class CheckoutRepository {
  CheckoutRepository({
    required SqliteEventStore eventStore,
    required CheckoutLocalStore localStore,
    required ProductRepository productRepository,
    required CheckoutPermissions permissions,
    required String storeId,
    required String deviceId,
    DateTime Function()? clock,
  }) : _eventStore = eventStore,
       _localStore = localStore,
       _productRepository = productRepository,
       _permissions = permissions,
       _storeId = storeId,
       _deviceId = deviceId,
       _clock = clock ?? DateTime.now;

  /// 从事件存储打开收银仓储，店铺身份统一由 [StoreIdentityService] 初始化。
  factory CheckoutRepository.open(
    SqliteEventStore eventStore, {
    DateTime Function()? clock,
  }) {
    final productRepository = ProductRepository.open(eventStore, clock: clock);
    final StoreIdentity identity = ensureStoreIdentity(eventStore);
    final String deviceId = ensureDeviceId(eventStore);
    return CheckoutRepository(
      eventStore: eventStore,
      localStore: CheckoutLocalStore(eventStore.database),
      productRepository: productRepository,
      permissions: CheckoutPermissions(eventStore),
      storeId: identity.storeId,
      deviceId: deviceId,
      clock: clock,
    );
  }

  final SqliteEventStore _eventStore;
  final CheckoutLocalStore _localStore;
  final ProductRepository _productRepository;
  final CheckoutPermissions _permissions;
  final String _storeId;
  final String _deviceId;
  final DateTime Function() _clock;

  String get storeId => _storeId;

  DateTime now() => _clock();

  /// 按条码（商品 SKU）精确查找商品；不存在返回 null。
  ///
  /// 历史数据可能存在重复 SKU：匹配到多个商品时抛出明确异常而不是
  /// 静默返回排序靠前的第一个，避免把价格/库存记到错误商品。
  ProductRecord? findProductByBarcode(String barcode) {
    final normalized = barcode.trim();
    if (normalized.isEmpty) {
      return null;
    }
    final matches = _productRepository
        .listProducts()
        .where((product) => product.sku == normalized)
        .toList(growable: false);
    if (matches.length > 1) {
      throw CheckoutException('SKU 对应多个商品，请手工选择');
    }
    return matches.isEmpty ? null : matches.first;
  }

  /// 按条码精确查找库存单位；条码命中多个库存单位时显式列候选，不静默。
  List<StockUnitRecord> findStockUnitsByBarcode(String barcode) {
    final normalized = barcode.trim();
    if (normalized.isEmpty) {
      return const <StockUnitRecord>[];
    }
    return _productRepository.findStockUnitsByBarcode(normalized);
  }

  /// 全部商品，供手动选择商品等场景使用。
  List<ProductRecord> listProducts() => _productRepository.listProducts();

  /// 全部库存单位。
  List<StockUnitRecord> listStockUnits() => _productRepository.listStockUnits();

  /// 指定库存单位当前投影库存。
  num stockForStockUnit(String stockUnitId) =>
      _productRepository.stockForStockUnit(stockUnitId);

  /// 当前购物车草稿；不存在时新建一个空草稿。
  CartDraft loadOrCreateActiveDraft() {
    return _localStore.activeDraft() ?? createDraft();
  }

  /// 当前购物车草稿是否还有未结商品。
  bool hasPendingCart() {
    final CartDraft? draft = _localStore.activeDraft();
    return draft != null && draft.lines.isNotEmpty;
  }

  /// 新建空购物车草稿并立即落盘。
  CartDraft createDraft() {
    final now = _clock();
    final draft = CartDraft(
      draftId: newEventId(),
      saleId: newEventId(),
      status: DraftStatus.active,
      note: '',
      createdAt: now,
      updatedAt: now,
      lines: const <CheckoutLine>[],
    );
    _localStore.save(draft);
    return draft;
  }

  /// 保存草稿；每次变更都会持久化，重启后不丢。
  void saveDraft(CartDraft draft) {
    _localStore.save(draft.copyWith(updatedAt: _clock()));
  }

  /// 挂单：把当前草稿标记为挂起并记录备注。
  void holdDraft(CartDraft draft, {String note = ''}) {
    if (draft.lines.isEmpty) {
      throw CheckoutException('购物车为空，无法挂单');
    }
    _localStore.save(
      draft.copyWith(
        status: DraftStatus.held,
        note: note.trim(),
        updatedAt: _clock(),
      ),
    );
  }

  /// 取单：把挂起草稿恢复为当前购物车。
  CartDraft retrieveDraft(String draftId) {
    final draft = _localStore.draftById(draftId);
    if (draft == null) {
      throw CheckoutException('挂单不存在或已被取走');
    }
    if (draft.status != DraftStatus.held) {
      throw CheckoutException('该草稿不是挂起状态');
    }
    final active = _localStore.activeDraft();
    if (active != null && active.lines.isNotEmpty) {
      throw CheckoutException('请先挂单或清空当前购物车');
    }
    if (active != null) {
      _localStore.delete(active.draftId);
    }
    final updated = draft.copyWith(
      status: DraftStatus.active,
      updatedAt: _clock(),
    );
    _localStore.save(updated);
    return updated;
  }

  /// 删除草稿。
  void deleteDraft(String draftId) {
    _localStore.delete(draftId);
  }

  /// 全部挂起单。
  List<CartDraft> heldDrafts() => _localStore.heldDrafts();

  /// 校验管理授权码。
  bool verifyManagerPin(String pin) => _permissions.verifyManagerPin(pin);

  /// 是否已设置过管理授权码（未设置时所有授权码校验不通过）。
  bool get isManagerPinConfigured => _permissions.isManagerPinConfigured;

  /// 当前员工角色是否可发起改价等敏感操作。
  bool get canPerformSensitiveOperations =>
      _permissions.canPerformSensitiveOperations;

  /// 修改管理授权码。
  void setManagerPin(String pin) => _permissions.setManagerPin(pin);

  /// 提交收银单：写入一条 `sale.committed` 事件，并按行追加 `stock.moved`
  /// 销售出库事件（按数量扣减库存）后清理草稿。
  ///
  /// 同一草稿重复提交时通过本地幂等标记跳过重复事件；投影层也按
  /// `sale_id` 去重，双重保证不重复计账。
  CommitSaleResult commitSale({
    required CartDraft draft,
    required String operatorId,
    required List<CheckoutPayment> payments,
    required String shiftId,
  }) {
    final operator = operatorId.trim();
    if (operator.isEmpty) {
      throw CheckoutException('操作人不能为空');
    }
    final shift = shiftId.trim();
    if (shift.isEmpty) {
      throw CheckoutException('当前没有打开的班次，请先开班');
    }
    if (draft.lines.isEmpty) {
      throw CheckoutException('购物车为空，无法结账');
    }
    for (final line in draft.lines) {
      if (line.qty <= 0) {
        throw CheckoutException('商品「${line.name}」数量必须大于 0');
      }
      if (line.unitPrice.isNegative) {
        throw CheckoutException('商品「${line.name}」单价不能为负数');
      }
    }
    if (payments.isEmpty) {
      throw CheckoutException('请至少记录一种支付方式');
    }
    Money paid = Money.zero;
    for (final payment in payments) {
      if (payment.method.trim().isEmpty) {
        throw CheckoutException('支付方式不能为空');
      }
      if (payment.amount.cents <= 0) {
        throw CheckoutException('支付金额必须大于 0');
      }
      paid += payment.amount;
    }
    final total = draft.total;
    if (paid != total) {
      throw CheckoutException('支付金额合计与应收金额不一致');
    }

    final receipt = ReceiptDocument.fromDraft(
      draft: draft,
      storeId: _storeId,
      operatorId: operator,
      payments: payments,
      createdAt: _clock(),
    );

    final fingerprint = _draftFingerprint(
      draft: draft,
      operatorId: operator,
      payments: payments,
      shiftId: shift,
    );
    final existingEventId = _localStore.committedEventId(draft.saleId);
    if (existingEventId != null) {
      final String? existingFingerprint = _localStore.committedFingerprint(
        draft.saleId,
      );
      if (existingFingerprint != null && existingFingerprint == fingerprint) {
        _localStore.delete(draft.draftId);
        return CommitSaleResult(
          saleId: draft.saleId,
          eventId: existingEventId,
          duplicate: true,
          receipt: receipt,
        );
      }
      throw CheckoutException('该收银单已提交，草稿内容与已提交收据不一致，请重新开单');
    }

    final now = _clock();
    final payload = <String, Object?>{
      'sale_id': draft.saleId,
      'lines': <Object?>[
        for (final line in draft.lines)
          <String, Object?>{
            'line_id': line.lineId ?? newEventId(),
            'product_id': line.productId,
            if (line.stockUnitId.isNotEmpty) 'stock_unit_id': line.stockUnitId,
            'sku': line.sku,
            'name': line.name,
            'qty': line.qty,
            'unit_price': line.unitPrice.toYuan(),
            'unit_price_cents': line.unitPrice.cents,
            'discount': line.discount.toYuan(),
            'discount_cents': line.discount.cents,
            if (line.priceOverridden)
              'price_override': <String, Object?>{
                'original_price': line.originalPrice!.toYuan(),
                'original_price_cents': line.originalPrice!.cents,
                'authorized_by': line.priceOverriddenBy,
              },
          },
      ],
      'payments': <Object?>[
        for (final payment in payments)
          <String, Object?>{
            'method': payment.method,
            'amount': payment.amount.toYuan(),
            'amount_cents': payment.amount.cents,
          },
      ],
      'total': total.toYuan(),
      'total_cents': total.cents,
      'operator_id': operator,
      'shift_id': shift,
    };

    late LedgerEvent event;
    final database = _eventStore.database;
    _withSqliteBusyRetry(() {
      database.execute('BEGIN IMMEDIATE');
      try {
        final Map<String, num> requiredByStockUnit = <String, num>{};
        for (final line in draft.lines) {
          requiredByStockUnit[line.stockUnitId] =
              (requiredByStockUnit[line.stockUnitId] ?? 0) + line.qty;
        }
        for (final entry in requiredByStockUnit.entries) {
          final num available = _productRepository.stockForStockUnit(entry.key);
          if (available < entry.value) {
            throw CheckoutException(
              '库存不足：当前库存 $available，本单 ${entry.value}，请先拆箱',
            );
          }
        }
        event = _eventStore.appendNew(
          storeId: _storeId,
          deviceId: _deviceId,
          type: LedgerEventType.saleCommitted.wireName,
          payload: payload,
          now: now,
        );
        for (final line in draft.lines) {
          _eventStore.appendNew(
            storeId: _storeId,
            deviceId: _deviceId,
            type: LedgerEventType.stockMoved.wireName,
            payload: <String, Object?>{
              'movement_id': newEventId(),
              'stock_unit_id': line.stockUnitId,
              'direction': 'out',
              'qty': line.qty,
              'delta': -line.qty,
              'reason': '销售出库',
              'reference': draft.saleId,
              'operator_id': operator,
            },
            now: now,
          );
        }
        _localStore.markCommitted(
          saleId: draft.saleId,
          eventId: event.eventId,
          committedAt: now,
          fingerprint: fingerprint,
        );
        _localStore.delete(draft.draftId);
        database.execute('COMMIT');
      } catch (_) {
        database.execute('ROLLBACK');
        rethrow;
      }
    });

    return CommitSaleResult(
      saleId: draft.saleId,
      eventId: event.eventId,
      duplicate: false,
      receipt: receipt,
    );
  }

  /// 草稿内容稳定指纹：行标识（缺失时用草稿内位置）、商品、数量、单价、
  /// 折扣排序后 JSON，再加总额、支付方式/金额、操作人与班次。
  /// 用于识别「已提交后又编辑」的草稿。
  static String _draftFingerprint({
    required CartDraft draft,
    required String operatorId,
    required List<CheckoutPayment> payments,
    required String shiftId,
  }) {
    final List<String> lines = <String>[
      for (var index = 0; index < draft.lines.length; index++)
        jsonEncode(<String, Object?>{
          'line_id': draft.lines[index].lineId ?? '${draft.draftId}:$index',
          'product_id': draft.lines[index].productId,
          'qty': draft.lines[index].qty,
          'unit_price': draft.lines[index].unitPrice.toYuan(),
          'discount': draft.lines[index].discount.toYuan(),
        }),
    ]..sort();
    return jsonEncode(<String, Object?>{
      'version': 2,
      'lines': lines,
      'total': draft.total.toYuan(),
      'operator_id': operatorId.trim(),
      'shift_id': shiftId.trim(),
      'payments': <Object?>[
        for (final payment in payments)
          <String, Object?>{
            'method': payment.method,
            'amount': payment.amount.toYuan(),
          },
      ],
    });
  }
}
