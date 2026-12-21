import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/reports/domain/report_builder.dart';
import 'package:pos_app/features/reports/domain/report_exporter.dart';
import 'package:pos_app/features/reports/domain/report_models.dart';
import 'package:pos_app/features/returns/data/returns_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';

import 'report_test_fixtures.dart';

DateTime _fixedClock() => DateTime.utc(2026, 4, 5, 10, 30);

class _Harness {
  _Harness() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
    products = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
    checkout = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: products,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
    stock = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
    returns = ReturnsRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: _fixedClock,
    );
  }

  late final SqliteEventStore store;
  late final ProductRepository products;
  late final CheckoutRepository checkout;
  late final StockRepository stock;
  late final ReturnsRepository returns;

  void dispose() => store.database.dispose();

  ProductRecord createCigarette() {
    return products.createProductWithPackaging(
      name: '中华（烟）',
      forms: <PackagingFormDraft>[
        PackagingFormDraft(
          name: '条',
          initialPrice: Money.fromYuan(700),
          barcodes: const <String>['6901'],
        ),
        PackagingFormDraft(
          name: '盒',
          initialPrice: Money.fromYuan(70),
          barcodes: const <String>['6902'],
          parentIndex: 0,
          qty: 10,
        ),
        PackagingFormDraft(
          name: '支',
          initialPrice: Money.fromYuan(3.5),
          barcodes: const <String>['6903'],
          parentIndex: 1,
          qty: 20,
        ),
      ],
    );
  }

  ProductRecord createWater() {
    return products.createProductWithPackaging(
      name: '娃哈哈（水）',
      forms: <PackagingFormDraft>[
        PackagingFormDraft(
          name: '箱',
          initialPrice: Money.fromYuan(72),
          barcodes: const <String>['8801'],
        ),
        PackagingFormDraft(
          name: '排',
          initialPrice: Money.fromYuan(6),
          barcodes: const <String>['8802'],
          parentIndex: 0,
          qty: 12,
        ),
        PackagingFormDraft(
          name: '瓶',
          initialPrice: Money.fromYuan(1),
          barcodes: const <String>['8803'],
          parentIndex: 1,
          qty: 6,
        ),
      ],
    );
  }

  PackagingFormRecord formNamed(ProductRecord product, String name) {
    return products
        .packagingForms(product.productId)
        .firstWhere((PackagingFormRecord form) => form.name == name);
  }

  void inbound(ProductRecord product, String formName, num qty) {
    stock.recordMovement(
      productId: product.productId,
      direction: StockDirection.inbound,
      qty: qty,
      formId: formNamed(product, formName).formId,
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
  }

  void sell(ProductRecord product, Map<String, num> formQty) {
    final List<CheckoutLine> lines = <CheckoutLine>[];
    for (final MapEntry<String, num> entry in formQty.entries) {
      final PackagingFormRecord form = formNamed(product, entry.key);
      lines.add(
        CheckoutLine.fromForm(
          product,
          form,
          qty: entry.value,
          leafQtySnapshot: products.leafQtyOf(form.formId)!,
          formPathSnapshot: products.formPath(form.formId),
        ),
      );
    }
    final CartDraft draft = checkout.createDraft().copyWith(
      lines: List<CheckoutLine>.unmodifiable(lines),
    );
    checkout.saveDraft(draft);
    checkout.commitSale(
      draft: draft,
      operatorId: '店员',
      payments: <CheckoutPayment>[
        CheckoutPayment(method: PaymentMethods.cash, amount: draft.total),
      ],
      shiftId: 'shift-1',
    );
  }

  void stocktake(ProductRecord product, Map<String, num> formQty) {
    stock.recordStocktake(
      productId: product.productId,
      entries: <StockMovementLine>[
        for (final MapEntry<String, num> entry in formQty.entries)
          StockMovementLine(
            formId: formNamed(product, entry.key).formId,
            qty: entry.value,
          ),
      ],
      operatorId: '店员',
      authorizedBy: '店长',
      authorizationCode: '8888',
    );
  }

  ReportBundle buildReport() {
    final List<LedgerEvent> events = store.eventsByHlc(limit: 1000);
    final LedgerProjection projection = LedgerProjection.rebuild(events);
    return const LedgerReportBuilder(utcOffsetMinutes: 0).build(
      projection: projection,
      events: events,
      generatedAt: DateTime.utc(2026, 4, 5, 12),
    );
  }
}

PackagingSalesRow _row(
  ReportBundle bundle,
  ProductRecord product,
  String formName,
) {
  return bundle.packagingSales.singleWhere(
    (PackagingSalesRow row) =>
        row.productId == product.productId && row.formName == formName,
  );
}

PackagingInventoryRow _inventory(ReportBundle bundle, ProductRecord product) {
  return bundle.inventorySummary.singleWhere(
    (PackagingInventoryRow row) => row.productId == product.productId,
  );
}

void main() {
  group('W4 报表：按包装形态销售与库存汇总', () {
    test('烟：1 条 = 10 盒 = 20 支（1 条 = 200 支）全流程报表与快照固化', () {
      final _Harness h = _Harness();
      addTearDown(h.dispose);
      final ProductRecord product = h.createCigarette();

      h.inbound(product, '条', 10);
      h.sell(product, <String, num>{'支': 1});
      h.sell(product, <String, num>{'盒': 1});
      h.sell(product, <String, num>{'条': 1});
      h.stocktake(product, <String, num>{'条': 9, '盒': 3, '支': 5});

      final ReportBundle bundle = h.buildReport();
      expect(bundle.packagingSales, hasLength(3));

      final PackagingSalesRow tiao = _row(bundle, product, '条');
      expect(tiao.productName, '中华（烟）');
      expect(tiao.formPath, <String>['条']);
      expect(tiao.formPathText, '条');
      expect(tiao.saleQty, 1);
      expect(tiao.saleLeafQty, 200);
      expect(tiao.saleAmount, Money.fromYuan(700));

      final PackagingSalesRow box = _row(bundle, product, '盒');
      expect(box.formPath, <String>['条', '盒']);
      expect(box.formPathText, '条/盒');
      expect(box.saleQty, 1);
      expect(box.saleLeafQty, 20);
      expect(box.saleAmount, Money.fromYuan(70));

      final PackagingSalesRow branch = _row(bundle, product, '支');
      expect(branch.formPath, <String>['条', '盒', '支']);
      expect(branch.formPathText, '条/盒/支');
      expect(branch.saleQty, 1);
      expect(branch.saleLeafQty, 1);
      expect(branch.saleAmount, Money.fromYuan(3.5));

      // 数量汇总只汇总 leaf_qty：1 + 20 + 200 = 221，不能直接 sum qty = 3。
      final PackagingSalesTotals totals = bundle.packagingSalesTotals;
      expect(totals.saleLeafQty, 221);
      expect(totals.saleAmount, Money.fromYuan(773.5));
      expect(totals.returnLeafQty, 0);
      expect(totals.voidLeafQty, 0);
      expect(totals.netLeafQty, 221);
      expect(totals.netAmount, Money.fromYuan(773.5));

      final PackagingInventoryRow inventory = _inventory(bundle, product);
      expect(inventory.leafQty, 1865);
      expect(inventory.leafFormName, '支');
      expect(inventory.breakdownText, '9 条 3 盒 5 支');
      expect(inventory.isNegative, isFalse);

      // 改结构 盒→支 qty 20 → 10：报表按快照分组，历史不重算，库存不变。
      final PackagingEdgeRecord boxToBranch = h.products
          .packagingEdges(product.productId)
          .firstWhere((PackagingEdgeRecord edge) => edge.qty == 20);
      h.products.updatePackagingEdge(edgeId: boxToBranch.edgeId, qty: 10);

      final ReportBundle afterChange = h.buildReport();
      expect(_row(afterChange, product, '盒').saleLeafQty, 20);
      expect(_row(afterChange, product, '条').saleLeafQty, 200);
      expect(_row(afterChange, product, '支').saleLeafQty, 1);
      expect(afterChange.packagingSalesTotals.saleLeafQty, 221);
      expect(_inventory(afterChange, product).leafQty, 1865);
    });

    test('水：1 箱 = 12 排 = 6 瓶（1 箱 = 72 瓶）全流程报表', () {
      final _Harness h = _Harness();
      addTearDown(h.dispose);
      final ProductRecord product = h.createWater();

      h.inbound(product, '箱', 10);
      h.sell(product, <String, num>{'瓶': 1});
      h.sell(product, <String, num>{'排': 2});
      h.sell(product, <String, num>{'箱': 1});
      h.stocktake(product, <String, num>{'箱': 9, '排': 11, '瓶': 5});

      final ReportBundle bundle = h.buildReport();
      expect(bundle.packagingSales, hasLength(3));

      final PackagingSalesRow bottle = _row(bundle, product, '瓶');
      expect(bottle.formPath, <String>['箱', '排', '瓶']);
      expect(bottle.saleQty, 1);
      expect(bottle.saleLeafQty, 1);
      expect(bottle.saleAmount, Money.fromYuan(1));

      final PackagingSalesRow row = _row(bundle, product, '排');
      expect(row.formPath, <String>['箱', '排']);
      expect(row.saleQty, 2);
      expect(row.saleLeafQty, 12);
      expect(row.saleAmount, Money.fromYuan(12));

      final PackagingSalesRow box = _row(bundle, product, '箱');
      expect(box.formPath, <String>['箱']);
      expect(box.saleQty, 1);
      expect(box.saleLeafQty, 72);
      expect(box.saleAmount, Money.fromYuan(72));

      expect(bundle.packagingSalesTotals.saleLeafQty, 85);
      expect(bundle.packagingSalesTotals.saleAmount, Money.fromYuan(85));

      final PackagingInventoryRow inventory = _inventory(bundle, product);
      expect(inventory.leafQty, 719);
      expect(inventory.leafFormName, '瓶');
      expect(inventory.breakdownText, '9 箱 11 排 5 瓶');
    });

    test('退货与冲正按原行形态快照分组：部分退按退货数 × leaf_qty_snapshot', () {
      final _Harness h = _Harness();
      addTearDown(h.dispose);
      final ProductRecord product = h.createCigarette();
      h.inbound(product, '条', 10);

      // 卖 2 盒（leaf 40），部分退 1 盒（leaf 20）。
      final PackagingFormRecord box = h.formNamed(product, '盒');
      final CheckoutLine boxLine = CheckoutLine.fromForm(
        product,
        box,
        qty: 2,
        leafQtySnapshot: h.products.leafQtyOf(box.formId)!,
        formPathSnapshot: h.products.formPath(box.formId),
      );
      final CartDraft boxDraft = h.checkout.createDraft().copyWith(
        lines: <CheckoutLine>[boxLine],
      );
      h.checkout.saveDraft(boxDraft);
      h.checkout.commitSale(
        draft: boxDraft,
        operatorId: '店员',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(140),
          ),
        ],
        shiftId: 'shift-1',
      );
      final String boxLineId = h.returns
          .saleView(boxDraft.saleId)!
          .lines
          .single
          .lineId;
      h.returns.commitReturn(
        saleId: boxDraft.saleId,
        quantities: <String, num>{boxLineId: 1},
        refundMethod: PaymentMethods.cash,
        reason: '客户退货',
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      // 卖 1 条后整单冲正。
      final PackagingFormRecord tiao = h.formNamed(product, '条');
      final CheckoutLine tiaoLine = CheckoutLine.fromForm(
        product,
        tiao,
        qty: 1,
        leafQtySnapshot: h.products.leafQtyOf(tiao.formId)!,
        formPathSnapshot: h.products.formPath(tiao.formId),
      );
      final CartDraft tiaoDraft = h.checkout.createDraft().copyWith(
        lines: <CheckoutLine>[tiaoLine],
      );
      h.checkout.saveDraft(tiaoDraft);
      h.checkout.commitSale(
        draft: tiaoDraft,
        operatorId: '店员',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(700),
          ),
        ],
        shiftId: 'shift-1',
      );
      h.returns.voidSale(
        saleId: tiaoDraft.saleId,
        reason: '收银员误操作',
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );

      final ReportBundle bundle = h.buildReport();
      final PackagingSalesRow boxRow = _row(bundle, product, '盒');
      expect(boxRow.saleQty, 2);
      expect(boxRow.saleLeafQty, 40);
      expect(boxRow.saleAmount, Money.fromYuan(140));
      expect(boxRow.returnQty, 1);
      expect(boxRow.returnLeafQty, 20);
      expect(boxRow.returnAmount, Money.fromYuan(70));
      expect(boxRow.voidQty, 0);
      expect(boxRow.netQty, 1);
      expect(boxRow.netLeafQty, 20);
      expect(boxRow.netAmount, Money.fromYuan(70));

      final PackagingSalesRow tiaoRow = _row(bundle, product, '条');
      expect(tiaoRow.saleQty, 1);
      expect(tiaoRow.saleLeafQty, 200);
      expect(tiaoRow.saleAmount, Money.fromYuan(700));
      expect(tiaoRow.voidQty, 1);
      expect(tiaoRow.voidLeafQty, 200);
      expect(tiaoRow.voidAmount, Money.fromYuan(700));
      expect(tiaoRow.netQty, 0);
      expect(tiaoRow.netLeafQty, 0);
      expect(tiaoRow.netAmount, Money.zero);

      final PackagingSalesTotals totals = bundle.packagingSalesTotals;
      expect(totals.saleLeafQty, 240);
      expect(totals.saleAmount, Money.fromYuan(840));
      expect(totals.returnLeafQty, 20);
      expect(totals.returnAmount, Money.fromYuan(70));
      expect(totals.voidLeafQty, 200);
      expect(totals.voidAmount, Money.fromYuan(700));
      expect(totals.netLeafQty, 20);
      expect(totals.netAmount, Money.fromYuan(70));

      // 库存只按 sale/stock.moved 的 delta 累计：2000 − 40 − 200 = 1760。
      expect(_inventory(bundle, product).leafQty, 1760);
    });

    test('旧事件无形态快照回退旧单形态：legacy:form:<id>、形态名取 unit、leaf_qty=qty', () {
      final _Harness h = _Harness();
      addTearDown(h.dispose);
      final ProductRecord legacy = h.products.createProduct(
        sku: 'LEGACY-1',
        name: '旧商品',
        category: '',
        unit: '瓶',
        initialPrice: Money.fromYuan(2),
      );
      final CheckoutLine line = CheckoutLine.fromProduct(legacy, qty: 3);
      final CartDraft draft = h.checkout.createDraft().copyWith(
        lines: <CheckoutLine>[line],
      );
      h.checkout.saveDraft(draft);
      h.checkout.commitSale(
        draft: draft,
        operatorId: '店员',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(6),
          ),
        ],
        shiftId: 'shift-1',
      );

      final ReportBundle bundle = h.buildReport();
      final PackagingSalesRow row = bundle.packagingSales.single;
      expect(row.productId, legacy.productId);
      expect(row.productName, '旧商品');
      expect(row.formId, 'legacy:form:${legacy.productId}');
      expect(row.formName, '瓶');
      expect(row.formPath, <String>['瓶']);
      expect(row.saleQty, 3);
      expect(row.saleLeafQty, 3);
      expect(row.saleAmount, Money.fromYuan(6));
      expect(bundle.packagingSalesTotals.saleLeafQty, 3);

      final PackagingInventoryRow inventory = bundle.inventorySummary.single;
      expect(inventory.productName, '旧商品');
      expect(inventory.leafQty, -3);
      expect(inventory.leafFormName, '瓶');
      expect(inventory.isNegative, isTrue);
      expect(inventory.breakdownText, '-3 瓶');
    });

    test('旧 fixture 事件（无快照）回退「件」且数量按 qty 统计', () {
      final List<LedgerEvent> events = buildFixtureEvents();
      final LedgerProjection projection = LedgerProjection.rebuild(events);
      final ReportBundle bundle = const LedgerReportBuilder(utcOffsetMinutes: 0)
          .build(
            projection: projection,
            events: events,
            generatedAt: DateTime.utc(2026, 12, 13, 12),
          );
      final PackagingSalesRow row = bundle.packagingSales.single;
      expect(row.productId, 'product-1');
      expect(row.formId, 'legacy:form:product-1');
      expect(row.formName, '件');
      expect(row.formPath, <String>['件']);
      expect(row.saleQty, 3);
      expect(row.saleLeafQty, 3);
      expect(row.saleAmount, Money.fromYuan(115));
      expect(row.returnQty, 1);
      expect(row.returnLeafQty, 1);
      expect(row.returnAmount, Money.fromYuan(10));
      expect(row.voidQty, 1);
      expect(row.voidLeafQty, 1);
      expect(row.voidAmount, Money.fromYuan(25));
      expect(bundle.packagingSalesTotals.saleLeafQty, 3);
      expect(bundle.packagingSalesTotals.netLeafQty, 1);
      expect(bundle.packagingSalesTotals.netAmount, Money.fromYuan(80));
      expect(bundle.inventorySummary, isEmpty);
    });

    test('负库存汇总：标红数据与叶件数展示', () {
      final _Harness h = _Harness();
      addTearDown(h.dispose);
      final ProductRecord product = h.createWater();
      h.sell(product, <String, num>{'瓶': 1});
      final ReportBundle bundle = h.buildReport();
      final PackagingInventoryRow inventory = _inventory(bundle, product);
      expect(inventory.leafQty, -1);
      expect(inventory.leafFormName, '瓶');
      expect(inventory.isNegative, isTrue);
      expect(inventory.breakdownText, '-1 瓶');
      expect(inventory.toJson()['is_negative'], isTrue);
      expect(inventory.toJson()['breakdown'], isEmpty);
    });

    test('导出同列：JSON 与 CSV 包含包装形态明细、叶件汇总与库存汇总', () {
      final _Harness h = _Harness();
      addTearDown(h.dispose);
      final ProductRecord product = h.createCigarette();
      h.inbound(product, '条', 10);
      h.sell(product, <String, num>{'支': 1});
      h.sell(product, <String, num>{'盒': 1});
      h.sell(product, <String, num>{'条': 1});
      h.stocktake(product, <String, num>{'条': 9, '盒': 3, '支': 5});

      final ReportBundle bundle = h.buildReport();
      final Map<String, Object?> json =
          jsonDecode(const ReportExporter().encodeJson(bundle))
              as Map<String, Object?>;
      expect(json['schema'], 'wang_pu_tong.reports.v1');
      final List<Object?> rows = json['packaging_sales']! as List<Object?>;
      expect(rows, hasLength(3));
      final Map<String, Object?> branchRow = rows
          .cast<Map<String, Object?>>()
          .singleWhere((Map<String, Object?> row) => row['form_name'] == '支');
      expect(branchRow['form_path'], <String>['条', '盒', '支']);
      expect(branchRow['sale_qty'], 1);
      expect(branchRow['sale_leaf_qty'], 1);
      expect(branchRow['sale_amount'], 3.5);
      expect(branchRow['net_leaf_qty'], 1);
      final Map<String, Object?> packagingTotals =
          json['packaging_sales_totals']! as Map<String, Object?>;
      expect(packagingTotals['sale_leaf_qty'], 221);
      expect(packagingTotals['sale_amount'], 773.5);
      expect(packagingTotals['net_leaf_qty'], 221);
      final List<Object?> inventory =
          json['inventory_summary']! as List<Object?>;
      final Map<String, Object?> inventoryRow =
          inventory.single! as Map<String, Object?>;
      expect(inventoryRow['product_id'], product.productId);
      expect(inventoryRow['leaf_qty'], 1865);
      expect(inventoryRow['leaf_form_name'], '支');
      expect(inventoryRow['breakdown_text'], '9 条 3 盒 5 支');
      expect(inventoryRow['is_negative'], isFalse);

      final Map<String, String> files = const ReportExporter().exportCsvFiles(
        bundle,
      );
      final String salesCsv = files['packaging_sales.csv']!;
      expect(
        salesCsv,
        contains(
          'product_id,product_name,form_id,form_path,form_name,sale_qty,'
          'sale_leaf_qty,sale_amount,return_qty,return_leaf_qty,'
          'return_amount,void_qty,void_leaf_qty,void_amount,net_qty,'
          'net_leaf_qty,net_amount',
        ),
      );
      expect(salesCsv, contains('条/盒/支,支,1,1,3.50'));
      expect(salesCsv, contains('条,条,1,200,700.00'));
      expect(
        files['packaging_sales_totals.csv'],
        contains('overall,221,773.50,0,0.00,0,0.00,221,773.50'),
      );
      final String inventoryCsv = files['inventory_summary.csv']!;
      expect(
        inventoryCsv,
        contains(
          'product_id,product_name,sku,leaf_qty,leaf_form_name,'
          'breakdown_text,is_negative',
        ),
      );
      expect(inventoryCsv, contains('中华（烟）,6901,1865,支,9 条 3 盒 5 支,false'));
    });
  });
}
