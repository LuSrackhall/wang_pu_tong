import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/returns/data/returns_repository_provider.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';

void main() {
  test('多个仓储 Provider 共享同一个 SqliteEventStore 实例', () async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    var created = 0;
    final container = ProviderContainer(
      overrides: [
        eventStoreProvider.overrideWith((Ref ref) async {
          created++;
          return store;
        }),
      ],
    );
    addTearDown(() {
      container.dispose();
      store.database.dispose();
    });

    await container.read(productRepositoryProvider.future);
    await container.read(checkoutRepositoryProvider.future);
    await container.read(stockRepositoryProvider.future);
    await container.read(returnsRepositoryProvider.future);

    expect(created, 1);
    expect(
      identical(await container.read(eventStoreProvider.future), store),
      isTrue,
    );
  });
}
