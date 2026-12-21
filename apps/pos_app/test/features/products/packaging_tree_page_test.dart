// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/packaging_tree_page.dart';

void main() {
  late SqliteEventStore store;
  late ProductRepository repository;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    repository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 1, 2, 3, 4),
    );
  });

  testWidgets('包装形态页显示包装树摘要、叶子与结构校验入口', (WidgetTester tester) async {
    final product = repository.createProductWithPackaging(
      name: '中华（烟）',
      forms: <PackagingFormDraft>[
        PackagingFormDraft(
          name: '条',
          initialPrice: Money.fromYuan(700),
          barcodes: <String>['690001'],
        ),
        PackagingFormDraft(
          name: '盒',
          initialPrice: Money.fromYuan(70),
          parentIndex: 0,
          qty: 10,
        ),
        PackagingFormDraft(
          name: '支',
          initialPrice: Money.fromYuan(3.5),
          parentIndex: 1,
          qty: 20,
        ),
      ],
    );
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          productRepositoryProvider.overrideWith((Ref ref) async => repository),
        ],
        child: MaterialApp(
          home: PackagingTreePage(productId: product.productId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1 条 = 10 盒 = 200 支'), findsOneWidget);
    expect(find.text('叶（最小可售形态）'), findsOneWidget);
    expect(find.text('条'), findsWidgets);

    final form = repository
        .productDetail(product.productId)!
        .forms
        .firstWhere((form) => form.name == '盒');
    await tester.tap(
      find.byKey(ValueKey<String>('packaging-add-binding-${form.formId}')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('packaging-dialog-input')),
      '690002-ALT',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('packaging-dialog-confirm')),
    );
    await tester.pumpAndSettle();

    expect(repository.barcodeCandidates('690002-ALT'), hasLength(1));
  });
}
