import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/ledger/ledger_providers.dart';
import 'returns_repository.dart';

/// 应用账本上的退货与冲正仓储。
///
/// 与收银、商品等功能共用 [eventStoreProvider] 的同一个账本连接；
/// 应用重启后从事件账本重建投影，退货与冲正记录不会丢失。
final returnsRepositoryProvider = FutureProvider<ReturnsRepository>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return ReturnsRepository.open(eventStore);
});
