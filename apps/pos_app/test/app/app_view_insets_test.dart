import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/app.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/backup/backup_passphrase_dialog.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';

void _useNegativeViewInsets(WidgetTester tester) {
  tester.view.physicalSize = const Size(402 * 3, 874 * 3);
  tester.view.devicePixelRatio = 3.0;
  tester.view.viewInsets = const FakeViewPadding(bottom: -100 * 3);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
}

Future<void> _pumpWangPuTongApp(WidgetTester tester) async {
  final store = SqliteEventStore(openInMemoryLedgerDatabase());
  addTearDown(store.database.dispose);
  final productRepository = ProductRepository(
    eventStore: store,
    projectionStore: SqliteProjectionStore(store),
    storeId: 'store-test',
    deviceId: 'device-test',
  );
  final checkoutRepository = CheckoutRepository(
    eventStore: store,
    localStore: CheckoutLocalStore(store.database),
    productRepository: productRepository,
    permissions: CheckoutPermissions(store),
    storeId: 'store-test',
    deviceId: 'device-test',
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async => store),
        productRepositoryProvider.overrideWith(
          (Ref ref) async => productRepository,
        ),
        checkoutRepositoryProvider.overrideWith(
          (Ref ref) async => checkoutRepository,
        ),
      ],
      child: const WangPuTongApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('负 viewInsets 进入应用后被钳制为非负', (WidgetTester tester) async {
    _useNegativeViewInsets(tester);
    await _pumpWangPuTongApp(tester);

    final BuildContext context = tester.element(find.text('购物车为空'));
    expect(MediaQuery.viewInsetsOf(context), EdgeInsets.zero);
    expect(tester.takeException(), isNull);
  });

  testWidgets('负 viewInsets 下打开 AlertDialog 不触发 padding.isNonNegative 断言', (
    WidgetTester tester,
  ) async {
    _useNegativeViewInsets(tester);
    await _pumpWangPuTongApp(tester);

    final BuildContext context = tester.element(find.text('购物车为空'));
    unawaited(
      showDialog<void>(
        context: context,
        builder: (BuildContext context) =>
            const AlertDialog(title: Text('测试对话框')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('测试对话框'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('负 viewInsets 下打开备份口令对话框不触发 padding.isNonNegative 断言', (
    WidgetTester tester,
  ) async {
    _useNegativeViewInsets(tester);
    await _pumpWangPuTongApp(tester);

    final BuildContext context = tester.element(find.text('购物车为空'));
    unawaited(showBackupPassphraseDialog(context, title: '设置备份密码'));
    await tester.pumpAndSettle();

    expect(find.text('设置备份密码'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
