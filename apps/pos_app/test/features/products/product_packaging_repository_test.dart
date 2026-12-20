import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/product_formatters.dart';

ProductRepository _repositoryFor(SqliteEventStore store) {
  return ProductRepository(
    eventStore: store,
    projectionStore: SqliteProjectionStore(store),
    storeId: 'store-test',
    deviceId: 'device-test',
    clock: () => DateTime.utc(2026, 1, 2, 3, 4),
  );
}

PackagingFormRecord _formNamed(ProductDetail detail, String name) =>
    detail.forms.firstWhere((form) => form.name == name);

final List<PackagingFormDraft> _cigaretteTree = <PackagingFormDraft>[
  PackagingFormDraft(
    name: '条',
    initialPrice: Money.fromYuan(700),
    barcodes: <String>['690001'],
  ),
  PackagingFormDraft(
    name: '盒',
    initialPrice: Money.fromYuan(70),
    barcodes: <String>['690002'],
    parentIndex: 0,
    qty: 10,
  ),
  PackagingFormDraft(
    name: '支',
    initialPrice: Money.fromYuan(3.5),
    barcodes: <String>['690003'],
    parentIndex: 1,
    qty: 20,
  ),
];

final List<PackagingFormDraft> _waterTree = <PackagingFormDraft>[
  PackagingFormDraft(name: '箱', initialPrice: Money.fromYuan(72)),
  PackagingFormDraft(
    name: '排',
    initialPrice: Money.fromYuan(6),
    parentIndex: 0,
    qty: 12,
  ),
  PackagingFormDraft(
    name: '瓶',
    initialPrice: Money.fromYuan(1),
    parentIndex: 1,
    qty: 6,
  ),
];

void main() {
  group('包装形态树（烟 / 水 两套）', () {
    test('烟：1 条 = 10 盒 = 200 支 的完整包装树', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProductWithPackaging(
        name: '中华（烟）',
        category: '烟',
        forms: _cigaretteTree,
      );

      final detail = repository.productDetail(product.productId)!;
      expect(detail.forms.map((form) => form.name).toSet(), {'条', '盒', '支'});
      expect(detail.edges, hasLength(2));
      expect(repository.leafQtyOf(_formNamed(detail, '条').formId), 200);
      expect(repository.leafQtyOf(_formNamed(detail, '盒').formId), 20);
      expect(repository.leafQtyOf(_formNamed(detail, '支').formId), 1);
      expect(repository.formPath(_formNamed(detail, '支').formId), [
        '条',
        '盒',
        '支',
      ]);
      expect(
        formatPackagingChain(detail.forms, detail.edges),
        '1 条 = 10 盒 = 200 支',
      );
      expect(_formNamed(detail, '条').price, Money.fromYuan(700));
      expect(_formNamed(detail, '盒').price, Money.fromYuan(70));
      expect(_formNamed(detail, '支').price, Money.fromYuan(3.5));
      expect(detail.bindings, hasLength(3));
    });

    test('水：1 箱 = 12 排 = 6 瓶 的完整包装树', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProductWithPackaging(
        name: '娃哈哈（水）',
        forms: _waterTree,
      );

      final detail = repository.productDetail(product.productId)!;
      expect(repository.leafQtyOf(_formNamed(detail, '箱').formId), 72);
      expect(repository.leafQtyOf(_formNamed(detail, '排').formId), 6);
      expect(
        formatPackagingChain(detail.forms, detail.edges),
        '1 箱 = 12 排 = 72 瓶',
      );
    });

    test('createProductWithPackaging 校验非法树且不写事件', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);

      expect(
        () => repository.createProductWithPackaging(
          name: '坏树',
          forms: <PackagingFormDraft>[
            PackagingFormDraft(name: '甲', initialPrice: Money.zero),
            PackagingFormDraft(
              name: '乙',
              initialPrice: Money.zero,
              parentIndex: 0,
              qty: 10,
            ),
            PackagingFormDraft(
              name: '丙',
              initialPrice: Money.zero,
              parentIndex: 0,
              qty: 10,
            ),
          ],
        ),
        throwsA(isA<ProductValidationException>()),
      );
      expect(store.count(), 0);
    });
  });

  group('每形态独立价目与价格历史', () {
    test('改一条形态的价不推别的形态，价格历史按 form_id 索引', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProductWithPackaging(
        name: '中华（烟）',
        forms: _cigaretteTree,
      );
      final detail = repository.productDetail(product.productId)!;
      final stripForm = _formNamed(detail, '条');

      repository.changeFormPrice(
        formId: stripForm.formId,
        newPrice: Money.fromYuan(750),
        operatorId: '王五',
      );

      final after = repository.productDetail(product.productId)!;
      expect(_formNamed(after, '条').price, Money.fromYuan(750));
      expect(_formNamed(after, '盒').price, Money.fromYuan(70));
      expect(_formNamed(after, '支').price, Money.fromYuan(3.5));
      final history = repository.formPriceHistory(stripForm.formId);
      expect(history, hasLength(1));
      expect(history.single.formId, stripForm.formId);
      expect(history.single.operatorId, '王五');
      expect(history.single.oldPrice, Money.fromYuan(700));
      expect(history.single.newPrice, Money.fromYuan(750));
      expect(
        repository.formPriceHistory(_formNamed(after, '盒').formId),
        isEmpty,
      );
    });
  });

  group('条码绑定', () {
    test('一个形态可绑多条码，barcodeCandidates 全列', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProductWithPackaging(
        name: '中华（烟）',
        forms: _cigaretteTree,
      );
      final form = _formNamed(
        repository.productDetail(product.productId)!,
        '盒',
      );

      repository.addBarcodeBinding(
        formId: form.formId,
        barcode: ' 690002-ALT ',
      );
      final candidates = repository.barcodeCandidates('690002-ALT');
      expect(candidates, hasLength(1));
      expect(candidates.single.formId, form.formId);

      final detail = repository.productDetail(product.productId)!;
      expect(
        detail.bindings.where((b) => b.formId == form.formId && !b.removed),
        hasLength(2),
      );
    });

    test('条码冲突显式报错，不静默选', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProductWithPackaging(
        name: '中华（烟）',
        forms: _cigaretteTree,
      );
      final detail = repository.productDetail(product.productId)!;

      expect(
        () => repository.addBarcodeBinding(
          formId: _formNamed(detail, '盒').formId,
          barcode: '690001',
        ),
        throwsA(
          isA<ProductValidationException>().having(
            (e) => e.message,
            'message',
            contains('条码冲突'),
          ),
        ),
      );
    });

    test('同码冲突由投影给出 barcode.conflict integrity issue', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProductWithPackaging(
        name: '中华（烟）',
        forms: _cigaretteTree,
      );
      final detail = repository.productDetail(product.productId)!;
      // 模拟同步带来的冲突：另一形态也绑同一个码。
      store.appendNew(
        storeId: 'store-test',
        deviceId: 'device-test',
        type: 'barcode.binding.created',
        payload: <String, Object?>{
          'binding_id': newEventId(),
          'barcode': '690001',
          'form_id': _formNamed(detail, '盒').formId,
        },
      );
      final issues = repository.packagingIntegrityIssues(product.productId);
      expect(issues.any((issue) => issue.kind == 'barcode.conflict'), isTrue);
    });
  });

  group('停用不删与树校验', () {
    test('停用形态 active=false 但保留；可重新启用', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProductWithPackaging(
        name: '中华（烟）',
        forms: _cigaretteTree,
      );
      final form = _formNamed(
        repository.productDetail(product.productId)!,
        '盒',
      );

      repository.deactivatePackagingForm(formId: form.formId, reason: '换版');
      var detail = repository.productDetail(product.productId)!;
      expect(detail.forms, hasLength(3));
      expect(_formNamed(detail, '盒').active, isFalse);

      repository.updatePackagingForm(formId: form.formId, active: true);
      detail = repository.productDetail(product.productId)!;
      expect(_formNamed(detail, '盒').active, isTrue);
    });

    test('单父与无环在写入时显式拒绝', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProductWithPackaging(
        name: '中华（烟）',
        forms: _cigaretteTree,
      );
      final detail = repository.productDetail(product.productId)!;

      expect(
        () => repository.createPackagingEdge(
          parentFormId: _formNamed(detail, '条').formId,
          childFormId: _formNamed(detail, '支').formId,
          qty: 20,
        ),
        throwsA(isA<ProductValidationException>()),
      );
      expect(
        () => repository.createPackagingEdge(
          parentFormId: _formNamed(detail, '支').formId,
          childFormId: _formNamed(detail, '条').formId,
          qty: 2,
        ),
        throwsA(isA<ProductValidationException>()),
      );
      expect(
        () => repository.createPackagingEdge(
          parentFormId: _formNamed(detail, '条').formId,
          childFormId: _formNamed(detail, '盒').formId,
          qty: 1,
        ),
        throwsA(isA<ProductValidationException>()),
      );
    });

    test('改含量只影响未来 leafQty；移除边产生 tombstone', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProductWithPackaging(
        name: '中华（烟）',
        forms: _cigaretteTree,
      );
      final detail = repository.productDetail(product.productId)!;
      final box = _formNamed(detail, '盒');
      final edge = detail.edges.firstWhere((e) => e.parentFormId == box.formId);

      repository.updatePackagingEdge(edgeId: edge.edgeId, qty: 10);
      expect(repository.leafQtyOf(_formNamed(detail, '条').formId), 100);

      repository.removePackagingEdge(edgeId: edge.edgeId);
      final after = repository.productDetail(product.productId)!;
      expect(after.edges.where((e) => e.removed), hasLength(1));
      expect(after.edges, hasLength(2));
    });
  });

  group('搜索与审计', () {
    test('searchProducts 按形态名 / 条码 / 商品名', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      repository.createProductWithPackaging(
        name: '中华（烟）',
        forms: _cigaretteTree,
      );
      repository.createProductWithPackaging(name: '娃哈哈（水）', forms: _waterTree);

      expect(repository.searchProducts('盒').map((p) => p.name), ['中华（烟）']);
      expect(repository.searchProducts('690003').map((p) => p.name), ['中华（烟）']);
      expect(repository.searchProducts('娃哈哈').map((p) => p.name), ['娃哈哈（水）']);
      expect(repository.searchProducts('不存在'), isEmpty);
    });

    test('新事件带 operator_id 审计字段', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProductWithPackaging(
        name: '中华（烟）',
        forms: _cigaretteTree,
        operatorId: '张三',
      );
      final form = _formNamed(
        repository.productDetail(product.productId)!,
        '条',
      );
      repository.updatePackagingForm(
        formId: form.formId,
        name: '条装',
        operatorId: '李四',
      );
      final events = store.eventsForDevice('device-test');
      expect(
        events
            .where((e) => e.type == 'packaging.form.created')
            .every((e) => e.payload['operator_id'] == '张三'),
        isTrue,
      );
      expect(
        events
            .lastWhere((e) => e.type == 'packaging.form.updated')
            .payload['operator_id'],
        '李四',
      );
    });
  });

  group('期初库存按叶件数', () {
    test('initialStock 写 stock.moved 且带叶形态快照', () {
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      final repository = _repositoryFor(store);
      final product = repository.createProductWithPackaging(
        name: '中华（烟）',
        forms: _cigaretteTree,
        initialStock: 2000,
      );
      expect(repository.stockForProduct(product.productId), 2000);
      final moved = store
          .eventsForDevice('device-test')
          .lastWhere((e) => e.type == 'stock.moved');
      expect(moved.payload['leaf_qty_snapshot'], 1);
      expect(moved.payload['leaf_qty'], 2000);
      expect(moved.payload['form_name_snapshot'], '支');
      expect(moved.payload['form_path_snapshot'], ['条', '盒', '支']);
    });
  });
}
