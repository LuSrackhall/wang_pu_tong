import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../checkout/application/checkout_controller.dart';
import '../../sync/application/sync_status_controller.dart';

/// 平台判定单一注入点（测试可覆写为 true / false 模拟 Android 或非 Android）。
final isAndroidPlatformProvider = Provider<bool>(
  (Ref ref) => Platform.isAndroid,
);

/// 当前平台是否启用 Android 自动更新（测试可覆写；默认跟随 [isAndroidPlatformProvider]）。
final updateFeatureIsAndroidProvider = Provider<bool>(
  (Ref ref) => ref.watch(isAndroidPlatformProvider),
);

/// 前台闲时判定纯函数：应用在前台且三忙态均为否才算闲时（plan-review F2 / OQ-022）。
class UpdateIdlePolicy {
  const UpdateIdlePolicy._();

  static bool isIdleNow({required bool isForeground, required bool isBusy}) {
    return isForeground && !isBusy;
  }
}

/// 应用是否在前台（`AppLifecycleState.resumed`）。测试可直接覆写或通过
/// [AppForegroundNotifier.setLifecycleState] 驱动。
final appForegroundProvider = NotifierProvider<AppForegroundNotifier, bool>(
  AppForegroundNotifier.new,
);

class AppForegroundNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      final AppLifecycleState? lifecycle =
          WidgetsBinding.instance.lifecycleState;
      // lifecycle 尚未收到初始回调（null）时应用未进入后台，视为前台。
      return lifecycle == null || lifecycle == AppLifecycleState.resumed;
    } on Object {
      // 纯 Dart 单测（未初始化 WidgetsFlutterBinding）默认视为前台。
      return true;
    }
  }

  void setForeground(bool value) {
    state = value;
  }

  void setLifecycleState(AppLifecycleState lifecycleState) {
    state = lifecycleState == AppLifecycleState.resumed;
  }
}

/// 更新忙时门：购物车非空、结账中、同步中任一命中即忙；闲时另要求应用在前台。
class UpdateBusyGate {
  UpdateBusyGate({
    required bool Function() cartHasItems,
    required bool Function() checkoutInProgress,
    required bool Function() syncing,
    bool Function()? isForeground,
  }) : _cartHasItems = cartHasItems,
       _checkoutInProgress = checkoutInProgress,
       _syncing = syncing,
       _isForeground = isForeground ?? _defaultIsForeground;

  static bool _defaultIsForeground() {
    try {
      final AppLifecycleState? lifecycle =
          WidgetsBinding.instance.lifecycleState;
      // lifecycle 尚未收到初始回调（null）时应用未进入后台，视为前台。
      return lifecycle == null || lifecycle == AppLifecycleState.resumed;
    } on Object {
      return true;
    }
  }

  final bool Function() _cartHasItems;
  final bool Function() _checkoutInProgress;
  final bool Function() _syncing;
  final bool Function() _isForeground;

  /// 三忙态：购物车非空、结账中、同步中。
  bool isBusy() {
    return _cartHasItems() || _checkoutInProgress() || _syncing();
  }

  bool isForeground() => _isForeground();

  /// 闲时 = 前台且非忙时（OQ-022 / plan-review F2）。
  bool isIdleNow() {
    return UpdateIdlePolicy.isIdleNow(
      isForeground: isForeground(),
      isBusy: isBusy(),
    );
  }

  /// 在 widget 中 watch 三忙态（购物车非空 / 结账中 / 同步中）。
  static bool watchIsBusy(WidgetRef ref) {
    return watchCartHasItems(ref) ||
        ref.watch(checkoutInProgressProvider) ||
        watchSyncingPeers(ref);
  }

  static bool watchCartHasItems(WidgetRef ref) {
    return ref.watch(checkoutControllerProvider).value?.cart.isEmpty == false;
  }

  static bool watchSyncingPeers(WidgetRef ref) {
    return ref
            .watch(syncStatusControllerProvider)
            .value
            ?.syncingPeerIds
            .isNotEmpty ??
        false;
  }

  /// 在 widget 中 watch 闲时：前台（resumed）且三忙态均为否。
  static bool watchIsIdleNow(WidgetRef ref) {
    final bool foreground = ref.watch(appForegroundProvider);
    return UpdateIdlePolicy.isIdleNow(
      isForeground: foreground,
      isBusy: watchIsBusy(ref),
    );
  }
}

final updateBusyGateProvider = Provider<UpdateBusyGate>((Ref ref) {
  return UpdateBusyGate(
    cartHasItems: () =>
        ref.read(checkoutControllerProvider).value?.cart.isEmpty == false,
    checkoutInProgress: () => ref.read(checkoutInProgressProvider),
    syncing: () =>
        ref
            .read(syncStatusControllerProvider)
            .value
            ?.syncingPeerIds
            .isNotEmpty ??
        false,
  );
});

/// 响应式闲时环境快照（record 按值相等，避免无谓重建）。
typedef UpdateIdleEnvironment = ({
  bool isForeground,
  bool isBusy,
  bool isIdleNow,
});

final updateIdleEnvironmentProvider = Provider<UpdateIdleEnvironment>((
  Ref ref,
) {
  final bool busy =
      ref.watch(checkoutControllerProvider).value?.cart.isEmpty == false ||
      ref.watch(checkoutInProgressProvider) ||
      (ref
              .watch(syncStatusControllerProvider)
              .value
              ?.syncingPeerIds
              .isNotEmpty ??
          false);
  final bool foreground = ref.watch(appForegroundProvider);
  return (
    isForeground: foreground,
    isBusy: busy,
    isIdleNow: UpdateIdlePolicy.isIdleNow(
      isForeground: foreground,
      isBusy: busy,
    ),
  );
});
