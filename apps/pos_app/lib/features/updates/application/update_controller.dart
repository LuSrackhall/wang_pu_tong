import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/github_release_source.dart';
import '../data/update_relay_source.dart';
import '../data/update_settings_store.dart';
import '../domain/update_channel.dart';
import 'update_busy_gate.dart';
import 'update_install_controller.dart';
import 'update_service.dart';

/// 更新偏好存储。
final updateSettingsStoreProvider = Provider<UpdateSettingsStore>(
  (Ref ref) => FileUpdateSettingsStore(),
);

/// 更新 Release 数据源：Android 配置了中转地址时走中转，否则直连 GitHub。
final releaseSourceProvider = Provider<ReleaseSource>(
  (Ref ref) => createReleaseSource(),
);

/// 按平台与构建注入的中转地址选择数据源（支持测试注入参数）。
ReleaseSource createReleaseSource({
  String relayBaseUrl = const String.fromEnvironment('GC_UPDATE_RELAY_URL'),
  bool? isAndroid,
}) {
  final String trimmedRelayUrl = relayBaseUrl.trim();
  final bool android = isAndroid ?? Platform.isAndroid;
  if (android && trimmedRelayUrl.isNotEmpty) {
    return RelayReleaseSource(baseUrl: trimmedRelayUrl);
  }
  return GitHubReleaseSource();
}

/// 更新服务。
final updateServiceProvider = Provider<UpdateService>(
  (Ref ref) => UpdateService(
    source: ref.watch(releaseSourceProvider),
    settingsStore: ref.watch(updateSettingsStoreProvider),
  ),
);

/// 应用更新页状态。
class UpdateViewState {
  const UpdateViewState({
    required this.settings,
    this.result,
    this.busy = false,
    this.progress,
    this.message,
  });

  final UpdateSettings settings;
  final UpdateCheckResult? result;
  final bool busy;

  /// 下载进度 0.0～1.0；总大小未知时为 null。
  final double? progress;
  final String? message;

  UpdateViewState copyWith({
    UpdateSettings? settings,
    UpdateCheckResult? result,
    bool? busy,
    double? progress,
    String? message,
    bool clearResult = false,
    bool clearProgress = false,
    bool clearMessage = false,
  }) {
    return UpdateViewState(
      settings: settings ?? this.settings,
      result: clearResult ? null : (result ?? this.result),
      busy: busy ?? this.busy,
      progress: clearProgress ? null : (progress ?? this.progress),
      message: clearMessage ? null : (message ?? this.message),
    );
  }
}

/// 更新控制器：渠道切换、检查与安装。
class UpdateController extends AsyncNotifier<UpdateViewState> {
  @override
  Future<UpdateViewState> build() async {
    final UpdateService service = ref.watch(updateServiceProvider);
    final UpdateSettings settings = await service.loadSettings();
    return UpdateViewState(settings: settings);
  }

  Future<void> setChannel(UpdateChannel channel) async {
    final UpdateViewState? current = state.value;
    if (current == null || current.settings.channel == channel) {
      return;
    }
    state = AsyncData(
      current.copyWith(busy: true, clearResult: true, clearMessage: true),
    );
    try {
      final UpdateService service = ref.read(updateServiceProvider);
      final UpdateCheckResult result = await service.checkForUpdate(
        channelOverride: channel,
      );
      await service.setChannel(channel);
      final UpdateSettings saved = await service.loadSettings();
      state = AsyncData(UpdateViewState(settings: saved, result: result));
    } catch (error) {
      state = AsyncData(
        current.copyWith(busy: false, message: '切换渠道失败：$error'),
      );
    }
  }

  Future<void> refresh() async {
    final UpdateViewState? current = state.value;
    if (current == null) {
      return;
    }
    state = AsyncData(
      current.copyWith(busy: true, clearMessage: true, clearProgress: true),
    );
    try {
      final UpdateService service = ref.read(updateServiceProvider);
      final UpdateSettings settings = await service.loadSettings();
      final UpdateCheckResult result = await service.checkForUpdate();
      state = AsyncData(UpdateViewState(settings: settings, result: result));
    } catch (error) {
      state = AsyncData(
        current.copyWith(busy: false, message: '检查更新失败：$error'),
      );
    }
  }

  Future<void> installLatest() async {
    final UpdateViewState? current = state.value;
    final UpdateCheckResult? result = current?.result;
    if (current == null || result == null || result.latest == null) {
      return;
    }
    if (ref.read(updateFeatureIsAndroidProvider)) {
      await ref
          .read(updateInstallerControllerProvider.notifier)
          .installLatest(result.latest!);
      return;
    }
    state = AsyncData(
      current.copyWith(busy: true, clearMessage: true, clearProgress: true),
    );
    try {
      final UpdateService service = ref.read(updateServiceProvider);
      final UpdateInstallResult install = await service.downloadInstaller(
        result.latest!,
        onProgress: (int received, int total) {
          final UpdateViewState? latestState = state.value;
          if (latestState == null) {
            return;
          }
          state = AsyncData(
            latestState.copyWith(progress: total > 0 ? received / total : null),
          );
        },
      );
      await service.launchInstaller(install);
      state = AsyncData(
        current.copyWith(
          busy: false,
          clearProgress: true,
          message: install.checksumVerified
              ? '安装包已下载并通过 SHA-256 校验，安装程序已启动。'
              : '安装包已下载（未提供校验和），安装程序已启动。',
        ),
      );
    } catch (error) {
      state = AsyncData(
        current.copyWith(busy: false, message: '安装更新失败：$error'),
      );
    }
  }
}

final updateControllerProvider =
    AsyncNotifierProvider<UpdateController, UpdateViewState>(
      UpdateController.new,
    );
