import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/update_settings_store.dart';
import '../domain/release_info.dart';
import '../platform/android_update_bridge.dart';
import 'update_busy_gate.dart';
import 'update_controller.dart';
import 'update_download_controller.dart';
import 'update_service.dart';

/// 非模态更新提醒内容（BR-003 / AC-003）。
class UpdateNoticeState {
  const UpdateNoticeState({required this.tag, required this.release});

  final String tag;
  final ReleaseInfo release;
}

/// 非模态更新提醒控制器。
///
/// - 仅在 Android 生效；非 Android `build` 提前返回，不 watch 忙时门或存储，零副作用（BR-004 / AC-004）。
/// - 只有闲时（`isIdleNow`：前台且三忙态均否）才展示/刷新；忙时缓存候选，延后到闲时再显示。
/// - `ignoredTag == release.tagName` 或 `snoozedUntil` 未过期时不提醒。
/// - 「稍后」写 `snoozedUntil = now + 24h` 并隐藏；「忽略」写 `ignoredTag` 并隐藏，不弹阻塞对话框。
class UpdateNoticeController extends Notifier<UpdateNoticeState?> {
  UpdateNoticeController({
    bool? isAndroid,
    this.snoozeDuration = const Duration(hours: 24),
  }) : _isAndroidOverride = isAndroid;

  final bool? _isAndroidOverride;

  /// 「稍后」时长，默认 24 小时（BR-003 / OQ-026）。
  final Duration snoozeDuration;

  bool get _isAndroid =>
      _isAndroidOverride ?? ref.read(updateFeatureIsAndroidProvider);

  UpdateNoticeState? _notice;

  /// 当前非模态提醒的同步快照（供调用方与单测确定性读取）。
  UpdateNoticeState? get currentNotice => _notice;
  ReleaseInfo? _candidate;
  bool _disposed = false;

  @override
  UpdateNoticeState? build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    // 不在 build 内订阅可变 provider，避免依赖变化触发控制器重建打断在途写入。
    // 闲时恢复重评估由 UpdateCheckBootstrap 监听 updateIdleEnvironmentProvider 驱动。
    return _isAndroid ? _notice : null;
  }

  DateTime _now() => ref.read(updateNoticeClockProvider)().toUtc();

  Future<void> _onEnvironmentChanged(UpdateIdleEnvironment environment) async {
    final ReleaseInfo? candidate = _candidate;
    if (candidate == null) {
      return;
    }
    if (!environment.isIdleNow) {
      // 忙时延后：若当前展示的正是该候选则不主动撤回（保持非模态已有提示稳定），不刷新新候选。
      return;
    }
    final UpdateSettings settings = await ref
        .read(updateSettingsStoreProvider)
        .read();
    if (_disposed) {
      return;
    }
    if (_isSuppressed(settings, candidate.tagName)) {
      _clearCandidateIfTag(candidate.tagName);
      return;
    }
    _publish(candidate);
    unawaited(_triggerAutoDownload(candidate));
  }

  /// 处理一次检查结果（自动或手动）：闲时产出提醒，忙时缓存候选待闲时展示。
  Future<void> considerResult(UpdateCheckResult result) async {
    if (!_isAndroid || !result.updateAvailable || result.latest == null) {
      return;
    }
    final ReleaseInfo release = result.latest!;
    final UpdateSettings settings = await ref
        .read(updateSettingsStoreProvider)
        .read();
    if (_disposed) {
      return;
    }
    if (_isSuppressed(settings, release.tagName)) {
      _clearCandidateIfTag(release.tagName);
      return;
    }
    _candidate = release;
    if (_isCurrentlyIdle()) {
      _publish(release);
      unawaited(_triggerAutoDownload(release));
    }
  }

  Future<void> _triggerAutoDownload(ReleaseInfo release) async {
    if (_disposed || !_isAndroid) {
      return;
    }
    final AndroidUpdateBridge bridge;
    final List<String> abis;
    try {
      bridge = ref.read(androidUpdateBridgeProvider);
      abis = await bridge.getDeviceAbis();
    } on AndroidUpdateBridgeException {
      return;
    }
    if (_disposed) {
      return;
    }
    await ref
        .read(updateDownloadControllerProvider.notifier)
        .considerCandidate(
          UpdateDownloadCandidate(release: release, abis: abis),
        );
  }

  bool _isCurrentlyIdle() => ref.read(updateBusyGateProvider).isIdleNow();

  bool _isSuppressed(UpdateSettings settings, String tagName) {
    if (settings.ignoredTag == tagName) {
      return true;
    }
    final DateTime? snoozedUntil = settings.snoozedUntil;
    if (snoozedUntil != null && snoozedUntil.toUtc().isAfter(_now())) {
      return true;
    }
    return false;
  }

  void _publish(ReleaseInfo release) {
    final UpdateNoticeState next = UpdateNoticeState(
      tag: release.tagName,
      release: release,
    );
    _candidate = release;
    _notice = next;
    state = next;
  }

  void _clearCandidateIfTag(String tagName) {
    if (_candidate?.tagName == tagName) {
      _candidate = null;
    }
    if (_notice?.tag == tagName) {
      _notice = null;
      state = null;
    }
  }

  /// 「稍后」：持久化 `snoozedUntil = now + 24h` 并隐藏提醒，不弹窗。
  Future<void> snooze() async {
    if (!_isAndroid) {
      return;
    }
    final DateTime until = _now().add(snoozeDuration);
    final UpdateSettingsStore store = ref.read(updateSettingsStoreProvider);
    final UpdateSettings settings = await store.read();
    await store.write(settings.copyWith(snoozedUntil: until));
    if (_disposed) {
      return;
    }
    _candidate = null;
    _notice = null;
    state = null;
  }

  /// 「忽略」：持久化 `ignoredTag = tag` 并隐藏提醒，不弹窗。
  Future<void> ignore() async {
    if (!_isAndroid) {
      return;
    }
    final String? tag = _notice?.tag ?? _candidate?.tagName;
    final UpdateSettingsStore store = ref.read(updateSettingsStoreProvider);
    final UpdateSettings settings = await store.read();
    if (tag != null) {
      await store.write(settings.copyWith(ignoredTag: tag));
    }
    if (_disposed) {
      return;
    }
    _candidate = null;
    _notice = null;
    state = null;
  }

  /// 收起当前 banner（例如点击「查看」跳转更新页时调用），不清除稍后/忽略持久化设置。
  void dismissBanner() {
    _notice = null;
    state = null;
  }

  /// 供测试与外部直接触发环境重评估（例如应用从后台回到前台）。
  Future<void> reevaluateNow() async {
    await _onEnvironmentChanged((
      isForeground: true,
      isBusy: !ref.read(updateBusyGateProvider).isIdleNow(),
      isIdleNow: ref.read(updateBusyGateProvider).isIdleNow(),
    ));
  }
}

/// 提醒时钟，便于测试注入固定时间。
final updateNoticeClockProvider = Provider<DateTime Function()>(
  (Ref ref) => DateTime.now,
);

final updateNoticeControllerProvider =
    NotifierProvider<UpdateNoticeController, UpdateNoticeState?>(
      UpdateNoticeController.new,
    );
