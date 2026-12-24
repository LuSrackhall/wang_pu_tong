import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

var _seq = 0;

LedgerEvent _event(String type, Map<String, Object?> payload) {
  _seq++;
  return LedgerEvent.create(
    storeId: 'store-1',
    deviceId: 'device-a',
    seq: _seq,
    type: type,
    payload: payload,
    hlc: Hlc(physical: _seq, logical: 0, deviceId: 'device-a'),
    occurredAt: DateTime.utc(2026, 3, 1).add(Duration(seconds: _seq)),
  );
}

Map<String, Object?> _created({
  String stockUnitId = 'su-1',
  String productId = 'p-1',
  String name = '测试商品',
  String category = '测试分类',
  String barcode = '6901234567890',
  String unit = '瓶',
  int priceCents = 350,
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'product_id': productId,
  'name': name,
  'category': category,
  'barcode': barcode,
  'unit': unit,
  'price_cents': priceCents,
  'operator_id': 'op-1',
};

Map<String, Object?> _purchase({
  String purchaseId = 'purchase-1',
  List<Map<String, Object?>> lines = const <Map<String, Object?>>[
    <String, Object?>{'stock_unit_id': 'su-1', 'qty': 12},
  ],
  int? totalPaidCents = 12345,
  String note = '进货单',
}) => <String, Object?>{
  'purchase_id': purchaseId,
  'lines': <Object?>[for (final line in lines) line],
  'total_paid_cents': totalPaidCents,
  'note': note,
  'operator_id': 'op-1',
  'authorized_by': 'mgr-1',
};

void main() {
  group('PurchaseProjection 进货单与成本核算', () {
    test('purchase.received 记录 PurchaseRecord 并让每行库存单位 +qty', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created(stockUnitId: 'su-1')),
        _event('stock.unit.created', _created(stockUnitId: 'su-2', unit: '箱')),
        _event(
          'purchase.received',
          _purchase(
            lines: <Map<String, Object?>>[
              <String, Object?>{'stock_unit_id': 'su-1', 'qty': 12},
              <String, Object?>{'stock_unit_id': 'su-2', 'qty': 3},
            ],
          ),
        ),
      ]);

      final record = projection.purchases.purchase('purchase-1');
      expect(record, isNotNull);
      expect(record!.purchaseId, 'purchase-1');
      expect(record.totalPaidCents, 12345);
      expect(record.note, '进货单');
      expect(record.operatorId, 'op-1');
      expect(record.authorizedBy, 'mgr-1');
      expect(record.lines, hasLength(2));
      expect(record.lines.first.stockUnitId, 'su-1');
      expect(record.lines.first.qty, 12);
      expect(projection.purchases.allPurchases, hasLength(1));
      expect(projection.purchases.totalPaidCents, 12345);
      expect(projection.inventory.stockFor('su-1'), 12);
      expect(projection.inventory.stockFor('su-2'), 3);
    });

    test('total_paid_cents 可选：缺省为 null', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created()),
        _event('purchase.received', <String, Object?>{
          'purchase_id': 'purchase-1',
          'lines': <Object?>[
            <String, Object?>{'stock_unit_id': 'su-1', 'qty': 5},
          ],
          'note': '',
          'operator_id': 'op-1',
          'authorized_by': 'mgr-1',
        }),
      ]);
      expect(
        projection.purchases.purchase('purchase-1')!.totalPaidCents,
        isNull,
      );
      expect(projection.inventory.stockFor('su-1'), 5);
    });

    test('purchase.received 不含任何单价格 / 成本字段', () {
      final fields = EventSchemaRegistry.schemaFor(
        LedgerEventType.purchaseReceived,
      ).fields.keys.toSet();
      expect(
        fields,
        containsAll(<String>['purchase_id', 'lines', 'total_paid_cents']),
      );
      expect(
        fields.any(
          (String field) =>
              field.contains('price') && field != 'total_paid_cents',
        ),
        isFalse,
      );
      expect(fields.any((String field) => field.contains('cost')), isFalse);
    });

    test('store.settings_updated 的 cost_accounting_enabled 默认 false，可切换', () {
      final empty = LedgerProjection.rebuild(const <LedgerEvent>[]);
      expect(empty.settings.costAccountingEnabled, isFalse);

      final enabled = LedgerProjection.rebuild(<LedgerEvent>[
        _event('store.settings_updated', <String, Object?>{
          'key': 'cost_accounting_enabled',
          'value': true,
          'operator_id': 'op-1',
        }),
      ]);
      expect(enabled.settings.costAccountingEnabled, isTrue);

      final disabled = LedgerProjection.rebuild(<LedgerEvent>[
        _event('store.settings_updated', <String, Object?>{
          'key': 'cost_accounting_enabled',
          'value': true,
          'operator_id': 'op-1',
        }),
        _event('store.settings_updated', <String, Object?>{
          'key': 'cost_accounting_enabled',
          'value': false,
          'operator_id': 'op-1',
        }),
      ]);
      expect(disabled.settings.costAccountingEnabled, isFalse);
    });

    test('store.settings_updated 同键按 HLC 决胜，晚到的低 HLC 事件不覆盖', () {
      final earlier = _event('store.settings_updated', <String, Object?>{
        'key': 'cost_accounting_enabled',
        'value': true,
        'operator_id': 'op-1',
      });
      final later = _event('store.settings_updated', <String, Object?>{
        'key': 'cost_accounting_enabled',
        'value': false,
        'operator_id': 'op-1',
      });

      final projection = LedgerProjection();
      projection.apply(later);
      projection.apply(earlier);
      expect(projection.settings.costAccountingEnabled, isFalse);

      final restored = LedgerProjection.fromSnapshot(projection.snapshot());
      restored.apply(earlier);
      expect(restored.settings.costAccountingEnabled, isFalse);
    });

    test('snapshot 往返保留 purchases 与 settings', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event('stock.unit.created', _created()),
        _event('purchase.received', _purchase()),
        _event('store.settings_updated', <String, Object?>{
          'key': 'cost_accounting_enabled',
          'value': true,
          'operator_id': 'op-1',
        }),
      ]);
      final restored = LedgerProjection.fromSnapshot(projection.snapshot());
      expect(restored.purchases.purchase('purchase-1')!.totalPaidCents, 12345);
      expect(restored.purchases.allPurchases, hasLength(1));
      expect(restored.settings.costAccountingEnabled, isTrue);
      expect(restored.inventory.stockFor('su-1'), 12);
    });

    test('purchase.received line qty <= 0 被拒绝', () {
      expect(
        () => LedgerProjection.rebuild(<LedgerEvent>[
          _event('stock.unit.created', _created()),
          _event(
            'purchase.received',
            _purchase(
              lines: <Map<String, Object?>>[
                <String, Object?>{'stock_unit_id': 'su-1', 'qty': 0},
              ],
            ),
          ),
        ]),
        throwsFormatException,
      );
    });
  });
}
