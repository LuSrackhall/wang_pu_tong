import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/release_info.dart';
import '../platform/android_update_bridge.dart';
import 'update_busy_gate.dart';
import 'update_check_scheduler.dart';
import 'update_controller.dart';
import 'update_download_policy.dart';
import 'update_service.dart';
import 'update_signature_verifier.dart';

/// Android 自动下载状态（BR-011 / AC-009）。
enum UpdateDownloadStatus { idle, downloading, verifying, ready, failed }

/// 自动下载状态快照。
class UpdateDownloadState {
  const UpdateDownloadState({
    this.status = UpdateDownloadStatus.idle,
    this.progress = 0.0,
    this.downloadedFilePath,
    this.errorMessage,
    this.tag,
    this.assetName,
    this.release,
    this.checksumVerified = false,
    this.signatureVerified = false,
  });

  final UpdateDownloadStatus status;
  final double progress;
  final String? downloadedFilePath;
  final String? errorMessage;
  final String? tag;
  final String? assetName;
  final ReleaseInfo? release;
  final bool checksumVerified;
  final bool signatureVerified;

  bool get isInstalling =>
      status == UpdateDownloadStatus.downloading ||
      status == UpdateDownloadStatus.verifying;

  UpdateDownloadState copyWith({
    UpdateDownloadStatus? status,
    double? progress,
    String? downloadedFilePath,
    String? errorMessage,
    String? tag,
    String? assetName,
    ReleaseInfo? release,
    bool? checksumVerified,
    bool? signatureVerified,
    bool clearFilePath = false,
    bool clearErrorMessage = false,
    bool clearTag = false,
    bool clearAssetName = false,
  }) {
    return UpdateDownloadState(
      status: status ?? this.status,
      progress: progress ?? this.progress,
      downloadedFilePath: clearFilePath
          ? null
          : (downloadedFilePath ?? this.downloadedFilePath),
      errorMessage: clearErrorMessage
          ? null
          : (errorMessage ?? this.errorMessage),
      tag: clearTag ? null : (tag ?? this.tag),
      assetName: clearAssetName ? null : (assetName ?? this.assetName),
      release: release ?? this.release,
      checksumVerified: checksumVerified ?? this.checksumVerified,
      signatureVerified: signatureVerified ?? this.signatureVerified,
    );
  }
}

/// 触发闲时自动下载的候选来源（自动检查或提醒确认）。
class UpdateDownloadCandidate {
  const UpdateDownloadCandidate({required this.release, required this.abis});

  final ReleaseInfo release;
  final List<String> abis;
}

/// 闲时自动下载控制器：策略复检 → 按 ABI 选 APK → 强制 SHA-256 → 签名指纹校验。
class UpdateDownloadController extends Notifier<UpdateDownloadState> {
  UpdateDownloadController({
    this.policy,
    this.networkStatusProvider,
    this.bridge,
    this.signatureVerifier,
    this.checkScheduler,
  });

  final UpdateDownloadPolicy? policy;
  final Future<UpdateNetworkStatus?> Function()? networkStatusProvider;
  final AndroidUpdateBridge? bridge;
  final UpdateSignatureVerifier? signatureVerifier;
  final UpdateCheckScheduler? checkScheduler;

  int _generation = 0;
  UpdateDownloadCandidate? _candidate;
  bool _disposed = false;

  @override
  UpdateDownloadState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    return const UpdateDownloadState();
  }

  bool get _isAndroid => ref.read(updateFeatureIsAndroidProvider);

  bool _shouldAutoDownload(UpdateNetworkStatus? status) {
    final UpdateDownloadPolicy effectivePolicy =
        policy ??
        UpdateDownloadPolicy(
          isAndroid: ref.read(updateFeatureIsAndroidProvider),
        );
    return effectivePolicy.shouldAutoDownload(
      isIdleNow: ref.read(updateBusyGateProvider).isIdleNow(),
      networkStatus: status,
      isInstalling: state.isInstalling,
    );
  }

  /// 登记候选并尝试在闲时自动下载；条件不满足时留在候选队列等待再次触发。
  Future<void> considerCandidate(UpdateDownloadCandidate candidate) async {
    if (!_isAndroid) {
      return;
    }
    _candidate = candidate;
    await tryStartAutoDownload(candidate: candidate);
  }

  /// 使用 [UpdateCheckScheduler] 的当前结果重试候选；供忙时/非 Wi-Fi 恢复后调用。
  Future<void> retryFromScheduler() async {
    if (!_isAndroid) {
      return;
    }
    final UpdateCheckScheduler scheduler =
        checkScheduler ?? ref.read(updateCheckSchedulerProvider);
    final UpdateCheckResult? result = scheduler.lastResult;
    if (result == null) {
      return;
    }
    final ReleaseInfo? latest = result.latest;
    if (latest == null || !result.updateAvailable) {
      return;
    }
    final AndroidUpdateBridge effectiveBridge =
        bridge ?? ref.read(androidUpdateBridgeProvider);
    List<String> abis;
    try {
      abis = await effectiveBridge.getDeviceAbis();
    } on AndroidUpdateBridgeException {
      return;
    }
    await considerCandidate(
      UpdateDownloadCandidate(release: latest, abis: abis),
    );
  }

  Future<void> tryStartAutoDownload({
    UpdateDownloadCandidate? candidate,
  }) async {
    if (candidate != null) {
      _candidate = candidate;
    }
    final UpdateDownloadCandidate? pending = _candidate;
    if (pending == null || !_isAndroid || state.isInstalling) {
      return;
    }
    if (state.status == UpdateDownloadStatus.ready &&
        state.tag == pending.release.tagName &&
        state.downloadedFilePath != null &&
        state.downloadedFilePath!.isNotEmpty) {
      _candidate = null;
      return;
    }
    UpdateNetworkStatus? status;
    try {
      final AndroidUpdateBridge effectiveBridge =
          bridge ?? ref.read(androidUpdateBridgeProvider);
      status = networkStatusProvider != null
          ? await networkStatusProvider!()
          : await effectiveBridge.getNetworkStatus();
    } on AndroidUpdateBridgeException {
      return;
    }
    if (_disposed || !_shouldAutoDownload(status)) {
      return;
    }
    final AndroidUpdateBridge effectiveBridge =
        bridge ?? ref.read(androidUpdateBridgeProvider);
    final UpdateService service = ref.read(updateServiceProvider);
    final ReleaseAsset? asset = UpdateService.selectAndroidAsset(
      pending.release,
      pending.abis,
    );
    if (asset == null) {
      return;
    }
    final int generation = ++_generation;
    state = UpdateDownloadState(
      status: UpdateDownloadStatus.downloading,
      progress: 0.0,
      tag: pending.release.tagName,
      assetName: asset.name,
      release: pending.release,
    );

    try {
      final AndroidDownloadResult result = await service
          .downloadAndroidInstaller(
            pending.release,
            asset,
            onProgress: (double progress) {
              if (!_disposed && generation == _generation) {
                state = state.copyWith(
                  status: UpdateDownloadStatus.downloading,
                  progress: progress.clamp(0.0, 1.0).toDouble(),
                );
              }
            },
          );
      if (_disposed || generation != _generation) {
        return;
      }
      state = state.copyWith(
        status: UpdateDownloadStatus.verifying,
        progress: 1.0,
      );
      final UpdateSignatureVerifier verifier =
          signatureVerifier ??
          UpdateSignatureVerifier(
            bridge: effectiveBridge,
            expectedSha256: const String.fromEnvironment(
              'GC_ANDROID_CERT_SHA256',
            ),
          );
      try {
        await verifier.verify(result.installer.path);
      } on UpdateException catch (error) {
        _removeFile(result.installer.path);
        throw UpdateException(error.message);
      }
      if (_disposed || generation != _generation) {
        return;
      }
      _candidate = null;
      state = state.copyWith(
        status: UpdateDownloadStatus.ready,
        progress: 1.0,
        downloadedFilePath: result.installer.path,
        checksumVerified: result.checksumVerified,
        signatureVerified: true,
        clearErrorMessage: true,
      );
    } on UpdateException catch (error) {
      if (_disposed || generation != _generation) {
        return;
      }
      state = state.copyWith(
        status: UpdateDownloadStatus.failed,
        errorMessage: error.message,
        clearFilePath: true,
        checksumVerified: false,
        signatureVerified: false,
      );
    }
  }

  /// 手动在更新页触发下载（跳过自动下载策略，但强制校验不放松）。
  Future<void> downloadManually(
    ReleaseInfo release,
    List<String> abis, {
    required void Function(double progress) onProgress,
  }) async {
    if (!_isAndroid) {
      return;
    }
    final AndroidUpdateBridge effectiveBridge =
        bridge ?? ref.read(androidUpdateBridgeProvider);
    final UpdateService service = ref.read(updateServiceProvider);
    final ReleaseAsset? asset = UpdateService.selectAndroidAsset(release, abis);
    if (asset == null) {
      state = state.copyWith(
        status: UpdateDownloadStatus.failed,
        errorMessage: '未找到匹配当前设备 ABI 的 APK 安装包',
      );
      return;
    }
    final int generation = ++_generation;
    state = UpdateDownloadState(
      status: UpdateDownloadStatus.downloading,
      progress: 0.0,
      tag: release.tagName,
      assetName: asset.name,
      release: release,
    );
    try {
      final AndroidDownloadResult result = await service
          .downloadAndroidInstaller(
            release,
            asset,
            onProgress: (double progress) {
              final double clamped = progress.clamp(0.0, 1.0).toDouble();
              if (!_disposed && generation == _generation) {
                state = state.copyWith(
                  status: UpdateDownloadStatus.downloading,
                  progress: clamped,
                );
              }
              onProgress(clamped);
            },
          );
      if (_disposed || generation != _generation) {
        return;
      }
      state = state.copyWith(
        status: UpdateDownloadStatus.verifying,
        progress: 1.0,
      );
      final UpdateSignatureVerifier verifier =
          signatureVerifier ??
          UpdateSignatureVerifier(
            bridge: effectiveBridge,
            expectedSha256: const String.fromEnvironment(
              'GC_ANDROID_CERT_SHA256',
            ),
          );
      try {
        await verifier.verify(result.installer.path);
      } on UpdateException catch (error) {
        _removeFile(result.installer.path);
        throw UpdateException(error.message);
      }
      if (_disposed || generation != _generation) {
        return;
      }
      state = state.copyWith(
        status: UpdateDownloadStatus.ready,
        progress: 1.0,
        downloadedFilePath: result.installer.path,
        checksumVerified: result.checksumVerified,
        signatureVerified: true,
      );
    } on UpdateException catch (error) {
      if (_disposed || generation != _generation) {
        return;
      }
      state = state.copyWith(
        status: UpdateDownloadStatus.failed,
        errorMessage: error.message,
        clearFilePath: true,
        checksumVerified: false,
        signatureVerified: false,
      );
    }
  }

  void _removeFile(String path) {
    try {
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } on Object {
      // 清理失败不掩盖原始校验异常；后续安装仍因状态为 failed 被拒绝。
    }
  }
}

final updateDownloadControllerProvider =
    NotifierProvider<UpdateDownloadController, UpdateDownloadState>(
      UpdateDownloadController.new,
    );
