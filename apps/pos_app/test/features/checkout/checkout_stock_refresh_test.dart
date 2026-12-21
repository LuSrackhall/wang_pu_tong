import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/application/checkout_controller.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';
import 'package:pos_app/features/stock/application/stock_controller.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';

void main() {
  test('结账后库存 Provider 重新读取并显示扣减后的库存', () async {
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
      initialStock: 0,
    );
    final stockRepository = await container.read(
      stockRepositoryProvider.future,
    );
    final stockUnit = stockRepository.createStockUnit(
      productId: product.productId,
      barcode: '6901234567890',
      unit: '瓶',
      priceCents: 350,
    );
    stockRepository.recordMovement(
      stockUnitId: stockUnit.stockUnitId,
      direction: StockDirection.inbound,
      qty: 1,
      operatorId: '店员',
      authorizedBy: '店长',
    );
    final shiftRepository = await container.read(
      shiftRepositoryProvider.future,
    );
    shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));

    final before = await container.read(stockProvider.future);
    expect(before.single.quantity, 1);

    await container.read(checkoutControllerProvider.future);
    final controller = container.read(checkoutControllerProvider.notifier);
    await controller.addStockUnit(stockUnit);
    await controller.checkout(
      operatorId: '店员',
      payments: <CheckoutPayment>[
        CheckoutPayment(
          method: PaymentMethods.cash,
          amount: Money.fromYuan(3.5),
        ),
      ],
    );

    final after = await container.read(stockProvider.future);
    expect(after.single.quantity, 0);
  });
}
