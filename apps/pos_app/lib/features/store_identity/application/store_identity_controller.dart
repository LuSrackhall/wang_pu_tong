import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../../../app/ledger/ledger_providers.dart';
import '../../pairing/application/pairing_controller.dart';
import '../../settings/application/store_role_controller.dart';
import '../data/store_identity_service.dart';
import 'store_identity_providers.dart';

/// 店铺身份操作控制器：建店、入店并刷新依赖该身份的仓储。
class StoreIdentityController extends AsyncNotifier<StoreIdentity> {
  @override
  Future<StoreIdentity> build() {
    return ref.watch(storeIdentityProvider.future);
  }

  /// 显式创建新店铺（仅空账本允许）。
  Future<StoreIdentity> createStore() {
    return _apply((StoreIdentityService service) => service.createStore());
  }

  /// 加入店主机提供的店铺（仅空账本允许）。
  Future<StoreIdentity> joinStore(String storeId) {
    final String normalized = _extractStoreId(storeId);
    return _apply(
      (StoreIdentityService service) => service.joinStore(normalized),
    );
  }

  Future<StoreIdentity> _apply(
    StoreIdentity Function(StoreIdentityService service) action,
  ) async {
    final service = ref.read(storeIdentityServiceProvider);
    final eventStore = await ref.read(eventStoreProvider.future);
    service.ensureInitialized(eventStore);
    final StoreIdentity identity = action(service);
    ref.invalidate(storeIdentityProvider);
    ref.invalidate(pairingRepositoryProvider);
    ref.invalidate(storeConfigRepositoryProvider);
    return identity;
  }

  /// 接受配对邀请码或裸店铺 ID，提取真实店铺 ID。
  static String _extractStoreId(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.startsWith('${PairingInvite.scheme}:')) {
      try {
        return PairingInvite.parse(trimmed).storeId;
      } on PairingException catch (error) {
        throw StoreIdentityException('配对邀请码无效：${error.message}');
      }
    }
    return trimmed;
  }
}

final storeIdentityControllerProvider =
    AsyncNotifierProvider<StoreIdentityController, StoreIdentity>(
      StoreIdentityController.new,
      retry: (int retryCount, Object error) => null,
    );
