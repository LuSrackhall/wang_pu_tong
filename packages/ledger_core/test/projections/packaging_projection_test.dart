// ignore_for_file: use_null_aware_elements
import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

final DateTime _base = DateTime.utc(2026, 5, 1, 9);

var _counter = 0;

String _nextId() {
  _counter++;
  return '01930000-0000-7000-8000-${_counter.toRadixString(16).padLeft(12, '0')}';
}

LedgerEvent _ev(
  String type,
  Map<String, Object?> payload,
  int seq, {
  String deviceId = 'device-a',
  Hlc? hlc,
  DateTime? at,
}) {
  final when = at ?? _base.add(Duration(seconds: seq));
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
          physical: when.millisecondsSinceEpoch,
          logical: 0,
          deviceId: deviceId,
        ),
    occurredAt: when,
    receivedAt: when,
  );
}

Map<String, Object?> _productPayload(String productId, {String unit = '个'}) =>
    <String, Object?>{
      'product_id': productId,
      'sku': 'SKU-$productId',
      'name': '测试货品',
      'category': '食品',
      'unit': unit,
      'initial_price': 10,
    };

Map<String, Object?> _formPayload(
  String formId,
  String productId,
  String name, {
  num price = 1,
  bool? active,
}) => <String, Object?>{
  'form_id': formId,
  'product_id': productId,
  'name': name,
  'initial_price': price,
  if (active != null) 'active': active,
};

Map<String, Object?> _edgePayload(
  String edgeId,
  String parentFormId,
  String childFormId,
  int qty,
) => <String, Object?>{
  'edge_id': edgeId,
  'parent_form_id': parentFormId,
  'child_form_id': childFormId,
  'qty': qty,
};

Map<String, Object?> _bindingPayload(
  String bindingId,
  String barcode,
  String formId,
) => <String, Object?>{
  'binding_id': bindingId,
  'barcode': barcode,
  'form_id': formId,
};

Map<String, Object?> _stockPayload(
  String movementId,
  String productId,
  String direction,
  num qty, {
  num? delta,
  String? formId,
  String? formName,
  List<String>? formPath,
  int? leafQtySnapshot,
  num? leafQty,
}) => <String, Object?>{
  'movement_id': movementId,
  'product_id': productId,
  'direction': direction,
  'qty': qty,
  if (delta != null) 'delta': delta,
  'reason': 'test',
  'reference': 'ref-$movementId',
  if (formId != null) 'form_id': formId,
  if (formName != null) 'form_name_snapshot': formName,
  if (formPath != null) 'form_path_snapshot': formPath,
  if (leafQtySnapshot != null) 'leaf_qty_snapshot': leafQtySnapshot,
  if (leafQty != null) 'leaf_qty': leafQty,
};

Map<String, Object?> _saleLine({
  required String productId,
  required String name,
  required num qty,
  required num unitPrice,
  String? formId,
  String? formName,
  List<String>? formPath,
  int? leafQtySnapshot,
  num? leafQty,
}) => <String, Object?>{
  'line_id': 'line-${formId ?? productId}',
  'product_id': productId,
  'sku': 'SKU-$productId',
  'name': name,
  'qty': qty,
  'unit_price': unitPrice,
  'discount': 0,
  if (formId != null) 'form_id': formId,
  if (formName != null) 'form_name_snapshot': formName,
  if (formPath != null) 'form_path_snapshot': formPath,
  if (leafQtySnapshot != null) 'leaf_qty_snapshot': leafQtySnapshot,
  if (leafQty != null) 'leaf_qty': leafQty,
};

Map<String, Object?> _salePayload(String saleId, List<Object?> lines) =>
    <String, Object?>{
      'sale_id': saleId,
      'lines': lines,
      'payments': <Object?>[
        <String, Object?>{'method': 'cash', 'amount': 1},
      ],
      'total': 1,
      'operator_id': 'op-1',
      'shift_id': 'shift-1',
    };

void main() {
  group('包装形态事件 schema', () {
    const newWireNames = <String>[
      'packaging.form.created',
      'packaging.form.updated',
      'packaging.form.deactivated',
      'packaging.edge.created',
      'packaging.edge.updated',
      'packaging.edge.removed',
      'barcode.binding.created',
      'barcode.binding.removed',
    ];

    test('8 个新事件类型均已注册且 schema 存在', () {
      for (final wireName in newWireNames) {
        final type = LedgerEventType.tryParse(wireName);
        expect(type, isNotNull, reason: wireName);
        expect(type!.schemaVersion, 1);
        expect(EventSchemaRegistry.schemas[type], isNotNull, reason: wireName);
      }
      expect(LedgerEventType.packagingFormCreated.category, 'packaging');
      expect(LedgerEventType.barcodeBindingCreated.category, 'barcode');
      expect(LedgerEventType.barcodeBindingRemoved.category, 'barcode');
    });

    test('新事件必填缺失或类型错误时抛 FormatException', () {
      expect(
        () => EventSchemaRegistry.validatePayload(
          LedgerEventType.packagingFormCreated,
          <String, Object?>{
            'product_id': 'p1',
            'name': '盒',
            'initial_price': 1,
          },
        ),
        throwsFormatException,
      );
      expect(
        () => EventSchemaRegistry.validatePayload(
          LedgerEventType.packagingEdgeCreated,
          <String, Object?>{
            'edge_id': 'e1',
            'parent_form_id': 'f1',
            'child_form_id': 'f2',
            'qty': '10',
          },
        ),
        throwsFormatException,
      );
      expect(
        () => EventSchemaRegistry.validatePayload(
          LedgerEventType.barcodeBindingCreated,
          <String, Object?>{'binding_id': 'b1', 'barcode': '123'},
        ),
        throwsFormatException,
      );
    });

    test('sale/return line 与 stock.moved 的新快照字段可选，旧事件仍通过', () {
      final oldSale = _salePayload('sale-old', <Object?>[
        _saleLine(productId: 'p1', name: '旧商品', qty: 1, unitPrice: 1),
      ]);
      expect(
        () => EventSchemaRegistry.validatePayload(
          LedgerEventType.saleCommitted,
          oldSale,
        ),
        returnsNormally,
      );

      final newSale = _salePayload('sale-new', <Object?>[
        _saleLine(
          productId: 'p1',
          name: '商品',
          qty: 1,
          unitPrice: 1,
          formId: 'f1',
          formName: '条',
          formPath: <String>['条', '盒', '支'],
          leafQtySnapshot: 200,
          leafQty: 200,
        ),
      ]);
      expect(
        () => EventSchemaRegistry.validatePayload(
          LedgerEventType.saleCommitted,
          newSale,
        ),
        returnsNormally,
      );

      final newStock = _stockPayload(
        'm1',
        'p1',
        'in',
        10,
        delta: 2000,
        formId: 'f1',
        formName: '条',
        formPath: <String>['条'],
        leafQtySnapshot: 200,
        leafQty: 2000,
      );
      expect(
        () => EventSchemaRegistry.validatePayload(
          LedgerEventType.stockMoved,
          newStock,
        ),
        returnsNormally,
      );

      final price = <String, Object?>{
        'product_id': 'p1',
        'old_price': 1,
        'new_price': 2,
        'effective_at': '2026-05-01T09:00:00Z',
        'operator_id': 'op-1',
        'form_id': 'f1',
      };
      expect(
        () => EventSchemaRegistry.validatePayload(
          LedgerEventType.priceChanged,
          price,
        ),
        returnsNormally,
      );
    });
  });

  group('包装形态投影实体', () {
    test('packaging.form.created 建立 PackagingFormRecord', () {
      final projection = ProductProjection();
      projection.apply(_ev('product.created', _productPayload('p1'), 1));
      final created = _ev(
        'packaging.form.created',
        _formPayload('f1', 'p1', '条', price: 7),
        2,
      );
      projection.apply(created);

      final form = projection.form('f1')!;
      expect(form.formId, 'f1');
      expect(form.productId, 'p1');
      expect(form.name, '条');
      expect(form.active, isTrue);
      expect(form.priceCents, 700);
      expect(form.createdEventId, created.eventId);
      expect(projection.formsForProduct('p1').single.formId, 'f1');
      expect(projection.leafQtyOf('f1'), 1);
      expect(projection.pathOf('f1'), <String>['条']);
    });

    test('packaging.form.updated 是字段级 HLC LWW（旧 HLC 不覆盖新）', () {
      final projection = ProductProjection();
      projection.apply(
        _ev(
          'packaging.form.created',
          _formPayload('f1', 'p1', '盒'),
          1,
          hlc: Hlc(physical: 1000, logical: 0, deviceId: 'device-a'),
        ),
      );
      projection.apply(
        _ev(
          'packaging.form.updated',
          <String, Object?>{
            'form_id': 'f1',
            'changed_fields': <Object?>[
              <String, Object?>{'name': '箱'},
            ],
            'old_values': <String, Object?>{'name': '盒'},
          },
          2,
          hlc: Hlc(physical: 2000, logical: 0, deviceId: 'device-a'),
        ),
      );
      expect(projection.form('f1')!.name, '箱');

      projection.apply(
        _ev(
          'packaging.form.updated',
          <String, Object?>{
            'form_id': 'f1',
            'changed_fields': <Object?>[
              <String, Object?>{'name': '旧名'},
            ],
            'old_values': <String, Object?>{'name': '箱'},
          },
          3,
          hlc: Hlc(physical: 1500, logical: 0, deviceId: 'device-a'),
        ),
      );
      expect(projection.form('f1')!.name, '箱');

      projection.apply(
        _ev(
          'packaging.form.deactivated',
          <String, Object?>{'form_id': 'f1', 'reason': '停售'},
          4,
          hlc: Hlc(physical: 3000, logical: 0, deviceId: 'device-a'),
        ),
      );
      expect(projection.form('f1')!.active, isFalse);
    });

    test('两台设备并发创建不同 form_id 都保留（不是 list LWW）', () {
      final projection = ProductProjection();
      projection.apply(_ev('product.created', _productPayload('p1'), 1));
      projection.apply(
        _ev(
          'packaging.form.created',
          _formPayload('f-a', 'p1', '甲'),
          2,
          deviceId: 'device-a',
          hlc: Hlc(physical: 2000, logical: 0, deviceId: 'device-a'),
        ),
      );
      projection.apply(
        _ev(
          'packaging.form.created',
          _formPayload('f-b', 'p1', '乙'),
          2,
          deviceId: 'device-b',
          hlc: Hlc(physical: 2000, logical: 0, deviceId: 'device-b'),
        ),
      );
      expect(projection.formsForProduct('p1'), hasLength(2));
      expect(projection.form('f-a'), isNotNull);
      expect(projection.form('f-b'), isNotNull);
    });

    test('edge 与 binding 的字段级 LWW 与 removed tombstone', () {
      final projection = ProductProjection();
      projection.apply(
        _ev('packaging.form.created', _formPayload('a', 'p1', '箱'), 1),
      );
      projection.apply(
        _ev('packaging.form.created', _formPayload('b', 'p1', '瓶'), 2),
      );
      projection.apply(
        _ev('packaging.edge.created', _edgePayload('e1', 'a', 'b', 12), 3),
      );
      expect(projection.packagingEdges['e1']!.qty, 12);
      expect(projection.leafQtyOf('a'), 12);

      projection.apply(
        _ev(
          'packaging.edge.updated',
          <String, Object?>{
            'edge_id': 'e1',
            'changed_fields': <Object?>[
              <String, Object?>{'qty': 24},
            ],
            'old_values': <String, Object?>{'qty': 12},
          },
          4,
          hlc: Hlc(
            physical: _base.millisecondsSinceEpoch + 5000,
            logical: 0,
            deviceId: 'device-a',
          ),
        ),
      );
      expect(projection.packagingEdges['e1']!.qty, 24);
      projection.apply(
        _ev(
          'packaging.edge.updated',
          <String, Object?>{
            'edge_id': 'e1',
            'changed_fields': <Object?>[
              <String, Object?>{'qty': 5},
            ],
            'old_values': <String, Object?>{'qty': 24},
          },
          5,
          hlc: Hlc(
            physical: _base.millisecondsSinceEpoch + 4000,
            logical: 0,
            deviceId: 'device-a',
          ),
        ),
      );
      expect(projection.packagingEdges['e1']!.qty, 24);

      projection.apply(
        _ev('barcode.binding.created', _bindingPayload('b1', '690123', 'a'), 6),
      );
      expect(projection.barcodeCandidates('690123').single.bindingId, 'b1');
      projection.apply(
        _ev('barcode.binding.removed', <String, Object?>{
          'binding_id': 'b1',
        }, 7),
      );
      expect(projection.barcodeCandidates('690123'), isEmpty);

      projection.apply(
        _ev('packaging.edge.removed', <String, Object?>{'edge_id': 'e1'}, 8),
      );
      expect(projection.packagingEdges['e1']!.removed, isTrue);
    });
  });

  group('包装结构 integrity issue', () {
    test('packaging.edge.cycle 可查且 leafQtyOf 返回 null', () {
      final projection = ProductProjection();
      projection.apply(
        _ev('packaging.form.created', _formPayload('a', 'p1', '甲'), 1),
      );
      projection.apply(
        _ev('packaging.form.created', _formPayload('b', 'p1', '乙'), 2),
      );
      projection.apply(
        _ev('packaging.edge.created', _edgePayload('e1', 'a', 'b', 2), 3),
      );
      projection.apply(
        _ev('packaging.edge.created', _edgePayload('e2', 'b', 'a', 2), 4),
      );

      expect(
        projection.integrityIssuesForProduct('p1').map((issue) => issue.kind),
        contains('packaging.edge.cycle'),
      );
      expect(projection.leafQtyOf('a'), isNull);
    });

    test('multiple_parents / multiple_roots / invalid_qty 可查', () {
      final projection = ProductProjection();
      projection.apply(
        _ev('packaging.form.created', _formPayload('a', 'p1', '甲'), 1),
      );
      projection.apply(
        _ev('packaging.form.created', _formPayload('b', 'p1', '乙'), 2),
      );
      projection.apply(
        _ev('packaging.form.created', _formPayload('c', 'p1', '丙'), 3),
      );
      projection.apply(
        _ev('packaging.edge.created', _edgePayload('e1', 'a', 'c', 2), 4),
      );
      projection.apply(
        _ev('packaging.edge.created', _edgePayload('e2', 'b', 'c', 2), 5),
      );

      final kinds = projection
          .integrityIssuesForProduct('p1')
          .map((issue) => issue.kind)
          .toSet();
      expect(kinds, contains('packaging.edge.multiple_parents'));

      final roots = ProductProjection();
      roots.apply(
        _ev('packaging.form.created', _formPayload('x', 'p2', '甲'), 1),
      );
      roots.apply(
        _ev('packaging.form.created', _formPayload('y', 'p2', '乙'), 2),
      );
      expect(
        roots.integrityIssuesForProduct('p2').map((issue) => issue.kind),
        contains('packaging.edge.multiple_roots'),
      );

      final invalid = ProductProjection();
      invalid.apply(
        _ev('packaging.form.created', _formPayload('x', 'p3', '甲'), 1),
      );
      invalid.apply(
        _ev('packaging.form.created', _formPayload('y', 'p3', '乙'), 2),
      );
      invalid.apply(
        _ev('packaging.edge.created', _edgePayload('e1', 'x', 'y', 1), 3),
      );
      expect(
        invalid.integrityIssuesForProduct('p3').map((issue) => issue.kind),
        contains('packaging.edge.invalid_qty'),
      );
    });

    test('barcode.conflict 显式暴露且 barcodeCandidates 全列候选', () {
      final projection = ProductProjection();
      projection.apply(
        _ev('packaging.form.created', _formPayload('a', 'p1', '盒'), 1),
      );
      projection.apply(
        _ev('packaging.form.created', _formPayload('b', 'p1', '条'), 2),
      );
      projection.apply(
        _ev('barcode.binding.created', _bindingPayload('b1', '690000', 'a'), 3),
      );
      projection.apply(
        _ev('barcode.binding.created', _bindingPayload('b2', '690000', 'b'), 4),
      );

      expect(
        projection.integrityIssuesForProduct('p1').map((issue) => issue.kind),
        contains('barcode.conflict'),
      );
      expect(projection.barcodeCandidates('690000'), hasLength(2));
    });

    test('endpoint_missing / self_loop / cross_product 可查', () {
      final missing = ProductProjection();
      missing.apply(
        _ev('packaging.form.created', _formPayload('a', 'p1', '甲'), 1),
      );
      missing.apply(
        _ev('packaging.edge.created', _edgePayload('e1', 'a', 'ghost', 2), 2),
      );
      expect(
        missing.integrityIssuesForProduct('p1').map((issue) => issue.kind),
        contains('packaging.edge.endpoint_missing'),
      );

      final selfLoop = ProductProjection();
      selfLoop.apply(
        _ev('packaging.form.created', _formPayload('a', 'p1', '甲'), 1),
      );
      selfLoop.apply(
        _ev('packaging.edge.created', _edgePayload('e1', 'a', 'a', 2), 2),
      );
      expect(
        selfLoop.integrityIssuesForProduct('p1').map((issue) => issue.kind),
        contains('packaging.edge.self_loop'),
      );

      final cross = ProductProjection();
      cross.apply(
        _ev('packaging.form.created', _formPayload('a', 'p1', '甲'), 1),
      );
      cross.apply(
        _ev('packaging.form.created', _formPayload('b', 'p2', '乙'), 2),
      );
      cross.apply(
        _ev('packaging.edge.created', _edgePayload('e1', 'a', 'b', 2), 3),
      );
      expect(
        cross.integrityIssues.map((issue) => issue.kind),
        contains('packaging.edge.cross_product'),
      );
    });
  });

  group('库存算例：烟 1 条 = 10 盒 = 200 支', () {
    LedgerProjection smoke() {
      final projection = LedgerProjection();
      projection.applyAll(<LedgerEvent>[
        _ev('product.created', _productPayload('p1'), 1),
        _ev(
          'packaging.form.created',
          _formPayload('f-zhi', 'p1', '支', price: 1),
          2,
        ),
        _ev(
          'packaging.form.created',
          _formPayload('f-he', 'p1', '盒', price: 20),
          3,
        ),
        _ev(
          'packaging.form.created',
          _formPayload('f-tiao', 'p1', '条', price: 200),
          4,
        ),
        _ev(
          'packaging.edge.created',
          _edgePayload('e-he-zhi', 'f-he', 'f-zhi', 20),
          5,
        ),
        _ev(
          'packaging.edge.created',
          _edgePayload('e-tiao-he', 'f-tiao', 'f-he', 10),
          6,
        ),
      ]);
      return projection;
    }

    test('leaf_qty 沿路径乘积：支 1、盒 20、条 200', () {
      final projection = smoke();
      expect(projection.products.leafQtyOf('f-zhi'), 1);
      expect(projection.products.leafQtyOf('f-he'), 20);
      expect(projection.products.leafQtyOf('f-tiao'), 200);
      expect(projection.products.pathOf('f-zhi'), <String>['条', '盒', '支']);
      expect(projection.products.pathOf('f-tiao'), <String>['条']);
    });

    test('入库 10 条 → 卖 1 支 → 卖 1 盒 → 卖 1 条 → 盘点 9 条 3 盒 5 支', () {
      final projection = smoke();

      projection.apply(
        _ev(
          'stock.moved',
          _stockPayload(
            'm-in',
            'p1',
            'in',
            10,
            delta: 2000,
            formId: 'f-tiao',
            formName: '条',
            formPath: <String>['条'],
            leafQtySnapshot: 200,
            leafQty: 2000,
          ),
          7,
        ),
      );
      expect(projection.inventory.stockFor('p1'), 2000);

      projection.apply(
        _ev(
          'stock.moved',
          _stockPayload(
            'm-out-zhi',
            'p1',
            'out',
            1,
            delta: -1,
            formId: 'f-zhi',
            formName: '支',
            formPath: <String>['条', '盒', '支'],
            leafQtySnapshot: 1,
            leafQty: 1,
          ),
          8,
        ),
      );
      expect(projection.inventory.stockFor('p1'), 1999);

      projection.apply(
        _ev(
          'stock.moved',
          _stockPayload(
            'm-out-he',
            'p1',
            'out',
            1,
            delta: -20,
            formId: 'f-he',
            formName: '盒',
            formPath: <String>['条', '盒'],
            leafQtySnapshot: 20,
            leafQty: 20,
          ),
          9,
        ),
      );
      expect(projection.inventory.stockFor('p1'), 1979);

      projection.apply(
        _ev(
          'stock.moved',
          _stockPayload(
            'm-out-tiao',
            'p1',
            'out',
            1,
            delta: -200,
            formId: 'f-tiao',
            formName: '条',
            formPath: <String>['条'],
            leafQtySnapshot: 200,
            leafQty: 200,
          ),
          10,
        ),
      );
      expect(projection.inventory.stockFor('p1'), 1779);

      projection.apply(
        _ev(
          'stock.moved',
          _stockPayload(
            'm-adjust',
            'p1',
            'adjust',
            1865,
            delta: 86,
            leafQty: 1865,
          ),
          11,
        ),
      );
      expect(projection.inventory.stockFor('p1'), 1865);

      final last = projection.inventory.movementsFor('p1').last;
      expect(last.direction, 'adjust');
      expect(last.leafQty, 1865);
      expect(last.formId, isNull);

      final breakdown = projection.products.breakdownLeafQty('p1', 1865);
      expect(
        breakdown.map((part) => '${part.name}${part.qty}').join(' '),
        '条9 盒3 支5',
      );
    });

    test('销售行带 5 个快照字段；改 edge.qty 后历史快照不回溯', () {
      final projection = smoke();
      final sale = _ev(
        'sale.committed',
        _salePayload('sale-1', <Object?>[
          _saleLine(
            productId: 'p1',
            name: '中华·支',
            qty: 1,
            unitPrice: 1,
            formId: 'f-zhi',
            formName: '支',
            formPath: <String>['条', '盒', '支'],
            leafQtySnapshot: 1,
            leafQty: 1,
          ),
          _saleLine(
            productId: 'p1',
            name: '中华·盒',
            qty: 1,
            unitPrice: 20,
            formId: 'f-he',
            formName: '盒',
            formPath: <String>['条', '盒'],
            leafQtySnapshot: 20,
            leafQty: 20,
          ),
        ]),
        7,
      );
      projection.apply(sale);

      final lines = projection.sales.sale('sale-1')!.lines;
      expect(lines[0].formId, 'f-zhi');
      expect(lines[0].formNameSnapshot, '支');
      expect(lines[0].formPathSnapshot, <String>['条', '盒', '支']);
      expect(lines[0].leafQtySnapshot, 1);
      expect(lines[0].leafQty, 1);
      expect(lines[1].leafQtySnapshot, 20);

      projection.apply(
        _ev('packaging.edge.updated', <String, Object?>{
          'edge_id': 'e-he-zhi',
          'changed_fields': <Object?>[
            <String, Object?>{'qty': 10},
          ],
          'old_values': <String, Object?>{'qty': 20},
        }, 8),
      );
      expect(projection.products.leafQtyOf('f-he'), 10);
      expect(projection.products.leafQtyOf('f-tiao'), 100);
      // 历史快照原样保留，不按新结构重算。
      expect(projection.sales.sale('sale-1')!.lines[1].leafQtySnapshot, 20);
      expect(projection.sales.sale('sale-1')!.lines[1].leafQty, 20);
    });

    test('负库存允许（不抛错）', () {
      final projection = smoke();
      projection.apply(
        _ev(
          'stock.moved',
          _stockPayload(
            'm-out',
            'p1',
            'out',
            2,
            delta: -400,
            formId: 'f-tiao',
            formName: '条',
            formPath: <String>['条'],
            leafQtySnapshot: 200,
            leafQty: 400,
          ),
          7,
        ),
      );
      expect(projection.inventory.stockFor('p1'), -400);
    });
  });

  group('库存算例：水 1 箱 = 12 排 = 6 瓶', () {
    test('全算例与混合展示', () {
      final projection = LedgerProjection();
      projection.applyAll(<LedgerEvent>[
        _ev('product.created', _productPayload('p2'), 1),
        _ev('packaging.form.created', _formPayload('f-ping', 'p2', '瓶'), 2),
        _ev('packaging.form.created', _formPayload('f-pai', 'p2', '排'), 3),
        _ev('packaging.form.created', _formPayload('f-xiang', 'p2', '箱'), 4),
        _ev(
          'packaging.edge.created',
          _edgePayload('e-pai-ping', 'f-pai', 'f-ping', 6),
          5,
        ),
        _ev(
          'packaging.edge.created',
          _edgePayload('e-xiang-pai', 'f-xiang', 'f-pai', 12),
          6,
        ),
      ]);
      expect(projection.products.leafQtyOf('f-ping'), 1);
      expect(projection.products.leafQtyOf('f-pai'), 6);
      expect(projection.products.leafQtyOf('f-xiang'), 72);

      projection.apply(
        _ev(
          'stock.moved',
          _stockPayload(
            'm-in',
            'p2',
            'in',
            10,
            delta: 720,
            formId: 'f-xiang',
            formName: '箱',
            formPath: <String>['箱'],
            leafQtySnapshot: 72,
            leafQty: 720,
          ),
          7,
        ),
      );
      expect(projection.inventory.stockFor('p2'), 720);
      projection.apply(
        _ev(
          'stock.moved',
          _stockPayload(
            'm-out-1',
            'p2',
            'out',
            1,
            delta: -1,
            formId: 'f-ping',
            formName: '瓶',
            formPath: <String>['箱', '排', '瓶'],
            leafQtySnapshot: 1,
            leafQty: 1,
          ),
          8,
        ),
      );
      expect(projection.inventory.stockFor('p2'), 719);
      projection.apply(
        _ev(
          'stock.moved',
          _stockPayload(
            'm-out-2',
            'p2',
            'out',
            2,
            delta: -12,
            formId: 'f-pai',
            formName: '排',
            formPath: <String>['箱', '排'],
            leafQtySnapshot: 6,
            leafQty: 12,
          ),
          9,
        ),
      );
      expect(projection.inventory.stockFor('p2'), 707);
      projection.apply(
        _ev(
          'stock.moved',
          _stockPayload(
            'm-out-3',
            'p2',
            'out',
            1,
            delta: -72,
            formId: 'f-xiang',
            formName: '箱',
            formPath: <String>['箱'],
            leafQtySnapshot: 72,
            leafQty: 72,
          ),
          10,
        ),
      );
      expect(projection.inventory.stockFor('p2'), 635);

      final breakdown = projection.products.breakdownLeafQty('p2', 635);
      expect(
        breakdown.map((part) => '${part.name}${part.qty}').join(' '),
        '箱8 排9 瓶5',
      );

      projection.apply(
        _ev(
          'stock.moved',
          _stockPayload('m-adj', 'p2', 'adjust', 719, delta: 84, leafQty: 719),
          11,
        ),
      );
      expect(projection.inventory.stockFor('p2'), 719);
    });
  });

  group('旧数据单形态兼容', () {
    test('旧 ProductRecord 合成 legacy 单形态与 legacy 绑定', () {
      final projection = ProductProjection();
      projection.apply(
        _ev('product.created', _productPayload('p1', unit: '盒'), 1),
      );

      final forms = projection.formsForProduct('p1');
      expect(forms, hasLength(1));
      final form = forms.single;
      expect(form.formId, 'legacy:form:p1');
      expect(form.name, '盒');
      expect(form.priceCents, 1000);
      expect(form.active, isTrue);
      expect(projection.leafQtyOf(form.formId), 1);
      expect(projection.pathOf(form.formId), <String>['盒']);

      final candidates = projection.barcodeCandidates('SKU-p1');
      expect(candidates, hasLength(1));
      expect(candidates.single.bindingId, 'legacy:binding:p1');
      expect(candidates.single.barcode, 'SKU-p1');
      expect(candidates.single.formId, 'legacy:form:p1');
    });

    test('旧 product.updated 的 unit/sku 同 HLC 作用于 legacy 形态名与绑定条码', () {
      final projection = ProductProjection();
      projection.apply(
        _ev('product.created', _productPayload('p1', unit: '盒'), 1),
      );
      projection.apply(
        _ev('product.updated', <String, Object?>{
          'product_id': 'p1',
          'changed_fields': <Object?>[
            <String, Object?>{'unit': '箱'},
            <String, Object?>{'sku': 'NEW-SKU'},
          ],
          'old_values': <String, Object?>{'unit': '盒', 'sku': 'SKU-p1'},
        }, 2),
      );
      expect(projection.form('legacy:form:p1')!.name, '箱');
      expect(projection.barcodeCandidates('NEW-SKU'), hasLength(1));
      expect(projection.barcodeCandidates('SKU-p1'), isEmpty);
    });

    test('旧 sale line / stock.moved / price.changed 无快照按旧单形态回退', () {
      final projection = LedgerProjection();
      projection.applyAll(<LedgerEvent>[
        _ev('product.created', _productPayload('p1', unit: '盒'), 1),
        _ev(
          'sale.committed',
          _salePayload('sale-old', <Object?>[
            _saleLine(productId: 'p1', name: '旧商品', qty: 2, unitPrice: 5),
          ]),
          2,
        ),
        _ev('stock.moved', _stockPayload('m-old', 'p1', 'in', 5), 3),
        _ev('price.changed', <String, Object?>{
          'product_id': 'p1',
          'old_price': 10,
          'new_price': 12,
          'effective_at': '2026-05-01T09:00:00Z',
          'operator_id': 'op-1',
        }, 4),
      ]);

      final line = projection.sales.sale('sale-old')!.lines.single;
      expect(line.formId, isNull);
      expect(line.leafQty, isNull);

      expect(projection.inventory.stockFor('p1'), 5);
      final movement = projection.inventory.movementsFor('p1').single;
      expect(movement.formId, isNull);
      expect(movement.leafQty, isNull);

      expect(
        projection.products.priceHistoryForForm('legacy:form:p1'),
        hasLength(1),
      );
      expect(projection.products.form('legacy:form:p1')!.priceCents, 1200);
    });
  });

  group('每形态独立价目', () {
    test('price.changed 带 form_id 只改该形态价，价格历史按 form_id 索引', () {
      final projection = ProductProjection();
      projection.apply(
        _ev(
          'packaging.form.created',
          _formPayload('f1', 'p1', '盒', price: 10),
          1,
        ),
      );
      projection.apply(
        _ev(
          'packaging.form.created',
          _formPayload('f2', 'p1', '条', price: 100),
          2,
        ),
      );
      projection.apply(
        _ev('price.changed', <String, Object?>{
          'product_id': 'p1',
          'form_id': 'f1',
          'old_price': 10,
          'new_price': 12,
          'effective_at': '2026-05-01T09:00:00Z',
          'operator_id': 'op-1',
        }, 3),
      );
      expect(projection.form('f1')!.priceCents, 1200);
      expect(projection.form('f2')!.priceCents, 10000);
      expect(projection.priceHistoryForForm('f1'), hasLength(1));
      expect(projection.priceHistoryForForm('f1').single.formId, 'f1');
      expect(projection.priceHistoryForForm('f2'), isEmpty);
    });
  });

  group('快照 schema v3 与序列化', () {
    test('snapshot.state 有 packaging 节，fromJson round-trip 稳定', () {
      final projection = LedgerProjection.rebuild(<LedgerEvent>[
        _ev('product.created', _productPayload('p1'), 1),
        _ev('packaging.form.created', _formPayload('f1', 'p1', '盒'), 2),
        _ev('packaging.form.created', _formPayload('f2', 'p1', '支'), 3),
        _ev('packaging.edge.created', _edgePayload('e1', 'f1', 'f2', 20), 4),
        _ev(
          'barcode.binding.created',
          _bindingPayload('b1', '690000', 'f1'),
          5,
        ),
      ]);

      expect(LedgerProjectionSnapshot.currentSchemaVersion, 3);
      final snapshot = projection.snapshot();
      expect(snapshot.state['packaging'], isA<Map<String, Object?>>());

      final json = snapshot.toJson();
      final restored = LedgerProjection.fromSnapshot(
        LedgerProjectionSnapshot.fromJson(json),
      );
      expect(restored.products.formsForProduct('p1'), hasLength(2));
      expect(restored.products.leafQtyOf('f1'), 20);
      expect(restored.snapshot().contentHash, snapshot.contentHash);
    });

    test('SaleLine 快照五字段 toJson/fromJson 往返；缺任一视为旧事件回退', () {
      final line = SaleLine.fromJson(<String, Object?>{
        'line_id': 'l1',
        'product_id': 'p1',
        'sku': 'SKU',
        'name': '商品',
        'qty': 1,
        'unit_price': 1,
        'discount': 0,
        'form_id': 'f1',
        'form_name_snapshot': '条',
        'form_path_snapshot': <String>['条', '盒', '支'],
        'leaf_qty_snapshot': 200,
        'leaf_qty': 200,
      });
      expect(line.formId, 'f1');
      expect(line.formNameSnapshot, '条');
      expect(line.formPathSnapshot, <String>['条', '盒', '支']);
      expect(line.leafQtySnapshot, 200);
      expect(line.leafQty, 200);

      final roundTripped = SaleLine.fromJson(line.toJson());
      expect(roundTripped.formId, 'f1');
      expect(roundTripped.leafQty, 200);

      final partial = SaleLine.fromJson(<String, Object?>{
        'line_id': 'l2',
        'product_id': 'p1',
        'sku': 'SKU',
        'name': '商品',
        'qty': 1,
        'unit_price': 1,
        'discount': 0,
        'form_id': 'f1',
      });
      expect(partial.formId, isNull);
      expect(partial.leafQty, isNull);
    });
  });
}
