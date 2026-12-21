import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import 'import_export_support.dart';

/// 包装形态新 schema 样本：3 形态（条/盒/支）+ 2 条层级边 + 3 个条码绑定 +
/// 带快照五字段的入库/销售事件。用于验证 Event JSON 导入导出对新 schema 通用。
List<LedgerEvent> buildPackagingSampleEvents() {
  final t0 = DateTime.utc(2026, 5, 1, 9);
  return <LedgerEvent>[
    buildEvent(
      ordinal: 101,
      deviceId: 'device-p',
      seq: 1,
      type: 'product.created',
      payload: <String, Object?>{
        'product_id': 'p-cig',
        'sku': '690001',
        'name': '中华（烟）',
        'category': '烟',
        'unit': '支',
        'initial_price': 700,
        'initial_price_cents': 70000,
      },
      occurredAt: t0,
    ),
    buildEvent(
      ordinal: 102,
      deviceId: 'device-p',
      seq: 2,
      type: 'packaging.form.created',
      payload: <String, Object?>{
        'form_id': 'f-tiao',
        'product_id': 'p-cig',
        'name': '条',
        'initial_price': 700,
        'initial_price_cents': 70000,
        'active': true,
      },
      occurredAt: t0.add(const Duration(seconds: 1)),
    ),
    buildEvent(
      ordinal: 103,
      deviceId: 'device-p',
      seq: 3,
      type: 'packaging.form.created',
      payload: <String, Object?>{
        'form_id': 'f-he',
        'product_id': 'p-cig',
        'name': '盒',
        'initial_price': 70,
        'initial_price_cents': 7000,
        'active': true,
      },
      occurredAt: t0.add(const Duration(seconds: 2)),
    ),
    buildEvent(
      ordinal: 104,
      deviceId: 'device-p',
      seq: 4,
      type: 'packaging.form.created',
      payload: <String, Object?>{
        'form_id': 'f-zhi',
        'product_id': 'p-cig',
        'name': '支',
        'initial_price': 3.5,
        'initial_price_cents': 350,
        'active': true,
      },
      occurredAt: t0.add(const Duration(seconds: 3)),
    ),
    buildEvent(
      ordinal: 105,
      deviceId: 'device-p',
      seq: 5,
      type: 'packaging.edge.created',
      payload: <String, Object?>{
        'edge_id': 'e-tiao-he',
        'parent_form_id': 'f-tiao',
        'child_form_id': 'f-he',
        'qty': 10,
      },
      occurredAt: t0.add(const Duration(seconds: 4)),
    ),
    buildEvent(
      ordinal: 106,
      deviceId: 'device-p',
      seq: 6,
      type: 'packaging.edge.created',
      payload: <String, Object?>{
        'edge_id': 'e-he-zhi',
        'parent_form_id': 'f-he',
        'child_form_id': 'f-zhi',
        'qty': 20,
      },
      occurredAt: t0.add(const Duration(seconds: 5)),
    ),
    buildEvent(
      ordinal: 107,
      deviceId: 'device-p',
      seq: 7,
      type: 'barcode.binding.created',
      payload: <String, Object?>{
        'binding_id': 'b-tiao',
        'barcode': '690001',
        'form_id': 'f-tiao',
      },
      occurredAt: t0.add(const Duration(seconds: 6)),
    ),
    buildEvent(
      ordinal: 108,
      deviceId: 'device-p',
      seq: 8,
      type: 'barcode.binding.created',
      payload: <String, Object?>{
        'binding_id': 'b-he',
        'barcode': '690002',
        'form_id': 'f-he',
      },
      occurredAt: t0.add(const Duration(seconds: 7)),
    ),
    buildEvent(
      ordinal: 109,
      deviceId: 'device-p',
      seq: 9,
      type: 'barcode.binding.created',
      payload: <String, Object?>{
        'binding_id': 'b-zhi',
        'barcode': '690003',
        'form_id': 'f-zhi',
      },
      occurredAt: t0.add(const Duration(seconds: 8)),
    ),
    buildEvent(
      ordinal: 110,
      deviceId: 'device-p',
      seq: 10,
      type: 'stock.moved',
      payload: <String, Object?>{
        'movement_id': 'm-in-tiao',
        'product_id': 'p-cig',
        'direction': 'in',
        'qty': 10,
        'delta': 2000,
        'reason': 'purchase',
        'reference': 'in-1',
        'form_id': 'f-tiao',
        'form_name_snapshot': '条',
        'form_path_snapshot': <String>['条'],
        'leaf_qty_snapshot': 200,
        'leaf_qty': 2000,
      },
      occurredAt: t0.add(const Duration(seconds: 9)),
    ),
    buildEvent(
      ordinal: 111,
      deviceId: 'device-p',
      seq: 11,
      type: 'sale.committed',
      payload: <String, Object?>{
        'sale_id': 'sale-he',
        'lines': <Map<String, Object?>>[
          <String, Object?>{
            'line_id': 'line-he',
            'product_id': 'p-cig',
            'sku': '690002',
            'name': '中华·盒',
            'qty': 1,
            'unit_price': 70,
            'unit_price_cents': 7000,
            'discount': 0,
            'form_id': 'f-he',
            'form_name_snapshot': '盒',
            'form_path_snapshot': <String>['条', '盒'],
            'leaf_qty_snapshot': 20,
            'leaf_qty': 20,
          },
        ],
        'payments': <Map<String, Object?>>[
          <String, Object?>{'method': 'cash', 'amount': 70},
        ],
        'total': 70,
        'operator_id': 'op-1',
        'shift_id': 'shift-1',
      },
      occurredAt: t0.add(const Duration(seconds: 10)),
    ),
    buildEvent(
      ordinal: 112,
      deviceId: 'device-p',
      seq: 12,
      type: 'packaging.edge.updated',
      payload: <String, Object?>{
        'edge_id': 'e-he-zhi',
        'changed_fields': <Object?>[
          <String, Object?>{'qty': 10},
        ],
        'old_values': <String, Object?>{'qty': 20},
      },
      occurredAt: t0.add(const Duration(seconds: 11)),
    ),
  ];
}

void main() {
  group('包装形态新 schema 导入导出样本', () {
    test('导出包可编码/解码并完整导入，投影指纹一致', () {
      final source = buildPackagingSampleEvents();
      final bundle = LedgerExporter(
        storeId: 'store-1',
        deviceId: 'device-a',
      ).export(source, exportedAt: DateTime.utc(2026, 5, 2));

      expect(bundle.manifest.eventCount, source.length);

      final decoded = LedgerExportBundle.fromJson(
        jsonDecode(bundle.encode()) as Map<String, Object?>,
      )..decodeEvents();
      expect(decoded.events.length, source.length);
      expect(
        decoded.decodeEvents().map((event) => event.type),
        source.map((event) => event.type),
      );

      final target = SimulatedLedger();
      final report = LedgerImporter(
        target: target,
        expectedStoreId: 'store-1',
      ).import(decoded, importedAt: DateTime.utc(2026, 5, 3));

      expect(report.totalEvents, source.length);
      expect(report.importedEvents, source.length);
      expect(report.duplicateEvents, 0);
      expect(report.conflictEvents, 0);
      expect(report.rejectedEvents, 0);
      expect(report.complete, isTrue);
      expect(target.length, source.length);
      expect(
        projectionFingerprint(target.allEvents()),
        projectionFingerprint(source),
      );
    });

    test('导入后重建投影保留形态、层级、条码、库存与销售快照', () {
      final source = buildPackagingSampleEvents();
      final bundle = LedgerExporter(storeId: 'store-1').export(source);
      final target = SimulatedLedger();
      LedgerImporter(target: target).import(bundle);

      final projection = LedgerProjection.rebuild(target.allEvents());
      final forms = projection.products.formsForProduct('p-cig');
      expect(
        forms.map((form) => form.name).toSet(),
        <String>{'条', '盒', '支'},
      );
      expect(projection.products.leafQtyOf('f-tiao'), 100);
      expect(projection.products.leafQtyOf('f-he'), 10);
      expect(projection.products.leafQtyOf('f-zhi'), 1);
      expect(projection.products.pathOf('f-zhi'), <String>['条', '盒', '支']);

      final edges = projection.products.edgesForProduct('p-cig');
      expect(edges.length, 2);
      final heZhi = edges.firstWhere((edge) => edge.edgeId == 'e-he-zhi');
      expect(heZhi.qty, 10);
      expect(heZhi.removed, isFalse);

      final bindings = projection.products.bindingsForProduct('p-cig');
      expect(bindings.length, 3);
      expect(
        bindings.map((binding) => binding.barcode).toSet(),
        <String>{'690001', '690002', '690003'},
      );

      expect(projection.inventory.stockFor('p-cig'), 2000);
      final movements = projection.inventory.movementsFor('p-cig');
      expect(movements.single.delta, 2000);
      expect(movements.single.leafQtySnapshot, 200);
      expect(movements.single.leafQty, 2000);
      expect(movements.single.formPathSnapshot, <String>['条']);

      final line = projection.sales.sale('sale-he')!.lines.single;
      expect(line.formId, 'f-he');
      expect(line.formNameSnapshot, '盒');
      expect(line.formPathSnapshot, <String>['条', '盒']);
      expect(line.leafQtySnapshot, 20);
      expect(line.leafQty, 20);
    });

    test('旧 schema 事件（无包装形态字段）与包装样本可混合同包导入', () {
      final legacy = buildDemoEvents();
      final packaging = buildPackagingSampleEvents();
      final bundle = LedgerExporter(storeId: 'store-1').export(<LedgerEvent>[
        ...legacy,
        ...packaging,
      ]);
      final target = SimulatedLedger();
      final report = LedgerImporter(
        target: target,
        expectedStoreId: 'store-1',
      ).import(bundle);

      expect(report.importedEvents, legacy.length + packaging.length);
      expect(report.complete, isTrue);
      expect(
        projectionFingerprint(target.allEvents()),
        projectionFingerprint(<LedgerEvent>[...legacy, ...packaging]),
      );
      final projection = LedgerProjection.rebuild(target.allEvents());
      final legacyForms = projection.products.formsForProduct('product-1');
      expect(legacyForms.single.formId, 'legacy:form:product-1');
      expect(projection.inventory.stockFor('product-1'), 8);
    });
  });
}
