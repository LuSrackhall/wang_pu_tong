import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/ledger/ledger_providers.dart';
import '../data/store_identity_service.dart';

/// 店铺身份服务（进程内单例，负责建店/入店的持久化）。
final storeIdentityServiceProvider = Provider<StoreIdentityService>(
  (Ref ref) => StoreIdentityService(),
);

/// 当前店铺身份：首次读取时自动建店或标记历史 local-store 账本。
final storeIdentityProvider = FutureProvider<StoreIdentity>((Ref ref) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return ref.watch(storeIdentityServiceProvider).ensureInitialized(eventStore);
});
