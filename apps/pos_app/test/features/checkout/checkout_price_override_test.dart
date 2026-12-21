import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/application/checkout_controller.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';

void main() {
  test('收银台本单优惠价只作用于本单，不写商品价格历史', () async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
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
      initialStock: 1,
    );
    final shiftRepository = await container.read(
      shiftRepositoryProvider.future,
    );
    shiftRepository.openShift(operatorId: '店员', openingCash: Money.fromYuan(0));

    await container.read(checkoutControllerProvider.future);
    final controller = container.read(checkoutControllerProvider.notifier);
    await controller.addProduct(product);
    await controller.overridePrice(
      productId: product.productId,
      newPrice: Money.fromYuan(3),
      operatorId: '店主',
      authorizationCode: '8888',
    );

    final line = container
        .read(checkoutControllerProvider)
        .value!
        .cart
        .lines
        .single;
    expect(line.unitPrice, Money.fromYuan(3));
    expect(line.originalPrice, Money.fromYuan(3.5));
    expect(line.priceOverriddenBy, '店主');
    expect(productRepository.priceHistory(product.productId), isEmpty);
    expect(
      productRepository.productDetail(product.productId)!.product.currentPrice,
      Money.fromYuan(3.5),
    );
    expect(
      store.latest().where(
        (LedgerEvent event) => event.type == 'price.changed',
      ),
      isEmpty,
    );

    await controller.checkout(
      operatorId: '店员',
      payments: <CheckoutPayment>[
        CheckoutPayment(method: PaymentMethods.cash, amount: Money.fromYuan(3)),
      ],
    );

    final sale = store.latest().firstWhere(
      (LedgerEvent event) => event.type == 'sale.committed',
    );
    final saleLine =
        (sale.payload['lines']! as List<Object?>).single!
            as Map<String, Object?>;
    expect(saleLine['unit_price'], 3);
    final override = saleLine['price_override']! as Map<String, Object?>;
    expect(override['original_price'], 3.5);
    expect(override['authorized_by'], '店主');
    expect(productRepository.priceHistory(product.productId), isEmpty);
  });
}
