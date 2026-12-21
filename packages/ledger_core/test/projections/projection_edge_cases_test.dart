import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

final DateTime _base = DateTime.utc(2026, 3, 1, 8);

var _counter = 0;

String _nextId() {
  _counter++;
  return '01930000-0000-7000-8000-${_counter.toRadixString(16).padLeft(12, '0')}';
}

LedgerEvent _event({
  required String type,
  required Map<String, Object?> payload,
  int seq = 1,
  String deviceId = 'device-a',
  DateTime? at,
  Hlc? hlc,
}) {
  final occurredAt = at ?? _base.add(Duration(seconds: seq));
  return LedgerEvent.create(
    eventId: _nextId(),
    storeId: 'store-1',
    deviceId: deviceId,
    seq: seq,
    type: type,
    payload: payload,
    hlc:
        hlc ??
        Hlc(
          physical: occurredAt.millisecondsSinceEpoch,
          logical: 0,
          deviceId: deviceId,
        ),
    occurredAt: occurredAt,
    receivedAt: occurredAt,
  );
}

/// 绕过 schema 校验构造畸形 payload 的测试事件，用于覆盖投影容错分支。
final class _FakeEvent extends DomainEvent {
  _FakeEvent({
    required this.eventId,
    required this.type,
    required this.payload,
    this.deviceId = 'fake-device',
    this.seq = 1,
    DateTime? at,
  }) : occurredAt = at ?? _base,
       receivedAt = at ?? _base,
       hlc = Hlc(
         physical: (at ?? _base).millisecondsSinceEpoch,
         logical: seq,
         deviceId: deviceId,
       );

  @override
  final String eventId;
  @override
  final String storeId = 'store-1';
  @override
  final String deviceId;
  @override
  final int seq;
  @override
  final String type;
  @override
  final int schemaVersion = 1;
  @override
  final Hlc hlc;
  @override
  final DateTime occurredAt;
  @override
  final DateTime receivedAt;
  @override
  final Map<String, Object?> payload;
}

Map<String, Object?> _productPayload(String productId, {num price = 10}) =>
    <String, Object?>{
      'product_id': productId,
      'sku': 'SKU-$productId',
      'name': '测试商品',
      'category': '食品',
      'unit': '个',
      'initial_price': price,
    };

Map<String, Object?> _stockPayload(
  String movementId,
  String productId,
  String direction,
  num qty,
) => <String, Object?>{
  'movement_id': movementId,
  'stock_unit_id': productId,
  'direction': direction,
  'qty': qty,
  'reason': 'test',
  'reference': 'ref-$movementId',
};

Map<String, Object?> _salePayload(String saleId, {num total = 10}) =>
    <String, Object?>{
      'sale_id': saleId,
      'lines': <Object?>[
        <String, Object?>{
          'product_id': 'p1',
          'sku': 'SKU-p1',
          'name': '商品',
          'qty': 1,
          'unit_price': total,
          'discount': 0,
        },
      ],
      'payments': <Object?>[
        <String, Object?>{'method': 'cash', 'amount': total},
      ],
      'total': total,
      'operator_id': 'op-1',
      'shift_id': 'shift-1',
    };

void main() {
  group('快照往返覆盖全部投影记录', () {
    test('四类投影 JSON 往返后内容哈希与读取接口一致', () {
      final projection = LedgerProjection.rebuild(
        <LedgerEvent>[
          _event(
            type: 'product.created',
            payload: _productPayload('p1', price: 10),
            seq: 1,
          ),
          _event(
            type: 'product.updated',
            payload: <String, Object?>{
              'product_id': 'p1',
              'changed_fields': <Object?>['name'],
              'old_values': <String, Object?>{'name': '测试商品'},
              'new_values': <String, Object?>{'name': '新名称'},
            },
            seq: 2,
          ),
          _event(
            type: 'price.changed',
            payload: <String, Object?>{
              'product_id': 'p1',
              'old_price': 10,
              'new_price': 12,
              'effective_at': '2026-03-01T09:00:00Z',
              'operator_id': 'op-1',
            },
            seq: 3,
          ),
          _event(
            type: 'stock.moved',
            payload: _stockPayload('m1', 'p1', 'in', 5),
            seq: 4,
          ),
          _event(
            type: 'stock.moved',
            payload: _stockPayload('m2', 'p1', 'out', 2),
            seq: 5,
          ),
          _event(
            type: 'stock.moved',
            payload: _stockPayload('m3', 'p1', 'adjust', 9),
            seq: 6,
          ),
          _event(
            type: 'shift.opened',
            payload: <String, Object?>{
              'shift_id': 'shift-1',
              'operator_id': 'op-1',
              'opening_cash': 200,
            },
            seq: 7,
          ),
          _event(
            type: 'sale.committed',
            payload: _salePayload('sale-1', total: 30),
            seq: 8,
          ),
          _event(
            type: 'return.committed',
            payload: <String, Object?>{
              'return_id': 'return-1',
              'original_sale_id': 'sale-1',
              'lines': <Object?>[
                <String, Object?>{
                  'product_id': 'p1',
                  'sku': 'SKU-p1',
                  'name': '商品',
                  'qty': 1,
                  'unit_price': 5,
                  'discount': 0,
                },
              ],
              'refund_method': 'cash',
              'operator_id': 'op-1',
            },
            seq: 9,
          ),
          _event(
            type: 'sale.voided',
            payload: <String, Object?>{
              'sale_id': 'sale-1',
              'reason': '测试',
              'operator_id': 'op-1',
            },
            seq: 10,
          ),
          _event(
            type: 'shift.closed',
            payload: <String, Object?>{
              'shift_id': 'shift-1',
              'closing_cash': 225,
              'expected_cash': 225,
              'variance': 0,
            },
            seq: 11,
          ),
        ],
        initialStock: <String, num>{'p1': 100},
      );

      expect(projection.products.products, hasLength(1));
      expect(projection.products.allPriceChanges, hasLength(1));
      expect(projection.products.allProductUpdates, hasLength(1));
      expect(projection.inventory.initialStock, <String, num>{'p1': 100});
      expect(projection.inventory.allMovements, hasLength(3));
      expect(projection.sales.sales, hasLength(1));
      expect(projection.sales.returns, hasLength(1));
      expect(projection.sales.voids, hasLength(1));
      expect(projection.sales.sale('sale-1')!.netTotal, Money.fromYuan(0));
      expect(projection.sales.returnById('return-1'), isNotNull);
      expect(projection.sales.summary.isEmpty, isFalse);
      expect(projection.sales.netSales, Money.fromYuan(-5));
      expect(projection.sales.paymentTotals['cash'], Money.fromYuan(-5));
      expect(projection.shifts.shifts, hasLength(1));
      expect(projection.shifts.openShifts, isEmpty);

      final sale = projection.sales.sale('sale-1')!;
      expect(sale.voidReason, '测试');
      expect(sale.voidOperatorId, 'op-1');
      expect(sale.voidEventId, isNotEmpty);
      expect(sale.voidedAt, isNotNull);

      final shift = projection.shifts.shift('shift-1')!;
      expect(shift.operatorId, 'op-1');
      expect(shift.openingCash, Money.fromYuan(200));
      expect(shift.openedAt, isNotNull);
      expect(shift.openedEventId, isNotEmpty);
      expect(shift.openedHlc, isNotNull);
      expect(shift.closedAt, isNotNull);
      expect(shift.reportedExpectedCash, Money.fromYuan(225));
      expect(shift.reportedVariance, Money.fromYuan(0));

      final snapshot = projection.snapshot();
      expect(snapshot.watermark, isNotNull);
      expect(snapshot.vector, isNotEmpty);
      expect(snapshot.appliedEventCount, 11);

      final restored = LedgerProjection.fromSnapshot(
        LedgerProjectionSnapshot.fromJson(snapshot.toJson()),
      );
      expect(restored.snapshot().contentHash, snapshot.contentHash);
      expect(restored.inventory.stockFor('p1'), 9);
      expect(restored.products.product('p1')!.name, '新名称');
      expect(
        restored.shifts.shift('shift-1')!.closingCash,
        Money.fromYuan(225),
      );
    });
  });

  group('LWW 与重复事件边界', () {
    test('商品字段与价格只接受更新的 HLC，创建元数据不被覆盖', () {
      final products = ProductProjection();
      final created = _event(
        type: 'product.created',
        payload: _productPayload('p1', price: 10),
        seq: 1,
        at: _base.add(const Duration(minutes: 10)),
      );
      products.apply(created);

      final staleUpdate = _FakeEvent(
        eventId: _nextId(),
        type: 'product.updated',
        payload: <String, Object?>{
          'product_id': 'p1',
          'changed_fields': <Object?>['name'],
          'old_values': <String, Object?>{'name': '测试商品'},
          'new_values': <String, Object?>{'name': '旧名称'},
        },
        at: _base,
      );
      products.apply(staleUpdate);
      expect(products.product('p1')!.name, '测试商品');

      final freshUpdate = _event(
        type: 'product.updated',
        payload: <String, Object?>{
          'product_id': 'p1',
          'changed_fields': <Object?>['active'],
          'old_values': <String, Object?>{'active': true},
          'new_values': <String, Object?>{'active': false},
        },
        seq: 2,
        at: _base.add(const Duration(minutes: 20)),
      );
      products.apply(freshUpdate);
      expect(products.product('p1')!.active, isFalse);

      final stalePrice = _FakeEvent(
        eventId: _nextId(),
        type: 'price.changed',
        payload: <String, Object?>{
          'product_id': 'p1',
          'old_price': 10,
          'new_price': 99,
          'effective_at': '2026-03-01T08:00:00Z',
          'operator_id': 'op-1',
        },
        at: _base,
      );
      products.apply(stalePrice);
      expect(products.product('p1')!.currentPrice, Money.fromYuan(10));

      final duplicateCreation = _event(
        type: 'product.created',
        payload: _productPayload('p1', price: 30),
        seq: 3,
        at: _base.add(const Duration(minutes: 30)),
      );
      products.apply(duplicateCreation);
      expect(products.product('p1')!.createdEventId, created.eventId);
      expect(products.product('p1')!.hasCreation, isTrue);
      expect(products.product('p1')!.createdAt, created.occurredAt);
      expect(products.product('p1')!.priceVersion, isNotNull);
      expect(products.product('p1')!.lastHlc, isNotNull);
    });

    test('product.updated 支持多种 changed_fields 形状并忽略非法条目', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _event(type: 'product.created', payload: _productPayload('p1'), seq: 1),
        _event(
          type: 'product.updated',
          payload: <String, Object?>{
            'product_id': 'p1',
            'changed_fields': <Object?>[
              <String, Object?>{'name': '一件商品'},
              <String, Object?>{'field': 'category', 'value': '饮料'},
              <String, Object?>{'field': 'unit', 'new_value': '箱'},
              <String, Object?>{'field': 42, 'value': '忽略'},
              7,
            ],
            'old_values': <String, Object?>{'name': '测试商品'},
          },
          seq: 2,
        ),
      ]);

      final product = projection.products.product('p1')!;
      expect(product.name, '一件商品');
      expect(product.category, '饮料');
      expect(product.unit, '箱');
      expect(projection.products.updateHistory('p1'), hasLength(1));
    });

    test('班次重复开班与重复关班保持首次记录', () {
      final shifts = ShiftProjection();
      final opened = _event(
        type: 'shift.opened',
        payload: <String, Object?>{
          'shift_id': 'shift-1',
          'operator_id': 'op-1',
          'opening_cash': 100,
        },
        seq: 1,
        at: _base.add(const Duration(minutes: 10)),
      );
      shifts.apply(opened);
      shifts.apply(
        _event(
          type: 'shift.opened',
          payload: <String, Object?>{
            'shift_id': 'shift-1',
            'operator_id': 'op-2',
            'opening_cash': 999,
          },
          seq: 2,
          at: _base.add(const Duration(minutes: 20)),
        ),
      );
      expect(shifts.shift('shift-1')!.operatorId, 'op-1');
      expect(shifts.shift('shift-1')!.openingCash, Money.fromYuan(100));

      final closed = _event(
        type: 'shift.closed',
        payload: <String, Object?>{
          'shift_id': 'shift-1',
          'closing_cash': 110,
          'expected_cash': 110,
          'variance': 0,
        },
        seq: 3,
        at: _base.add(const Duration(minutes: 30)),
      );
      shifts.apply(closed);
      shifts.apply(
        _event(
          type: 'shift.closed',
          payload: <String, Object?>{
            'shift_id': 'shift-1',
            'closing_cash': 777,
            'expected_cash': 777,
            'variance': 7,
          },
          seq: 4,
          at: _base.add(const Duration(minutes: 40)),
        ),
      );
      expect(shifts.shift('shift-1')!.closingCash, Money.fromYuan(110));
      expect(shifts.shift('shift-1')!.closedEventId, closed.eventId);
    });

    test('销售、退货、冲正的同 ID 重复事件被忽略，冲正可先于收银到达', () {
      final sales = SalesProjection();
      final saleEvent = _event(
        type: 'sale.committed',
        payload: _salePayload('sale-1', total: 10),
        seq: 1,
        at: _base.add(const Duration(minutes: 20)),
      );
      sales.apply(saleEvent);
      sales.apply(
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-1', total: 999),
          seq: 2,
          at: _base.add(const Duration(minutes: 30)),
        ),
      );
      expect(sales.sale('sale-1')!.total, Money.fromYuan(10));

      sales.apply(
        _event(
          type: 'sale.voided',
          payload: <String, Object?>{
            'sale_id': 'sale-1',
            'reason': '重复',
            'operator_id': 'op-1',
          },
          seq: 3,
          at: _base.add(const Duration(minutes: 40)),
        ),
      );
      sales.apply(
        _event(
          type: 'sale.voided',
          payload: <String, Object?>{
            'sale_id': 'sale-1',
            'reason': '第二次',
            'operator_id': 'op-1',
          },
          seq: 4,
          at: _base.add(const Duration(minutes: 50)),
        ),
      );
      expect(sales.sale('sale-1')!.voidReason, '重复');

      final earlierVoid = SalesProjection();
      earlierVoid.apply(
        _event(
          type: 'sale.voided',
          payload: <String, Object?>{
            'sale_id': 'sale-2',
            'reason': '先到冲正',
            'operator_id': 'op-1',
          },
          seq: 1,
          at: _base.add(const Duration(minutes: 10)),
        ),
      );
      earlierVoid.apply(
        _event(
          type: 'sale.committed',
          payload: _salePayload('sale-2', total: 20),
          seq: 2,
          at: _base.add(const Duration(minutes: 20)),
        ),
      );
      expect(earlierVoid.sale('sale-2')!.voided, isTrue);
      expect(earlierVoid.voidsTotal, Money.fromYuan(20));

      sales.apply(
        _event(
          type: 'return.committed',
          payload: <String, Object?>{
            'return_id': 'return-1',
            'original_sale_id': 'sale-1',
            'lines': <Object?>[
              <String, Object?>{
                'product_id': 'p1',
                'sku': 'SKU-p1',
                'name': '商品',
                'qty': 1,
                'unit_price': 2,
                'discount': 0,
              },
            ],
            'refund_method': 'cash',
            'operator_id': 'op-1',
          },
          seq: 5,
          at: _base.add(const Duration(minutes: 60)),
        ),
      );
      sales.apply(
        _event(
          type: 'return.committed',
          payload: <String, Object?>{
            'return_id': 'return-1',
            'original_sale_id': 'sale-1',
            'lines': <Object?>[
              <String, Object?>{
                'product_id': 'p1',
                'sku': 'SKU-p1',
                'name': '商品',
                'qty': 1,
                'unit_price': 500,
                'discount': 0,
              },
            ],
            'refund_method': 'cash',
            'operator_id': 'op-1',
          },
          seq: 6,
          at: _base.add(const Duration(minutes: 70)),
        ),
      );
      expect(sales.returnsTotal, Money.fromYuan(2));
    });
  });

  group('投影容错与异常分支', () {
    test('库存投影 fromJson 忽略畸形字段与记录', () {
      final empty = InventoryProjection.fromJson(<String, Object?>{
        'initial_stock': 'bad',
        'movements': 'bad',
      });
      expect(empty.stockLevels, isEmpty);

      final mixed = InventoryProjection.fromJson(<String, Object?>{
        'initial_stock': <String, Object?>{'p1': 5, 'bad': 'x'},
        'movements': <Object?>[
          42,
          <String, Object?>{
            'movement_id': 'm1',
            'stock_unit_id': 'p1',
            'direction': 'in',
            'qty': 2,
            'delta': 2,
            'reason': 'test',
            'reference': 'ref',
            'event_id': _nextId(),
            'hlc': Hlc(physical: 1, logical: 0, deviceId: 'device-a').toJson(),
            'occurred_at': '2026-03-01T08:00:00Z',
          },
        ],
      });
      expect(mixed.stockFor('p1'), 7);
    });

    test('库存投影拒绝未知方向并校验 payload 类型', () {
      final inventory = InventoryProjection();
      expect(
        () => inventory.apply(
          _FakeEvent(
            eventId: _nextId(),
            type: 'stock.moved',
            payload: _stockPayload('m1', 'p1', 'sideways', 1),
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => inventory.apply(
          _FakeEvent(
            eventId: _nextId(),
            type: 'stock.moved',
            payload: <String, Object?>{
              'movement_id': 1,
              'stock_unit_id': 'p1',
              'direction': 'in',
              'qty': 1,
              'reason': 'test',
              'reference': 'ref',
            },
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => inventory.apply(
          _FakeEvent(
            eventId: _nextId(),
            type: 'stock.moved',
            payload: <String, Object?>{
              'movement_id': 'm1',
              'stock_unit_id': 'p1',
              'direction': 'in',
              'qty': 'many',
              'reason': 'test',
              'reference': 'ref',
            },
          ),
        ),
        throwsFormatException,
      );
    });

    test('商品投影 fromJson 忽略畸形集合', () {
      final projection = ProductProjection();
      projection.apply(
        _event(type: 'product.created', payload: _productPayload('p1'), seq: 1),
      );
      final state = projection.toJson();
      state['products'] = 'bad';
      state['price_history'] = 'bad';
      state['product_updates'] = <Object?>[42];
      final restored = ProductProjection.fromJson(state);
      expect(restored.products, isEmpty);

      final withRecords = ProductProjection.fromJson(<String, Object?>{
        'products': <Object?>[42],
        'price_history': <Object?>[42],
        'product_updates': <Object?>[42],
      });
      expect(withRecords.products, isEmpty);
    });

    test('商品投影 payload 类型错误抛出 FormatException', () {
      final products = ProductProjection();
      expect(
        () => products.apply(
          _FakeEvent(
            eventId: _nextId(),
            type: 'product.updated',
            payload: <String, Object?>{
              'product_id': 'p1',
              'changed_fields': 'bad',
              'old_values': <String, Object?>{},
            },
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => products.apply(
          _FakeEvent(
            eventId: _nextId(),
            type: 'product.updated',
            payload: <String, Object?>{
              'product_id': 'p1',
              'changed_fields': <Object?>[],
              'old_values': 'bad',
            },
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => products.apply(
          _FakeEvent(
            eventId: _nextId(),
            type: 'product.created',
            payload: <String, Object?>{
              'product_id': 'p1',
              'sku': 1,
              'name': 'x',
              'category': 'x',
              'unit': 'x',
              'initial_price': 1,
            },
          ),
        ),
        throwsFormatException,
      );
    });

    test('销售投影 fromJson 忽略畸形集合，payload 类型错误抛出', () {
      final empty = SalesProjection.fromJson(<String, Object?>{
        'sales': 'bad',
        'returns': 'bad',
        'voids': <Object?>[42],
      });
      expect(empty.sales, isEmpty);

      final sales = SalesProjection();
      expect(
        () => sales.apply(
          _FakeEvent(
            eventId: _nextId(),
            type: 'sale.committed',
            payload: <String, Object?>{
              'sale_id': 'sale-1',
              'lines': <Object?>[42],
              'payments': <Object?>[],
              'total': 1,
              'operator_id': 'op-1',
              'shift_id': 'shift-1',
            },
          ),
        ),
        throwsFormatException,
      );
    });

    test('班次投影 fromJson 忽略畸形集合', () {
      expect(
        ShiftProjection.fromJson(<String, Object?>{'shifts': 'bad'}).shifts,
        isEmpty,
      );
      expect(
        ShiftProjection.fromJson(<String, Object?>{
          'shifts': <Object?>[42],
        }).shifts,
        isEmpty,
      );
    });

    test('投影快照 fromJson 校验 schema 与 state', () {
      expect(
        () => LedgerProjectionSnapshot.fromJson(<String, Object?>{}),
        throwsFormatException,
      );
      expect(
        () => LedgerProjectionSnapshot.fromJson(<String, Object?>{
          'schema_version': 99,
          'state': <String, Object?>{},
        }),
        throwsFormatException,
      );
      expect(
        () => LedgerProjectionSnapshot.fromJson(<String, Object?>{
          'schema_version': LedgerProjectionSnapshot.currentSchemaVersion,
          'state': 'bad',
        }),
        throwsFormatException,
      );
      final snapshot = LedgerProjectionSnapshot.fromJson(<String, Object?>{
        'schema_version': LedgerProjectionSnapshot.currentSchemaVersion,
        'watermark': null,
        'vector': <String, Object?>{'device-a': 2},
        'applied_event_count': 2,
        'state': <String, Object?>{},
      });
      expect(snapshot.watermark, isNull);
      expect(snapshot.vector, <String, int>{'device-a': 2});
      expect(snapshot.appliedEventCount, 2);
    });

    test('LedgerProjection 版本向量跳过、重复 ID 与未知班次', () {
      final projection = LedgerProjection();
      expect(projection.watermark, isNull);
      expect(projection.versionVector, isEmpty);
      expect(projection.hasApplied('missing'), isFalse);
      expect(projection.shiftReport('missing'), isNull);

      final first = _event(
        type: 'product.created',
        payload: _productPayload('p1'),
        seq: 1,
        at: _base.add(const Duration(minutes: 10)),
      );
      projection.apply(first);
      expect(projection.hasApplied(first.eventId), isTrue);
      expect(projection.appliedEventCount, 1);

      // 低 HLC 但 seq 未被版本向量覆盖的晚到事件应被应用，不再按水位丢弃。
      final belowWatermark = _event(
        type: 'stock.moved',
        payload: _stockPayload('m1', 'p1', 'in', 1),
        seq: 2,
        at: _base,
      );
      projection.apply(belowWatermark);
      expect(projection.hasApplied(belowWatermark.eventId), isTrue);
      expect(projection.appliedEventCount, 2);

      // 不同eventId的补拉事件即使 seq 已被更高水位覆盖也应应用；
      // 只有快照基线向量覆盖的 seq 才直接跳过。
      final coveredSeq = _event(
        type: 'stock.moved',
        payload: _stockPayload('m-covered', 'p1', 'in', 9),
        seq: 2,
        at: _base.add(const Duration(minutes: 15)),
      );
      projection.apply(coveredSeq);
      expect(projection.hasApplied(coveredSeq.eventId), isTrue);
      expect(projection.appliedEventCount, 3);

      projection.apply(first.copyWithReceivedAt(_base));
      expect(projection.appliedEventCount, 3);

      final duplicateId = _event(
        type: 'stock.moved',
        payload: _stockPayload('m2', 'p1', 'in', 2),
        seq: 3,
        at: _base.add(const Duration(minutes: 20)),
      );
      projection.apply(duplicateId);
      projection.apply(
        LedgerEvent.create(
          eventId: duplicateId.eventId,
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: 4,
          type: 'stock.moved',
          payload: _stockPayload('m3', 'p1', 'in', 3),
          hlc: Hlc(
            physical: _base
                .add(const Duration(minutes: 30))
                .millisecondsSinceEpoch,
            logical: 0,
            deviceId: 'device-a',
          ),
          occurredAt: _base.add(const Duration(minutes: 30)),
          receivedAt: _base.add(const Duration(minutes: 30)),
        ),
      );
      expect(projection.appliedEventCount, 4);
    });
  });
}
