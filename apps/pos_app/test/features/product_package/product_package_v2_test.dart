import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/product_package/domain/product_package_v2.dart';
import 'package:pos_app/features/products/data/product_repository.dart';

ProductRepository _repositoryFor(SqliteEventStore store) {
  return ProductRepository(
    eventStore: store,
    projectionStore: SqliteProjectionStore(store),
    storeId: 'store-test',
    deviceId: 'device-test',
    clock: () => DateTime.utc(2026, 1, 2, 3, 4),
  );
}

void main() {
  test('v2 商品档案包 CSV 导出 → 导入 往返（烟树）', () {
    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    final source = _repositoryFor(sourceStore);
    source.createProductWithPackaging(
      name: '中华（烟）',
      category: '烟',
      forms: <PackagingFormDraft>[
        PackagingFormDraft(
          name: '条',
          initialPrice: Money.fromYuan(700),
          barcodes: <String>['690001', '690001-alt'],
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
      ],
    );
    final details = <ProductDetail>[
      source.productDetail(source.listProducts().single.productId)!,
    ];
    final export = buildProductPackageV2Export(details);

    expect(export.formCount, 3);
    expect(
      export.csv.replaceFirst('\uFEFF', '').split('\r\n').first,
      productPackageV2CsvHeader,
    );
    expect(export.csv, contains('条/盒/支'));

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    final target = _repositoryFor(targetStore);
    final result = importProductPackageV2Csv(
      csv: export.csv,
      repository: target,
    );

    expect(result.createdCount, 1);
    expect(result.formCount, 3);
    expect(result.edgeCount, 2);
    expect(result.bindingCount, 4);

    final imported = target.listProducts().single;
    final detail = target.productDetail(imported.productId)!;
    expect(detail.forms.map((f) => f.name).toSet(), {'条', '盒', '支'});
    final strip = detail.forms.firstWhere((f) => f.name == '条');
    expect(target.leafQtyOf(strip.formId), 200);
    expect(strip.price, Money.fromYuan(700));
    expect(
      detail.bindings
          .where((b) => b.formId == strip.formId && !b.removed)
          .map((b) => b.barcode)
          .toSet(),
      {'690001', '690001-alt'},
    );
  });

  test('v2 CSV 覆盖 水树 1 箱 = 12 排 = 6 瓶', () {
    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    final source = _repositoryFor(sourceStore);
    source.createProductWithPackaging(
      name: '娃哈哈（水）',
      forms: <PackagingFormDraft>[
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
      ],
    );
    final export = buildProductPackageV2Export(<ProductDetail>[
      source.productDetail(source.listProducts().single.productId)!,
    ]);
    final target = _repositoryFor(
      SqliteEventStore(openInMemoryLedgerDatabase()),
    );
    importProductPackageV2Csv(csv: export.csv, repository: target);
    final detail = target.productDetail(
      target.listProducts().single.productId,
    )!;
    expect(
      target.leafQtyOf(detail.forms.firstWhere((f) => f.name == '箱').formId),
      72,
    );
  });
}
