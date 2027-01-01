import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/updates/application/update_busy_gate.dart';
import '../features/updates/application/update_check_scheduler.dart';
import '../features/updates/application/update_download_controller.dart';
import '../features/updates/application/update_install_controller.dart';
import '../features/updates/application/update_notice_controller.dart';
import '../features/updates/application/update_controller.dart';
import '../features/updates/application/update_service.dart';
import '../features/updates/domain/release_info.dart';

/// 自动更新检查挂载点（RK-06）：在 `ProviderScope` 内启动调度器、桥接提醒、
/// 监听应用前后台生命周期；仅 Android 启动 Timer，非 Android 不启动自动检查，
/// dispose 时取消 Timer、流订阅并移除生命周期 observer。
class UpdateCheckBootstrap extends ConsumerStatefulWidget {
  const UpdateCheckBootstrap({
    super.key,
    required this.child,
    this.isAndroidOverride,
  });

  final Widget child;
  final bool? isAndroidOverride;

  @override
  ConsumerState<UpdateCheckBootstrap> createState() =>
      _UpdateCheckBootstrapState();
}

class _UpdateCheckBootstrapState extends ConsumerState<UpdateCheckBootstrap>
    with WidgetsBindingObserver {
  StreamSubscription<UpdateCheckResult>? _resultsSubscription;
  UpdateCheckScheduler? _scheduler;
  String? _autoInstallKey;

  bool get _isAndroid =>
      widget.isAndroidOverride ?? ref.read(updateFeatureIsAndroidProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncForegroundFromBinding();
    final UpdateCheckScheduler scheduler = ref.read(
      updateCheckSchedulerProvider,
    );
    _scheduler = scheduler;
    if (_isAndroid) {
      _resultsSubscription = scheduler.results.listen((
        UpdateCheckResult result,
      ) {
        if (!mounted) {
          return;
        }
        unawaited(
          ref
              .read(updateNoticeControllerProvider.notifier)
              .considerResult(result),
        );
      });
      unawaited(scheduler.start());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool foreground = state == AppLifecycleState.resumed;
    if (!mounted) {
      return;
    }
    ref.read(appForegroundProvider.notifier).setForeground(foreground);
    if (foreground && _isAndroid) {
      unawaited(
        ref.read(updateNoticeControllerProvider.notifier).reevaluateNow(),
      );
      unawaited(
        ref
            .read(updateDownloadControllerProvider.notifier)
            .tryStartAutoDownload(),
      );
      unawaited(_maybeAutoInstall());
    }
  }

  /// 自动下载校验通过（ready）且当前闲时，自动接续防降级 → 授权引导 → 备份 → 安装链。
  /// 非 Android 不触发；忙时延后到下一次回到闲时再触发；同一份下载只自动触发一次。
  Future<void> _maybeAutoInstall() async {
    if (!_isAndroid || !mounted) {
      return;
    }
    final UpdateDownloadState download = ref.read(
      updateDownloadControllerProvider,
    );
    if (download.status != UpdateDownloadStatus.ready) {
      return;
    }
    final String? path = download.downloadedFilePath;
    final ReleaseInfo? release = download.release;
    if (path == null || path.isEmpty || release == null) {
      return;
    }
    final String key = '${release.tagName}|$path';
    if (_autoInstallKey == key) {
      return;
    }
    if (!ref.read(updateBusyGateProvider).isIdleNow()) {
      return;
    }
    _autoInstallKey = key;
    await ref.read(updateInstallerControllerProvider.future);
    if (!mounted) {
      return;
    }
    await ref
        .read(updateInstallerControllerProvider.notifier)
        .installLatest(release);
  }

  void _syncForegroundFromBinding() {
    final AppLifecycleState? lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null) {
      ref
          .read(appForegroundProvider.notifier)
          .setForeground(lifecycle == AppLifecycleState.resumed);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_resultsSubscription?.cancel());
    _resultsSubscription = null;
    _scheduler?.stop();
    _scheduler = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 在 ProviderScope 内 watch 调度器，确保调度器随根组件挂载而存在。
    ref.watch(updateCheckSchedulerProvider);
    if (_isAndroid) {
      // 手动检查（UpdateController.refresh）结果桥接到非模态提醒；放在 widget 层监听，
      // 避免控制器 build 期间监听异步 provider 造成重建打断进行中的状态写入。
      ref.listen<UpdateIdleEnvironment>(updateIdleEnvironmentProvider, (
        UpdateIdleEnvironment? previous,
        UpdateIdleEnvironment next,
      ) {
        if (next.isIdleNow && previous?.isIdleNow != true) {
          unawaited(
            ref.read(updateNoticeControllerProvider.notifier).reevaluateNow(),
          );
          unawaited(
            ref
                .read(updateDownloadControllerProvider.notifier)
                .tryStartAutoDownload(),
          );
          unawaited(_maybeAutoInstall());
        }
      });
      ref.listen<UpdateDownloadState>(updateDownloadControllerProvider, (
        UpdateDownloadState? previous,
        UpdateDownloadState next,
      ) {
        if (next.status == UpdateDownloadStatus.ready &&
            previous?.status != UpdateDownloadStatus.ready) {
          unawaited(_maybeAutoInstall());
        }
      });
      ref.listen<AsyncValue<UpdateViewState>>(updateControllerProvider, (
        AsyncValue<UpdateViewState>? previous,
        AsyncValue<UpdateViewState> next,
      ) {
        final UpdateCheckResult? result = next.value?.result;
        if (result != null) {
          unawaited(
            ref
                .read(updateNoticeControllerProvider.notifier)
                .considerResult(result),
          );
        }
      });
    }
    return widget.child;
  }
}
