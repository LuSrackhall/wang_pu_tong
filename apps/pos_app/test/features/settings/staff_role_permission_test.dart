import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/application/checkout_controller.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/returns/data/returns_repository.dart';
import 'package:pos_app/features/returns/domain/return_models.dart';
import 'package:pos_app/features/settings/domain/staff_role.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';

void main() {
  test('店员角色不可改价（即使管理授权码正确）', () async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    final container = ProviderContainer(
      overrides: [eventStoreProvider.overrideWith((Ref ref) async => store)],
    );
    addTearDown(() {
      container.dispose();
      store.database.dispose();
    });

    final productRepository = await container.read(
      productRepositoryProvider.future,
    );
    final product = productRepository.createProduct(
      sku: '6901234567890',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final checkoutRepository = await container.read(
      checkoutRepositoryProvider.future,
    );
    checkoutRepository.setManagerPin('8888');
    CheckoutPermissions(store).setStaffRole(StaffRole.clerk);

    await container.read(checkoutControllerProvider.future);
    final controller = container.read(checkoutControllerProvider.notifier);
    await controller.addStockUnit(product);

    await expectLater(
      controller.overridePrice(
        productId: product.productId,
        newPrice: Money.fromYuan(1),
        operatorId: '店长',
        authorizationCode: '8888',
      ),
      throwsA(
        isA<CheckoutException>().having(
          (CheckoutException error) => error.message,
          'message',
          contains('无改价权限'),
        ),
      ),
    );
  });

  test('店员角色不可退货', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    final returns = ReturnsRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    CheckoutPermissions(store).setStaffRole(StaffRole.clerk);

    expect(
      () => returns.commitReturn(
        saleId: 'sale-x',
        quantities: const <String, num>{},
        refundMethod: 'cash',
        reason: '退货',
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      ),
      throwsA(
        isA<ReturnsException>().having(
          (ReturnsException error) => error.message,
          'message',
          contains('无退货权限'),
        ),
      ),
    );
  });

  test('店员角色可日常拆箱（只留操作人，无需授权人/管理授权码）', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    final products = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    final stock = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    final product = products.createProduct(
      sku: 'SKU-UNPACK',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    final source = stock.createStockUnit(
      productId: product.productId,
      barcode: 'BC-BOX-CLERK',
      unit: '箱',
      priceCents: 3500,
    );
    final target = stock.createStockUnit(
      productId: product.productId,
      barcode: 'BC-BOTTLE-CLERK',
      unit: '瓶',
      priceCents: 350,
    );
    stock.createStockUnitPair(
      sourceStockUnitId: source.stockUnitId,
      targetStockUnitId: target.stockUnitId,
      operatorId: '店员',
    );
    stock.recordMovement(
      stockUnitId: source.stockUnitId,
      direction: StockDirection.inbound,
      qty: 2,
      operatorId: '店员',
      authorizedBy: '',
    );
    CheckoutPermissions(store).setStaffRole(StaffRole.clerk);

    final record = stock.recordStockUnpack(
      sourceStockUnitId: source.stockUnitId,
      targetStockUnitId: target.stockUnitId,
      actualQty: 1,
      operatorId: '店员',
    );

    expect(record.operatorId, '店员');
    expect(record.authorizedBy, '');
    expect(stock.stockItem(source.stockUnitId)!.quantity, 1);
  });

  test('店员角色不可盘点', () {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    final products = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    final stock = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    final product = products.createProduct(
      sku: 'SKU-001',
      name: '可口可乐',
      category: '饮料',
      unit: '瓶',
      initialPrice: Money.fromYuan(3.5),
    );
    CheckoutPermissions(store).setStaffRole(StaffRole.clerk);
    final stockUnit = products
        .listStockUnits()
        .where((StockUnitRecord unit) => unit.productId == product.productId)
        .single;

    expect(
      () => stock.recordMovement(
        stockUnitId: stockUnit.stockUnitId,
        direction: StockDirection.stocktake,
        qty: 5,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      ),
      throwsA(
        isA<StockPermissionException>().having(
          (StockPermissionException error) => error.message,
          'message',
          contains('无盘点权限'),
        ),
      ),
    );
  });
}
