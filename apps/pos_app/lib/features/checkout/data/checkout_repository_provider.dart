import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/ledger/ledger_providers.dart';
import 'checkout_repository.dart';

/// 应用账本上的收银仓储。
///
/// 与商品模块共用 [eventStoreProvider] 的同一个账本连接；所有收银数据
/// 直接写入本地 SQLite，断网不影响收银流程。
final checkoutRepositoryProvider = FutureProvider<CheckoutRepository>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return CheckoutRepository.open(eventStore);
}, retry: (int retryCount, Object error) => null);
