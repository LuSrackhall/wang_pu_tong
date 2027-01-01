import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/update_settings_store.dart';
import '../domain/release_info.dart';
import '../platform/android_update_bridge.dart';
import 'update_controller.dart';
import 'update_download_controller.dart';

/// 一次安装结果的 SnackBar 提示（seq 用于去重，同一次结果只提示一次）。
class UpdateInstallNotice {
  const UpdateInstallNotice({
    required this.status,
    required this.message,
    required this.seq,
  });

  final AndroidInstallStatus status;
  final String message;
  final int seq;

  String get text {
    switch (status) {
      case AndroidInstallStatus.success:
        return '安装成功';
      case AndroidInstallStatus.failure:
        return '安装失败：${message.isEmpty ? '未知原因' : message}';
      case AndroidInstallStatus.canceled:
        return '已取消安装';
      case AndroidInstallStatus.pendingUserAction:
        return message.isEmpty ? '等待系统安装确认' : message;
    }
  }
}

/// 安装流程状态（授权引导 / 安装中 / 最近安装结果）。
class UpdateInstallState {
  const UpdateInstallState({
    this.permissionGranted = false,
    this.permissionChecked = false,
    this.guideVisible = false,
    this.installing = false,
    this.lastInstallResult,
    this.notice,
    this.message,
  });

  final bool permissionGranted;
  final bool permissionChecked;
  final bool guideVisible;
  final bool installing;
  final Map<String, dynamic>? lastInstallResult;
  final UpdateInstallNotice? notice;
  final String? message;

  UpdateInstallState copyWith({
    bool? permissionGranted,
    bool? permissionChecked,
    bool? guideVisible,
    bool? installing,
    Map<String, dynamic>? lastInstallResult,
    UpdateInstallNotice? notice,
    String? message,
    bool clearMessage = false,
  }) {
    return UpdateInstallState(
      permissionGranted: permissionGranted ?? this.permissionGranted,
      permissionChecked: permissionChecked ?? this.permissionChecked,
      guideVisible: guideVisible ?? this.guideVisible,
      installing: installing ?? this.installing,
      lastInstallResult: lastInstallResult ?? this.lastInstallResult,
      notice: notice ?? this.notice,
      message: clearMessage ? null : (message ?? this.message),
    );
  }
}

/// Android 安装流程控制器：授权引导 → 调起 PackageInstaller → 安装结果持久化。
class UpdateInstallerController extends AsyncNotifier<UpdateInstallState> {
  UpdateInstallerController({
    AndroidUpdateBridge? bridge,
    UpdateSettingsStore? settingsStore,
    DateTime Function()? clock,
    Future<void> Function(ReleaseInfo release, String apkPath)? preInstallGuard,
  }) : _bridge = bridge,
       _settingsStore = settingsStore,
       _clock = clock,
       _preInstallGuard = preInstallGuard;

  final AndroidUpdateBridge? _bridge;
  final UpdateSettingsStore? _settingsStore;
  final DateTime Function()? _clock;
  final Future<void> Function(ReleaseInfo release, String apkPath)?
  _preInstallGuard;

  StreamSubscription<AndroidInstallResult>? _installResultSubscription;
  ReleaseInfo? _pendingRelease;
  String? _pendingTag;
  int _noticeSeq = 0;
  bool _disposed = false;

  AndroidUpdateBridge get _effectiveBridge =>
      _bridge ?? ref.read(androidUpdateBridgeProvider);

  UpdateSettingsStore get _effectiveSettingsStore =>
      _settingsStore ?? ref.read(updateSettingsStoreProvider);

  @override
  Future<UpdateInstallState> build() async {
    _disposed = false;
    final UpdateSettings settings = await _effectiveSettingsStore.read();
    _installResultSubscription = _effectiveBridge.onInstallResult.listen((
      AndroidInstallResult result,
    ) {
      unawaited(handleInstallResult(result));
    });
    ref.onDispose(() {
      _disposed = true;
      unawaited(_installResultSubscription?.cancel());
      _installResultSubscription = null;
    });
    return UpdateInstallState(lastInstallResult: settings.lastInstallResult);
  }

  /// 从更新页的「下载并安装」进入 Android 安装链路。
  Future<void> installLatest(ReleaseInfo release) async {
    if (_disposed) {
      return;
    }
    final UpdateInstallState current =
        state.value ?? const UpdateInstallState();
    if (current.installing) {
      return;
    }
    _pendingRelease = release;
    _pendingTag = release.tagName;

    bool granted;
    try {
      granted = await _effectiveBridge.getInstallPermissionStatus();
    } on AndroidUpdateBridgeException catch (error) {
      state = AsyncData(current.copyWith(message: '读取安装权限失败：$error'));
      return;
    }
    if (!granted) {
      final UpdateSettings settings = await _effectiveSettingsStore.read();
      if (!settings.unknownSourcesGuideShown) {
        await _effectiveSettingsStore.write(
          settings.copyWith(unknownSourcesGuideShown: true),
        );
      }
      if (_disposed) {
        return;
      }
      state = AsyncData(
        current.copyWith(
          permissionGranted: false,
          permissionChecked: true,
          guideVisible: true,
        ),
      );
      return;
    }
    await _continueInstall(release);
  }

  /// 用户点击「去授权」：打开系统「允许安装未知应用」设置页。
  Future<void> openPermissionSettings() async {
    try {
      await _effectiveBridge.openInstallPermissionSettings();
    } on AndroidUpdateBridgeException catch (error) {
      state = AsyncData(
        (state.value ?? const UpdateInstallState()).copyWith(
          message: '打开安装权限设置失败：$error',
        ),
      );
    }
  }

  /// 应用回到前台（AppLifecycleState.resumed）后复检授权并继续安装。
  Future<void> onAppResumed() async {
    if (_disposed) {
      return;
    }
    bool granted;
    try {
      granted = await _effectiveBridge.getInstallPermissionStatus();
    } on AndroidUpdateBridgeException {
      return;
    }
    final UpdateInstallState current =
        state.value ?? const UpdateInstallState();
    if (!granted) {
      state = AsyncData(
        current.copyWith(permissionGranted: false, permissionChecked: true),
      );
      return;
    }
    state = AsyncData(
      current.copyWith(
        permissionGranted: true,
        permissionChecked: true,
        guideVisible: false,
      ),
    );
    if (_pendingRelease != null && !current.installing) {
      await _continueInstall(_pendingRelease!);
    }
  }

  Future<void> _continueInstall(ReleaseInfo release) async {
    final UpdateInstallState current =
        state.value ?? const UpdateInstallState();
    state = AsyncData(
      current.copyWith(
        installing: true,
        permissionGranted: true,
        permissionChecked: true,
        guideVisible: false,
        clearMessage: true,
      ),
    );
    String? path;
    final UpdateDownloadState download = ref.read(
      updateDownloadControllerProvider,
    );
    if (download.status == UpdateDownloadStatus.ready &&
        download.tag == release.tagName) {
      path = download.downloadedFilePath;
    }
    if (path == null) {
      try {
        final List<String> abis = await _effectiveBridge.getDeviceAbis();
        await ref
            .read(updateDownloadControllerProvider.notifier)
            .downloadManually(release, abis, onProgress: (_) {});
        final UpdateDownloadState after = ref.read(
          updateDownloadControllerProvider,
        );
        if (after.status == UpdateDownloadStatus.ready) {
          path = after.downloadedFilePath;
        } else {
          state = AsyncData(
            (state.value ?? current).copyWith(
              installing: false,
              message: after.errorMessage ?? '安装包下载或校验失败',
            ),
          );
          return;
        }
      } on AndroidUpdateBridgeException catch (error) {
        state = AsyncData(
          (state.value ?? current).copyWith(
            installing: false,
            message: '下载安装包失败：$error',
          ),
        );
        return;
      }
    }
    if (path == null || path.isEmpty) {
      state = AsyncData(
        (state.value ?? current).copyWith(
          installing: false,
          message: '安装包尚未就绪，无法安装',
        ),
      );
      return;
    }
    try {
      if (_preInstallGuard != null) {
        await _preInstallGuard(release, path);
      }
      await _effectiveBridge.installApk(path);
    } catch (error) {
      state = AsyncData(
        (state.value ?? current).copyWith(
          installing: false,
          message: '调起安装失败：$error',
        ),
      );
    }
  }

  /// 处理 Kotlin `onInstallResult` 回调：终态写 lastInstallResult 并生成 SnackBar 提示。
  Future<void> handleInstallResult(AndroidInstallResult result) async {
    if (_disposed) {
      return;
    }
    final UpdateInstallState current =
        state.value ?? const UpdateInstallState();
    if (result.status == AndroidInstallStatus.pendingUserAction) {
      state = AsyncData(
        current.copyWith(installing: true, message: '等待系统安装确认'),
      );
      return;
    }
    final String statusCode = switch (result.status) {
      AndroidInstallStatus.success => 'success',
      AndroidInstallStatus.failure => 'failure',
      AndroidInstallStatus.canceled => 'canceled',
      AndroidInstallStatus.pendingUserAction => 'pending_user_action',
    };
    final String at = (_clock?.call() ?? DateTime.now())
        .toUtc()
        .toIso8601String();
    final Map<String, dynamic> record = <String, dynamic>{
      'status': statusCode,
      'tag': _pendingTag ?? '',
      'message': result.message,
      'at': at,
    };
    final UpdateSettings settings = await _effectiveSettingsStore.read();
    await _effectiveSettingsStore.write(
      settings.copyWith(lastInstallResult: record),
    );
    if (_disposed) {
      return;
    }
    state = AsyncData(
      current.copyWith(
        installing: false,
        guideVisible: false,
        lastInstallResult: record,
        notice: UpdateInstallNotice(
          status: result.status,
          message: result.message,
          seq: ++_noticeSeq,
        ),
        clearMessage: true,
      ),
    );
  }
}

final updateInstallerControllerProvider =
    AsyncNotifierProvider<UpdateInstallerController, UpdateInstallState>(
      UpdateInstallerController.new,
    );
