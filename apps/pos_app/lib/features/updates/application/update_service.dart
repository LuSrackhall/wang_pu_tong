import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../../app/app_info.dart';
import '../data/github_release_source.dart';
import '../data/update_settings_store.dart';
import '../domain/release_info.dart';
import '../domain/update_channel.dart';

/// 更新检查结果。
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.channel,
    required this.currentVersion,
    required this.checkedAt,
    this.latest,
    this.buildTimestamp,
    this.buildCommitSha,
  });

  final UpdateChannel channel;
  final String currentVersion;
  final DateTime checkedAt;
  final ReleaseInfo? latest;
  final DateTime? buildTimestamp;
  final String? buildCommitSha;

  bool get updateAvailable =>
      latest != null &&
      UpdateService.isUpdateAvailable(
        release: latest!,
        channel: channel,
        currentVersion: currentVersion,
        buildTimestamp: buildTimestamp,
        buildCommitSha: buildCommitSha,
      );
}

/// 已下载并校验的安装包。
class UpdateInstallResult {
  const UpdateInstallResult({
    required this.installer,
    required this.checksumVerified,
  });

  final File installer;
  final bool checksumVerified;
}

/// Android 已下载并强制校验通过的安装包。
class AndroidDownloadResult {
  const AndroidDownloadResult({
    required this.installer,
    required this.checksumVerified,
    required this.assetName,
  });

  final File installer;
  final bool checksumVerified;
  final String assetName;
}

/// 更新服务异常。
class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 更新检查、渠道切换与安装包下载。
class UpdateService {
  UpdateService({
    required ReleaseSource source,
    required UpdateSettingsStore settingsStore,
    DateTime Function()? clock,
    String? currentVersion,
    DateTime? buildTimestamp,
    String? buildCommitSha,
    Future<Directory> Function()? tempDirectoryProvider,
    List<Duration>? networkRetryBackoff,
    Future<void> Function(Duration)? retryDelay,
  }) : _source = source,
       _settingsStore = settingsStore,
       _clock = clock ?? DateTime.now,
       _currentVersion = currentVersion ?? defaultCurrentVersion(),
       _buildTimestamp = buildTimestamp ?? defaultBuildTimestamp(),
       _buildCommitSha = buildCommitSha ?? defaultBuildCommitSha(),
       _tempDirectoryProvider = tempDirectoryProvider ?? getTemporaryDirectory,
       _networkRetryBackoff =
           networkRetryBackoff ?? const <Duration>[
             Duration(seconds: 2),
             Duration(seconds: 5),
           ],
       _retryDelay = retryDelay ?? Future.delayed;

  final ReleaseSource _source;
  final UpdateSettingsStore _settingsStore;
  final DateTime Function() _clock;
  final String _currentVersion;
  final DateTime? _buildTimestamp;
  final String? _buildCommitSha;
  final Future<Directory> Function() _tempDirectoryProvider;
  final List<Duration> _networkRetryBackoff;
  final Future<void> Function(Duration) _retryDelay;

  /// Android 网络下载自动重试间隔（默认 2s / 5s）。
  List<Duration> get networkRetryBackoff => List<Duration>.unmodifiable(
    _networkRetryBackoff,
  );

  /// 当前应用版本（构建时通过 `GC_APP_VERSION` 注入）。
  String get currentVersion => _currentVersion;

  /// 构建时通过 `--dart-define=GC_APP_VERSION=<版本号>` 写入的版本号。
  static String defaultCurrentVersion() {
    const String configured = String.fromEnvironment('GC_APP_VERSION');
    return configured.isEmpty ? AppInfo.version : configured;
  }

  /// 构建时通过 `--dart-define=GC_BUILD_COMMIT=<git sha>` 写入的提交。
  static String? defaultBuildCommitSha() {
    const String configured = String.fromEnvironment('GC_BUILD_COMMIT');
    return configured.isEmpty ? null : configured;
  }

  /// 构建时通过 `--dart-define=GC_BUILD_TIMESTAMP=<utc 秒>` 写入的构建时间。
  static DateTime? defaultBuildTimestamp() {
    const int seconds = int.fromEnvironment(
      'GC_BUILD_TIMESTAMP',
      defaultValue: 0,
    );
    if (seconds <= 0) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  Future<UpdateSettings> loadSettings() => _settingsStore.read();

  Future<void> setChannel(UpdateChannel channel) async {
    final UpdateSettings current = await _settingsStore.read();
    await _settingsStore.write(current.copyWith(channel: channel));
  }

  Future<UpdateCheckResult> checkForUpdate({
    UpdateChannel? channelOverride,
  }) async {
    final UpdateSettings settings = await _settingsStore.read();
    final UpdateChannel channel = channelOverride ?? settings.channel;
    final List<ReleaseInfo> releases = await _source.fetchReleases();
    final ReleaseInfo? latest = selectLatest(releases, channel);
    return UpdateCheckResult(
      channel: channel,
      currentVersion: _currentVersion,
      checkedAt: _clock().toUtc(),
      latest: latest,
      buildTimestamp: _buildTimestamp,
      buildCommitSha: _buildCommitSha,
    );
  }

  /// 选择当前渠道下发布时间最新的 release。
  static ReleaseInfo? selectLatest(
    List<ReleaseInfo> releases,
    UpdateChannel channel,
  ) {
    final List<ReleaseInfo> candidates = releases.where((ReleaseInfo release) {
      if (channel == UpdateChannel.stable) {
        return !release.prerelease && release.isStableSemver;
      }
      return release.isEdge;
    }).toList();
    if (candidates.isEmpty) {
      return null;
    }
    candidates.sort(
      (ReleaseInfo a, ReleaseInfo b) => b.publishedAt.compareTo(a.publishedAt),
    );
    return candidates.first;
  }

  /// 判断 release 是否比当前安装更新。
  static bool isUpdateAvailable({
    required ReleaseInfo release,
    required UpdateChannel channel,
    required String currentVersion,
    DateTime? buildTimestamp,
    String? buildCommitSha,
  }) {
    if (channel == UpdateChannel.stable) {
      return compareVersions(release.version, currentVersion) > 0;
    }
    // edge 标签形如 `edge-<时间戳>-<7 位 sha>`；当前构建的提交已包含在
    // 该 release 中时不提示更新。
    if (buildCommitSha != null && buildCommitSha.isNotEmpty) {
      final String shortSha = buildCommitSha.length > 7
          ? buildCommitSha.substring(0, 7)
          : buildCommitSha;
      if (release.tagName.toLowerCase().endsWith(
        '-${shortSha.toLowerCase()}',
      )) {
        return false;
      }
    }
    if (buildTimestamp == null) {
      // 本地开发构建没有构建时间戳，保守地视为可更新。
      return true;
    }
    return release.publishedAt.isAfter(buildTimestamp);
  }

  /// 比较两个语义化版本号（忽略 `v` 前缀与 `+build` 后缀）。
  static int compareVersions(String left, String right) {
    final List<int> leftParts = _versionParts(left);
    final List<int> rightParts = _versionParts(right);
    final int length = leftParts.length > rightParts.length
        ? leftParts.length
        : rightParts.length;
    for (int index = 0; index < length; index += 1) {
      final int leftValue = index < leftParts.length ? leftParts[index] : 0;
      final int rightValue = index < rightParts.length ? rightParts[index] : 0;
      if (leftValue != rightValue) {
        return leftValue.compareTo(rightValue);
      }
    }
    return 0;
  }

  static List<int> _versionParts(String version) {
    final String normalized = version
        .trim()
        .replaceFirst(RegExp(r'^v'), '')
        .split('+')
        .first
        .split('-')
        .first;
    return normalized
        .split('.')
        .map((String part) => int.tryParse(part) ?? 0)
        .toList();
  }

  /// 下载 release 的 Windows 安装包并校验 SHA-256。
  Future<UpdateInstallResult> downloadInstaller(
    ReleaseInfo release, {
    void Function(int received, int total)? onProgress,
  }) async {
    final ReleaseAsset? asset = findInstallerAsset(release);
    if (asset == null) {
      throw const UpdateException('该版本没有提供 Windows 安装包');
    }
    final Directory directory = await _tempDirectoryProvider();
    final File installer = File('${directory.path}/updates/${asset.name}');
    await installer.parent.create(recursive: true);

    final HttpClient client = HttpClient();
    try {
      final HttpClientRequest request = await client.getUrl(
        Uri.parse(asset.downloadUrl),
      );
      request.headers.set(HttpHeaders.userAgentHeader, 'wang_pu_tong-updater');
      final HttpClientResponse response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw UpdateException('下载安装包失败：HTTP ${response.statusCode}');
      }
      final int total = response.contentLength;
      int received = 0;
      final IOSink sink = installer.openWrite();
      try {
        await for (final List<int> chunk in response) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
    } finally {
      client.close(force: true);
    }

    final Map<String, String> checksums;
    try {
      checksums = await _source.fetchChecksums(release);
    } on UpdateSourceException {
      // 校验和只是额外保障；下载失败时仍允许安装，但结果标记未校验。
      return UpdateInstallResult(installer: installer, checksumVerified: false);
    }
    if (checksums.isEmpty) {
      // 历史 release 可能完全没有校验和文件：兼容旧行为，标记未校验。
      return UpdateInstallResult(installer: installer, checksumVerified: false);
    }
    final String? expected = checksums[asset.name];
    if (expected == null) {
      await installer.delete();
      throw UpdateException('校验和文件缺少安装包 ${asset.name} 的条目，已删除下载文件');
    }
    final Digest digest = sha256.convert(await installer.readAsBytes());
    if (digest.toString().toLowerCase() != expected) {
      await installer.delete();
      throw const UpdateException('安装包 SHA-256 校验失败，已删除下载文件');
    }
    return UpdateInstallResult(installer: installer, checksumVerified: true);
  }

  /// 找出 release 中的 Windows 安装包资产。
  static ReleaseAsset? findInstallerAsset(ReleaseInfo release) {
    for (final ReleaseAsset asset in release.assets) {
      final String name = asset.name.toLowerCase();
      if (name.endsWith('.exe') && name.contains('setup')) {
        return asset;
      }
    }
    for (final ReleaseAsset asset in release.assets) {
      if (asset.name.toLowerCase().endsWith('.exe')) {
        return asset;
      }
    }
    return null;
  }

  /// 下载 Android 分 ABI APK 并强制 SHA-256 校验（BR-012 / AC-010 / F1）。
  ///
  /// 独立于 Windows [downloadInstaller]：先写 `.part`，校验通过后改名；
  /// 校验和缺失/获取失败/不匹配一律抛 [UpdateException] 并清理残留文件。
  /// 网络失败自动重试 2 次（默认 2s/5s 退避，不做断点续传）。
  Future<AndroidDownloadResult> downloadAndroidInstaller(
    ReleaseInfo release,
    ReleaseAsset asset, {
    void Function(double)? onProgress,
  }) async {
    final Directory directory = await _tempDirectoryProvider();
    final File installer = File('${directory.path}/updates/${asset.name}');
    final File partial = File('${installer.path}.part');
    await installer.parent.create(recursive: true);
    _cleanupAndroidFile(partial);
    _cleanupAndroidFile(installer);

    try {
      await _downloadAndroidWithRetry(
        asset: asset,
        partial: partial,
        onProgress: onProgress,
      );
      final Map<String, String> checksums;
      try {
        checksums = await _source.fetchChecksums(release);
      } on UpdateSourceException catch (error) {
        throw UpdateException('获取 SHA256SUMS 失败，拒绝安装：${error.message}');
      }
      final String? expected = checksums[asset.name]?.trim();
      if (expected == null || expected.isEmpty) {
        throw UpdateException('SHA256SUMS 缺少 ${asset.name} 的校验和，拒绝安装');
      }
      final Digest digest = sha256.convert(await partial.readAsBytes());
      if (digest.toString().toLowerCase() != expected.toLowerCase()) {
        throw const UpdateException('安装包 SHA-256 校验不匹配，拒绝安装');
      }
      await partial.rename(installer.path);
      return AndroidDownloadResult(
        installer: installer,
        checksumVerified: true,
        assetName: asset.name,
      );
    } catch (error) {
      _cleanupAndroidFile(partial);
      _cleanupAndroidFile(installer);
      if (error is UpdateException) {
        rethrow;
      }
      throw UpdateException('Android 安装包下载或校验失败：$error');
    }
  }

  void _cleanupAndroidFile(File file) {
    if (file.existsSync()) {
      file.deleteSync();
    }
  }

  Future<void> _downloadAndroidWithRetry({
    required ReleaseAsset asset,
    required File partial,
    void Function(double)? onProgress,
  }) async {
    Object? lastError;
    for (
      int attempt = 0;
      attempt <= _networkRetryBackoff.length;
      attempt += 1
    ) {
      if (attempt > 0) {
        await _retryDelay(_networkRetryBackoff[attempt - 1]);
        _cleanupAndroidFile(partial);
      }
      try {
        await _streamAndroidDownload(
          asset: asset,
          target: partial,
          onProgress: onProgress,
        );
        return;
      } on _AndroidNetworkFailure catch (error) {
        lastError = error;
      }
    }
    throw UpdateException(
      '下载 ${asset.name} 失败（重试 ${_networkRetryBackoff.length} 次后仍失败）：$lastError',
    );
  }

  Future<void> _streamAndroidDownload({
    required ReleaseAsset asset,
    required File target,
    void Function(double)? onProgress,
  }) async {
    final HttpClient client = HttpClient();
    try {
      final HttpClientRequest request = await client.getUrl(
        Uri.parse(asset.downloadUrl),
      );
      request.headers.set(HttpHeaders.userAgentHeader, 'wang_pu_tong-updater');
      final HttpClientResponse response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw _AndroidNetworkFailure(
          '下载安装包失败：HTTP ${response.statusCode}',
        );
      }
      final int total = response.contentLength;
      int received = 0;
      final IOSink sink = target.openWrite();
      try {
        await for (final List<int> chunk in response) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(total > 0 ? received / total : 0.0);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
    } on UpdateException {
      rethrow;
    } on Object catch (error) {
      throw _AndroidNetworkFailure(error);
    } finally {
      client.close(force: true);
    }
  }

  /// 按设备 ABI 优先级选择分 ABI APK；不使用 aab 或未分 ABI 的通用安装包。
  static ReleaseAsset? selectAndroidAsset(
    ReleaseInfo release,
    List<String> supportedAbis,
  ) {
    const List<String> supportedApkAbis = <String>[
      'arm64-v8a',
      'armeabi-v7a',
      'x86_64',
    ];
    for (final String abi in supportedAbis) {
      if (!supportedApkAbis.contains(abi)) {
        continue;
      }
      final String expectedName = 'app-$abi-release.apk';
      for (final ReleaseAsset asset in release.assets) {
        if (asset.name == expectedName) {
          return asset;
        }
      }
    }
    return null;
  }

  /// 启动安装包（Inno Setup 静默安装并关闭正在运行的应用）。
  Future<void> launchInstaller(UpdateInstallResult result) async {
    if (!Platform.isWindows) {
      throw const UpdateException('仅 Windows 支持自动安装更新');
    }
    await Process.start(result.installer.path, <String>[
      '/SILENT',
      '/CLOSEAPPLICATIONS',
    ], mode: ProcessStartMode.detached);
  }
}

class _AndroidNetworkFailure implements Exception {
  const _AndroidNetworkFailure(this.cause);

  final Object cause;

  @override
  String toString() => cause.toString();
}
