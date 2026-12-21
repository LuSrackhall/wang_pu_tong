import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

final DateTime _base = DateTime.utc(2026, 5, 1, 9);

Map<String, Object?> _productPayload(String productId) => <String, Object?>{
  'product_id': productId,
  'sku': 'SKU-$productId',
  'name': '测试货品',
  'category': '食品',
  'unit': '个',
  'initial_price': 10,
};

Map<String, Object?> _formPayload(
  String formId,
  String productId,
  String name,
) => <String, Object?>{
  'form_id': formId,
  'product_id': productId,
  'name': name,
  'initial_price': 1,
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
  required num delta,
  required String formId,
  required String formName,
  required List<String> formPath,
  required int leafQtySnapshot,
  required num leafQty,
}) => <String, Object?>{
  'movement_id': movementId,
  'product_id': productId,
  'direction': direction,
  'qty': qty,
  'delta': delta,
  'reason': 'test',
  'reference': 'ref-$movementId',
  'form_id': formId,
  'form_name_snapshot': formName,
  'form_path_snapshot': formPath,
  'leaf_qty_snapshot': leafQtySnapshot,
  'leaf_qty': leafQty,
};

LedgerEvent _append(
  SqliteEventStore store,
  String type,
  Map<String, Object?> payload,
  int index,
) {
  return store.appendNew(
    storeId: 'store-1',
    deviceId: 'device-a',
    type: type,
    payload: payload,
    now: _base.add(Duration(seconds: index)),
  );
}

void main() {
  test('ledgerSchemaVersion 升到 4，全新库直接具备包装投影表', () {
    expect(ledgerSchemaVersion, 4);
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final eventStore = SqliteEventStore(db);
    addTearDown(eventStore.close);
    SqliteProjectionStore(eventStore);
    expect(db.userVersion, 4);

    final names = db
        .select("SELECT name FROM sqlite_master WHERE type = 'table'")
        .map((row) => row['name'] as String)
        .toSet();
    expect(names, contains('projection_packaging_forms'));
    expect(names, contains('projection_packaging_edges'));
    expect(names, contains('projection_barcode_bindings'));

    final stockColumns = db
        .select('PRAGMA table_info(projection_stock_movements)')
        .map((row) => row['name'] as String)
        .toSet();
    expect(stockColumns, containsAll(<String>['form_id', 'leaf_qty']));
  });

  test('v3 → v4 迁移给既有投影表加列并保留数据，新表可建', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateLedgerDatabase(db, targetVersion: 3);
    expect(db.userVersion, 3);

    db.execute(
      'CREATE TABLE projection_price_history (event_id TEXT PRIMARY KEY, product_id TEXT)',
    );
    db.execute(
      'CREATE TABLE projection_stock_movements (event_id TEXT PRIMARY KEY, product_id TEXT)',
    );
    db.execute(
      "INSERT INTO projection_price_history (event_id, product_id) VALUES ('e1', 'p1')",
    );

    migrateLedgerDatabase(db);
    expect(db.userVersion, 4);

    final priceColumns = db
        .select('PRAGMA table_info(projection_price_history)')
        .map((row) => row['name'] as String)
        .toSet();
    expect(priceColumns, contains('form_id'));
    final stockColumns = db
        .select('PRAGMA table_info(projection_stock_movements)')
        .map((row) => row['name'] as String)
        .toSet();
    expect(
      stockColumns,
      containsAll(<String>[
        'form_id',
        'form_name_snapshot',
        'form_path_snapshot_json',
        'leaf_qty_snapshot',
        'leaf_qty',
      ]),
    );
    expect(
      db
          .select('SELECT COUNT(*) AS total FROM projection_price_history')
          .first['total'],
      1,
    );
    // 重复迁移是安全的。
    migrateLedgerDatabase(db);
    expect(db.userVersion, 4);
  });

  test('rebuild 物化 packaging forms/edges/bindings 与 stock 快照列', () {
    final eventStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(eventStore.close);

    _append(eventStore, 'product.created', _productPayload('p1'), 1);
    _append(
      eventStore,
      'packaging.form.created',
      _formPayload('f-zhi', 'p1', '支'),
      2,
    );
    _append(
      eventStore,
      'packaging.form.created',
      _formPayload('f-he', 'p1', '盒'),
      3,
    );
    _append(
      eventStore,
      'packaging.form.created',
      _formPayload('f-tiao', 'p1', '条'),
      4,
    );
    _append(
      eventStore,
      'packaging.edge.created',
      _edgePayload('e1', 'f-he', 'f-zhi', 20),
      5,
    );
    _append(
      eventStore,
      'packaging.edge.created',
      _edgePayload('e2', 'f-tiao', 'f-he', 10),
      6,
    );
    _append(
      eventStore,
      'barcode.binding.created',
      _bindingPayload('b1', '690000', 'f-tiao'),
      7,
    );
    _append(
      eventStore,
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
      8,
    );

    final store = SqliteProjectionStore(eventStore);
    store.rebuild();
    expect(store.projection.products.leafQtyOf('f-tiao'), 200);

    final forms = store.packagingForms('p1');
    expect(forms, hasLength(3));
    expect(forms.map((row) => row['name']).toSet(), <String>{'支', '盒', '条'});
    final tiao = forms.firstWhere((row) => row['form_id'] == 'f-tiao');
    expect(tiao['price_cents'], 100);
    expect(tiao['active'], 1);

    final edges = store.packagingEdges('p1');
    expect(edges, hasLength(2));
    expect(edges.map((row) => row['qty']).toSet(), <Object?>{20, 10});

    final bindings = store.barcodeBindings();
    expect(bindings, hasLength(1));
    expect(bindings.single['barcode'], '690000');

    final movement = store.stockMovements('p1').single;
    expect(movement['form_id'], 'f-tiao');
    expect(movement['form_name_snapshot'], '条');
    expect(movement['leaf_qty_snapshot'], 200);
    expect(movement['leaf_qty'], 2000);
    expect(movement['delta'], 2000);
    expect(store.stockFor('p1'), 2000);
  });

  test('包装形态快照 restore 一致（snapshot schema v3）', () {
    final eventStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(eventStore.close);
    _append(eventStore, 'product.created', _productPayload('p1'), 1);
    _append(
      eventStore,
      'packaging.form.created',
      _formPayload('f1', 'p1', '盒'),
      2,
    );
    _append(
      eventStore,
      'packaging.form.created',
      _formPayload('f2', 'p1', '支'),
      3,
    );
    _append(
      eventStore,
      'packaging.edge.created',
      _edgePayload('e1', 'f1', 'f2', 20),
      4,
    );

    final store = SqliteProjectionStore(eventStore);
    final first = store.rebuild();
    final hash = first.snapshot().contentHash;

    final restoredStore = SqliteProjectionStore(eventStore);
    final restored = restoredStore.restore();
    expect(restored.snapshot().contentHash, hash);
    expect(restored.products.leafQtyOf('f1'), 20);
    expect(restoredStore.packagingForms('p1'), hasLength(2));
    expect(restoredStore.packagingEdges('p1'), hasLength(1));
  });

  test('旧 v2 快照无效 → 全量 rebuild（快照 schema 3 为当前）', () {
    final eventStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(eventStore.close);
    _append(eventStore, 'product.created', _productPayload('p1'), 1);
    _append(
      eventStore,
      'packaging.form.created',
      _formPayload('f1', 'p1', '盒'),
      2,
    );

    final store = SqliteProjectionStore(eventStore);
    store.rebuild();
    eventStore.saveSnapshot(
      snapshotId: 'old-v2',
      projection: SqliteProjectionStore.projectionName,
      watermark: Hlc(
        physical: DateTime.utc(2030).millisecondsSinceEpoch,
        logical: 0,
        deviceId: 'device-a',
      ),
      vector: <String, int>{'device-a': 2},
      schemaVersion: 2,
      contentHash: 'legacy',
      state: <String, Object?>{'bogus': true},
    );
    final restored = SqliteProjectionStore(eventStore).restore();
    expect(restored.appliedEventCount, 2);
    expect(restored.products.leafQtyOf('f1'), 1);
  });

  test('旧 ProductRecord 单形态在 SQLite 物化为 legacy 形态', () {
    final eventStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(eventStore.close);
    _append(eventStore, 'product.created', _productPayload('p1'), 1);

    final store = SqliteProjectionStore(eventStore);
    store.rebuild();
    final forms = store.packagingForms('p1');
    expect(forms, hasLength(1));
    expect(forms.single['form_id'], 'legacy:form:p1');
    expect(forms.single['name'], '个');
    expect(store.barcodeBindings().single['binding_id'], 'legacy:binding:p1');
  });
}
