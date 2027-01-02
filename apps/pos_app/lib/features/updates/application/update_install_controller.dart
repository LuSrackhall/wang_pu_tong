import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/update_settings_store.dart';
import '../domain/release_info.dart';
import '../platform/android_update_bridge.dart';
import 'update_backup_guard.dart';
import 'update_busy_gate.dart';
import 'update_controller.dart';
import 'update_download_controller.dart';
import 'update_service.dart';
import 'update_version_guard.dart';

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
    this.signatureConflict = false,
    this.lastInstallResult,
    this.notice,
    this.message,
  });

  final bool permissionGranted;
  final bool permissionChecked;
  final bool guideVisible;
  final bool installing;
  final bool signatureConflict;
  final Map<String, dynamic>? lastInstallResult;
  final UpdateInstallNotice? notice;
  final String? message;

  UpdateInstallState copyWith({
    bool? permissionGranted,
    bool? permissionChecked,
    bool? guideVisible,
    bool? installing,
    bool? signatureConflict,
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
      signatureConflict: signatureConflict ?? this.signatureConflict,
      lastInstallResult: lastInstallResult ?? this.lastInstallResult,
      notice: notice ?? this.notice,
      message: clearMessage ? null : (message ?? this.message),
    );
  }
}

bool _isSignatureConflictMessage(String message) {
  final String normalized = message.toLowerCase();
  return message.contains('signature_conflict') ||
      message.contains('INSTALL_FAILED_UPDATE_INCOMPATIBLE') ||
      message.contains('当前安装包与设备签名不一致') ||
      message.contains('签名证书指纹不一致') ||
      normalized.contains('signatures do not match');
}

bool _recordHasSignatureConflict(Map<String, dynamic>? record) {
  return record != null && record['signatureConflict'] == true;
}

/// Android 安装流程控制器：强制校验 → 防降级 → 授权引导 → 升级前备份 → 安装。
class UpdateInstallerController extends AsyncNotifier<UpdateInstallState> {
  UpdateInstallerController({
    AndroidUpdateBridge? bridge,
    UpdateSettingsStore? settingsStore,
    DateTime Function()? clock,
    Future<void> Function(ReleaseInfo release, String apkPath)? preInstallGuard,
    UpdateVersionGuard? versionGuard,
    UpdateBackupGuard? backupGuard,
  }) : _bridge = bridge,
       _settingsStore = settingsStore,
       _clock = clock,
       _preInstallGuard = preInstallGuard,
       _versionGuard = versionGuard,
       _backupGuard = backupGuard;

  final AndroidUpdateBridge? _bridge;
  final UpdateSettingsStore? _settingsStore;
  final DateTime Function()? _clock;
  final Future<void> Function(ReleaseInfo release, String apkPath)?
  _preInstallGuard;
  final UpdateVersionGuard? _versionGuard;
  final UpdateBackupGuard? _backupGuard;

  StreamSubscription<AndroidInstallResult>? _installResultSubscription;
  ReleaseInfo? _pendingRelease;
  String? _pendingTag;
  String? _pendingApkPath;
  int _noticeSeq = 0;
  bool _disposed = false;

  AndroidUpdateBridge get _effectiveBridge =>
      _bridge ?? ref.read(androidUpdateBridgeProvider);

  UpdateSettingsStore get _effectiveSettingsStore =>
      _settingsStore ?? ref.read(updateSettingsStoreProvider);

  UpdateVersionGuard get _effectiveVersionGuard =>
      _versionGuard ?? ref.read(updateVersionGuardProvider);

  UpdateBackupGuard get _effectiveBackupGuard =>
      _backupGuard ?? ref.read(updateBackupGuardProvider);

  bool get _isAndroid => ref.read(updateFeatureIsAndroidProvider);

  @override
  Future<UpdateInstallState> build() async {
    _disposed = false;
    if (!_isAndroid) {
      return const UpdateInstallState();
    }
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
    return UpdateInstallState(
      lastInstallResult: settings.lastInstallResult,
      signatureConflict: _recordHasSignatureConflict(
        settings.lastInstallResult,
      ),
    );
  }

  /// 从更新页的「下载并安装」进入 Android 安装链路。
  Future<void> installLatest(ReleaseInfo release) async {
    if (_disposed || !_isAndroid) {
      return;
    }
    final UpdateInstallState current =
        state.value ?? const UpdateInstallState();
    if (current.installing) {
      return;
    }
    _pendingRelease = release;
    _pendingTag = release.tagName;
    await _runInstall(release);
  }

  Future<void> _runInstall(ReleaseInfo release) async {
    state = AsyncData(
      (state.value ?? const UpdateInstallState()).copyWith(
        installing: true,
        signatureConflict: false,
        clearMessage: true,
      ),
    );

    // ① 强制校验：已就绪文件必须经过强制 SHA-256 与签名指纹校验；未就绪先强制下载校验。
    final String? path = await _ensureVerifiedApkPath(release);
    if (path == null) {
      return;
    }
    _pendingApkPath = path;

    // ② 防降级：versionCode <= 当前版本一律拒绝（fail-closed）。
    try {
      await _effectiveVersionGuard.ensureNotDowngrade(path);
    } on UpdateException catch (error) {
      state = AsyncData(
        (state.value ?? const UpdateInstallState()).copyWith(
          installing: false,
          message: error.message,
        ),
      );
      return;
    } on Object catch (error) {
      state = AsyncData(
        (state.value ?? const UpdateInstallState()).copyWith(
          installing: false,
          message: '防降级校验失败：$error',
        ),
      );
      return;
    }

    // ③ 权限检查 / 授权引导（WI-04）。
    bool granted;
    try {
      granted = await _effectiveBridge.getInstallPermissionStatus();
    } on AndroidUpdateBridgeException catch (error) {
      state = AsyncData(
        (state.value ?? const UpdateInstallState()).copyWith(
          installing: false,
          message: '读取安装权限失败：$error',
        ),
      );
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
        (state.value ?? const UpdateInstallState()).copyWith(
          installing: false,
          permissionGranted: false,
          permissionChecked: true,
          guideVisible: true,
        ),
      );
      return;
    }
    await _continueInstall(release, path);
  }

  Future<String?> _ensureVerifiedApkPath(ReleaseInfo release) async {
    final UpdateDownloadState download = ref.read(
      updateDownloadControllerProvider,
    );
    if (download.status == UpdateDownloadStatus.ready &&
        download.tag == release.tagName &&
        download.downloadedFilePath != null &&
        download.downloadedFilePath!.isNotEmpty) {
      return download.downloadedFilePath;
    }
    try {
      final List<String> abis = await _effectiveBridge.getDeviceAbis();
      await ref
          .read(updateDownloadControllerProvider.notifier)
          .downloadManually(release, abis, onProgress: (_) {});
      final UpdateDownloadState after = ref.read(
        updateDownloadControllerProvider,
      );
      if (after.status == UpdateDownloadStatus.ready &&
          after.downloadedFilePath != null &&
          after.downloadedFilePath!.isNotEmpty) {
        return after.downloadedFilePath;
      }
      final String message = after.errorMessage ?? '安装包下载或校验失败';
      state = AsyncData(
        (state.value ?? const UpdateInstallState()).copyWith(
          installing: false,
          message: message,
          signatureConflict: _isSignatureConflictMessage(message),
        ),
      );
      return null;
    } on AndroidUpdateBridgeException catch (error) {
      state = AsyncData(
        (state.value ?? const UpdateInstallState()).copyWith(
          installing: false,
          message: '下载安装包失败：$error',
        ),
      );
      return null;
    }
  }

  /// 用户点击「去授权」：打开系统「允许安装未知应用」设置页。
  Future<void> openPermissionSettings() async {
    if (_disposed || !_isAndroid) {
      return;
    }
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
    if (_disposed || !_isAndroid) {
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
    final ReleaseInfo? pendingRelease = _pendingRelease;
    final String? pendingApkPath = _pendingApkPath;
    if (pendingRelease != null &&
        pendingApkPath != null &&
        !current.installing) {
      await _continueInstall(pendingRelease, pendingApkPath);
    }
  }

  Future<void> _continueInstall(ReleaseInfo release, String path) async {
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

    // ④ 升级前自动备份：失败 fail-closed 阻断，绝不调用 installApk。
    try {
      await _effectiveBackupGuard.ensureBackup();
    } on UpdateBackupException catch (error) {
      state = AsyncData(
        (state.value ?? current).copyWith(
          installing: false,
          message: '升级前自动备份失败，已取消安装：${error.message}',
        ),
      );
      return;
    } on Object catch (error) {
      state = AsyncData(
        (state.value ?? current).copyWith(
          installing: false,
          message: '升级前自动备份失败，已取消安装：$error',
        ),
      );
      return;
    }

    // ⑤ 调起 PackageInstaller。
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
    if (_disposed || !_isAndroid) {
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
    final bool signatureConflict =
        result.signatureConflict || _isSignatureConflictMessage(result.message);
    final AndroidInstallStatus effectiveStatus = signatureConflict
        ? AndroidInstallStatus.failure
        : result.status;
    final String statusCode = switch (effectiveStatus) {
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
      if (signatureConflict) 'signatureConflict': true,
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
        signatureConflict: signatureConflict,
        lastInstallResult: record,
        notice: UpdateInstallNotice(
          status: effectiveStatus,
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
