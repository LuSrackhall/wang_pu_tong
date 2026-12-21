import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/application/checkout_controller.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';

DateTime _fixedClock() => DateTime.utc(2026, 2, 3, 10, 30);

class _Harness {
  _Harness(this.store) {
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
  }

  final SqliteEventStore store;
  late final ProductRepository products;
  late final CheckoutRepository checkout;

  ProductRecord createCigarette() {
    return products.createProductWithPackaging(
      name: '中华',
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

  PackagingFormRecord formNamed(ProductRecord product, String name) {
    return products
        .packagingForms(product.productId)
        .firstWhere((PackagingFormRecord form) => form.name == name);
  }

  CheckoutLine lineFor(ProductRecord product, String name, {num qty = 1}) {
    final form = formNamed(product, name);
    return CheckoutLine.fromForm(
      product,
      form,
      qty: qty,
      leafQtySnapshot: products.leafQtyOf(form.formId)!,
      formPathSnapshot: products.formPath(form.formId),
    );
  }

  CartDraft draftWith(List<CheckoutLine> lines) {
    final draft = checkout.createDraft();
    final updated = draft.copyWith(
      lines: List<CheckoutLine>.unmodifiable(lines),
    );
    checkout.saveDraft(updated);
    return updated;
  }
}

void main() {
  group('W3 收银：包装形态扫码与分行', () {
    test('findFormsByBarcode 按条码绑定解析到包装形态（含旧单形态回退）', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createCigarette();

      final candidates = harness.checkout.findFormsByBarcode('6903');
      expect(candidates, hasLength(1));
      expect(candidates.single.form.name, '支');
      expect(candidates.single.product.productId, product.productId);
      expect(harness.checkout.findFormsByBarcode('unknown'), isEmpty);

      final legacy = harness.products.createProduct(
        sku: 'LEGACY-SKU',
        name: '旧商品',
        category: '',
        unit: '瓶',
        initialPrice: Money.fromYuan(2),
      );
      final legacyCandidates = harness.checkout.findFormsByBarcode(
        'LEGACY-SKU',
      );
      expect(legacyCandidates, hasLength(1));
      expect(legacyCandidates.single.form.name, '瓶');
      expect(legacyCandidates.single.product.productId, legacy.productId);
    });

    test('CheckoutController 按 (productId, formId) 分行，不同形态不合并', () async {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final container = ProviderContainer(
        overrides: [eventStoreProvider.overrideWith((Ref ref) async => store)],
      );
      addTearDown(() {
        container.dispose();
        store.database.dispose();
      });
      final products = await container.read(productRepositoryProvider.future);
      products.createProductWithPackaging(
        name: '中华',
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

      await container.read(checkoutControllerProvider.future);
      final controller = container.read(checkoutControllerProvider.notifier);

      expect(await controller.addByBarcode('6903'), AddProductOutcome.added);
      expect(await controller.addByBarcode('6902'), AddProductOutcome.added);
      expect(await controller.addByBarcode('6903'), AddProductOutcome.added);

      final lines = container
          .read(checkoutControllerProvider)
          .value!
          .cart
          .lines;
      expect(lines, hasLength(2), reason: '同货品不同形态必须分行，同形态才累加');
      final branch = lines.firstWhere(
        (CheckoutLine line) => line.formNameSnapshot == '支',
      );
      final box = lines.firstWhere(
        (CheckoutLine line) => line.formNameSnapshot == '盒',
      );
      expect(branch.qty, 2);
      expect(branch.leafQtySnapshot, 1);
      expect(branch.leafQty, 2);
      expect(branch.unitPrice, Money.fromYuan(3.5));
      expect(branch.formPathSnapshot, <String>['条', '盒', '支']);
      expect(box.qty, 1);
      expect(box.leafQtySnapshot, 20);
      expect(box.leafQty, 20);
      expect(box.unitPrice, Money.fromYuan(70));
      expect(box.formPathSnapshot, <String>['条', '盒']);
      expect(branch.displayName, '中华·支');
      expect(box.displayName, '中华·盒');

      // 同货品不同形态分别按 leaf_qty 比较库存不足（不能按 qty 直接比）。
      final state = container.read(checkoutControllerProvider).value!;
      expect(state.isStockShort(box), isTrue);
      expect(state.isStockShort(branch), isTrue);
      expect(state.cart.totalQty, 22);
    });

    test('条码冲突返回多候选，不静默选第一个', () async {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final container = ProviderContainer(
        overrides: [eventStoreProvider.overrideWith((Ref ref) async => store)],
      );
      addTearDown(() {
        container.dispose();
        store.database.dispose();
      });
      final products = await container.read(productRepositoryProvider.future);
      final product = products.createProductWithPackaging(
        name: '中华',
        forms: <PackagingFormDraft>[
          PackagingFormDraft(
            name: '条',
            initialPrice: Money.fromYuan(700),
            barcodes: const <String>['6901'],
          ),
          PackagingFormDraft(
            name: '支',
            initialPrice: Money.fromYuan(3.5),
            parentIndex: 0,
            qty: 20,
          ),
        ],
      );
      final forms = products.packagingForms(product.productId);
      // 绕过 W2 的唯一校验，直接写一个冲突绑定（历史/并发数据）。
      store.appendNew(
        storeId: 'store-test',
        deviceId: 'device-test',
        type: 'barcode.binding.created',
        payload: <String, Object?>{
          'binding_id': newEventId(),
          'barcode': '6901',
          'form_id': forms.firstWhere((f) => f.name == '支').formId,
        },
      );

      await container.read(checkoutControllerProvider.future);
      final controller = container.read(checkoutControllerProvider.notifier);
      expect(
        await controller.addByBarcode('6901'),
        AddProductOutcome.multipleCandidates,
      );
      expect(await controller.barcodeCandidates('6901'), hasLength(2));
      expect(
        container.read(checkoutControllerProvider).value!.cart.lines,
        isEmpty,
      );
    });
  });

  group('W3 收银：sale.committed 快照与 stock.moved delta', () {
    test('卖 1 支 / 1 盒 / 1 条：sale line 五快照 + stock.moved delta=-leaf_qty', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createCigarette();
      final draft = harness.draftWith(<CheckoutLine>[
        harness.lineFor(product, '支', qty: 1),
        harness.lineFor(product, '盒', qty: 1),
        harness.lineFor(product, '条', qty: 1),
      ]);

      harness.checkout.commitSale(
        draft: draft,
        operatorId: '店员',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(3.5 + 70 + 700),
          ),
        ],
        shiftId: 'shift-1',
      );

      final sale = harness.store
          .eventsForDevice('device-test')
          .firstWhere((LedgerEvent e) => e.type == 'sale.committed');
      final lines = (sale.payload['lines']! as List<Object?>)
          .cast<Map<String, Object?>>();
      final byName = <String, Map<String, Object?>>{
        for (final line in lines) line['form_name_snapshot']! as String: line,
      };
      expect(byName['支']!['form_path_snapshot'], <String>['条', '盒', '支']);
      expect(byName['支']!['leaf_qty_snapshot'], 1);
      expect(byName['支']!['leaf_qty'], 1);
      expect(byName['盒']!['form_path_snapshot'], <String>['条', '盒']);
      expect(byName['盒']!['leaf_qty_snapshot'], 20);
      expect(byName['盒']!['leaf_qty'], 20);
      expect(byName['条']!['form_path_snapshot'], <String>['条']);
      expect(byName['条']!['leaf_qty_snapshot'], 200);
      expect(byName['条']!['leaf_qty'], 200);

      final stockEvents = harness.store
          .eventsForDevice('device-test')
          .where((LedgerEvent e) => e.type == 'stock.moved')
          .toList();
      expect(stockEvents, hasLength(3));
      final deltas = stockEvents
          .map((LedgerEvent e) => e.payload['delta'])
          .toList();
      expect(deltas, containsAll(<num>[-1, -20, -200]));
      for (final event in stockEvents) {
        expect(event.payload['leaf_qty_snapshot'], isNotNull);
        expect(event.payload['form_id'], isNotNull);
      }

      final projection = SqliteProjectionStore(harness.store).restore();
      expect(projection.inventory.stockFor(product.productId), -221);
      final saleLine = projection.sales
          .sale(sale.payload['sale_id']! as String)!
          .lines
          .firstWhere((l) => l.formNameSnapshot == '盒');
      expect(saleLine.formId, isNotNull);
      expect(saleLine.leafQtySnapshot, 20);
      expect(saleLine.leafQty, 20);
    });

    test('改结构后历史快照不回溯：旧 sale line 与库存不变，新销售按新结构', () {
      final harness = _Harness(SqliteEventStore(openInMemoryLedgerDatabase()));
      addTearDown(harness.store.database.dispose);
      final product = harness.createCigarette();

      harness.checkout.commitSale(
        draft: harness.draftWith(<CheckoutLine>[
          harness.lineFor(product, '盒', qty: 1),
        ]),
        operatorId: '店员',
        payments: <CheckoutPayment>[
          CheckoutPayment(
            method: PaymentMethods.cash,
            amount: Money.fromYuan(70),
          ),
        ],
        shiftId: 'shift-1',
      );

      final boxToBranch = harness.products
          .packagingEdges(product.productId)
          .firstWhere((e) => e.qty == 20);
      harness.products.updatePackagingEdge(edgeId: boxToBranch.edgeId, qty: 10);

      final projection = SqliteProjectionStore(harness.store).restore();
      final oldSale = projection.sales.sales.values.single;
      final oldLine = oldSale.lines.single;
      expect(oldLine.leafQtySnapshot, 20, reason: '历史快照不随结构变更重算');
      expect(oldLine.leafQty, 20);
      expect(projection.inventory.stockFor(product.productId), -20);

      // 新结构：1 盒 = 10 支。
      expect(
        harness.products.leafQtyOf(harness.formNamed(product, '盒').formId),
        10,
      );
    });
  });
}
