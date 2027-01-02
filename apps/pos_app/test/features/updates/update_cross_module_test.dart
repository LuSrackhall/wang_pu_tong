import 'dart:async';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/application/update_backup_guard.dart';
import 'package:pos_app/features/updates/application/update_busy_gate.dart';
import 'package:pos_app/features/updates/application/update_controller.dart';
import 'package:pos_app/features/updates/application/update_download_controller.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/application/update_signature_verifier.dart';
import 'package:pos_app/features/updates/data/github_release_source.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';
import 'package:pos_app/features/updates/update_page.dart';

const String _androidTag = 'edge-20270102-1000-ddddddd';
const String _windowsTag = 'edge-20270102-1100-eeeeeee';

ReleaseInfo _release(String tag) {
  return ReleaseInfo(
    tagName: tag,
    name: 'edge',
    prerelease: true,
    publishedAt: DateTime.utc(2027, 1, 2, 10),
    body: '跨模块交互测试版本',
    assets: const <ReleaseAsset>[
      ReleaseAsset(
        name: 'app-arm64-v8a-release.apk',
        downloadUrl:
            'https://relay.example/v1/android/download/app-arm64-v8a-release.apk',
      ),
      ReleaseAsset(
        name: 'wangputong-setup-0.2.0-x64.exe',
        downloadUrl: 'https://example.test/wangputong-setup-0.2.0-x64.exe',
      ),
    ],
  );
}

class _MemorySettingsStore implements UpdateSettingsStore {
  _MemorySettingsStore(this.settings);

  UpdateSettings settings;

  @override
  Future<UpdateSettings> read() async => settings;

  @override
  Future<void> write(UpdateSettings value) async {
    settings = value;
  }
}

class _FakeReleaseSource implements ReleaseSource {
  _FakeReleaseSource(this.releases);

  final List<ReleaseInfo> releases;

  @override
  Future<List<ReleaseInfo>> fetchReleases() async => releases;

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async =>
      const <String, String>{};
}

class _FakeAndroidUpdateBridge extends AndroidUpdateBridge {
  _FakeAndroidUpdateBridge({this.signerSha256 = _defaultSignerSha256});

  static const String _defaultSignerSha256 =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

  final String signerSha256;
  final List<String> log = <String>[];
  final StreamController<AndroidInstallResult> _results =
      StreamController<AndroidInstallResult>.broadcast();
  int installApkCalls = 0;
  String? installedPath;

  @override
  Future<List<String>> getDeviceAbis() async {
    log.add('getDeviceAbis');
    return const <String>['arm64-v8a'];
  }

  @override
  Future<bool> getInstallPermissionStatus() async {
    log.add('getInstallPermissionStatus');
    return true;
  }

  @override
  Future<String> getApkSignerSha256(String path) async {
    log.add('getApkSignerSha256');
    return signerSha256;
  }

  @override
  Future<int> getApkVersionCode(String path) async {
    log.add('getApkVersionCode');
    return 2;
  }

  @override
  Future<int> getCurrentVersionCode() async {
    log.add('getCurrentVersionCode');
    return 1;
  }

  @override
  Future<void> installApk(String path) async {
    log.add('installApk');
    installApkCalls += 1;
    installedPath = path;
  }

  @override
  Stream<AndroidInstallResult> get onInstallResult => _results.stream;

  Future<void> closeStream() => _results.close();
}

class _FakeBackupGuard extends UpdateBackupGuard {
  int calls = 0;

  @override
  Future<UpdateBackupResult> ensureBackup() async {
    calls += 1;
    return const UpdateBackupResult(
      filePath: '/tmp/wang_pu_tong_auto_cross_module.json',
    );
  }
}

class _ReadyDownloadController extends UpdateDownloadController {
  _ReadyDownloadController(this.release);

  final ReleaseInfo release;

  @override
  UpdateDownloadState build() => UpdateDownloadState(
    status: UpdateDownloadStatus.ready,
    progress: 1.0,
    downloadedFilePath: '/tmp/verified.apk',
    tag: release.tagName,
    assetName: 'app-arm64-v8a-release.apk',
    release: release,
    checksumVerified: true,
    signatureVerified: true,
  );
}

class _WritingAndroidUpdateService extends UpdateService {
  _WritingAndroidUpdateService({
    required super.source,
    required super.settingsStore,
    required this.tempDirectory,
  });

  final Directory tempDirectory;
  int androidDownloadCalls = 0;

  @override
  Future<AndroidDownloadResult> downloadAndroidInstaller(
    ReleaseInfo release,
    ReleaseAsset asset, {
    void Function(double progress)? onProgress,
  }) async {
    androidDownloadCalls += 1;
    final File installer = File('${tempDirectory.path}/updates/${asset.name}');
    installer.parent.createSync(recursive: true);
    installer.writeAsBytesSync(<int>[1, 2, 3, 4], flush: true);
    onProgress?.call(0.5);
    onProgress?.call(1.0);
    return AndroidDownloadResult(
      installer: installer,
      checksumVerified: true,
      assetName: asset.name,
    );
  }
}

class _RecordingWindowsUpdateService extends UpdateService {
  _RecordingWindowsUpdateService({
    required super.source,
    required super.settingsStore,
    required this.installer,
  });

  final File installer;
  int downloadCalls = 0;
  int launchCalls = 0;
  ReleaseInfo? lastRelease;

  @override
  Future<UpdateInstallResult> downloadInstaller(
    ReleaseInfo release, {
    void Function(int received, int total)? onProgress,
  }) async {
    downloadCalls += 1;
    lastRelease = release;
    final int length = installer.lengthSync();
    onProgress?.call(length, length);
    return UpdateInstallResult(installer: installer, checksumVerified: true);
  }

  @override
  Future<void> launchInstaller(UpdateInstallResult result) async {
    launchCalls += 1;
  }
}

void main() {
  testWidgets('Android 更新页下载完成（ready）后展示就绪状态，点击安装按钮走安装链且不重复下载', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ReleaseInfo release = _release(_androidTag);
    final _MemorySettingsStore settingsStore = _MemorySettingsStore(
      const UpdateSettings(channel: UpdateChannel.edge),
    );
    final _FakeAndroidUpdateBridge bridge = _FakeAndroidUpdateBridge();
    addTearDown(bridge.closeStream);
    final _FakeBackupGuard backupGuard = _FakeBackupGuard();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateFeatureIsAndroidProvider.overrideWithValue(true),
          updateSettingsStoreProvider.overrideWithValue(settingsStore),
          releaseSourceProvider.overrideWithValue(
            _FakeReleaseSource(<ReleaseInfo>[release]),
          ),
          androidUpdateBridgeProvider.overrideWithValue(bridge),
          updateDownloadControllerProvider.overrideWith(
            () => _ReadyDownloadController(release),
          ),
          updateBackupGuardProvider.overrideWithValue(backupGuard),
        ],
        child: const MaterialApp(home: UpdatePage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('update-android-download-card')),
      findsOneWidget,
    );
    expect(find.textContaining('安装包已就绪'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('update-install-button')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey<String>('update-check-button')));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本：$_androidTag'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('update-install-button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('update-android-download-card')),
      findsOneWidget,
    );
    expect(find.textContaining('安装包已就绪'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('update-install-button')),
    );
    await tester.pumpAndSettle();

    expect(bridge.log, isNot(contains('getDeviceAbis')));
    expect(bridge.installApkCalls, 1);
    expect(bridge.installedPath, '/tmp/verified.apk');
    expect(backupGuard.calls, 1);
    int indexOf(String call) => bridge.log.indexOf(call);
    expect(indexOf('getApkVersionCode'), greaterThanOrEqualTo(0));
    expect(
      indexOf('getApkVersionCode'),
      lessThan(indexOf('getCurrentVersionCode')),
    );
    expect(
      indexOf('getCurrentVersionCode'),
      lessThan(indexOf('getInstallPermissionStatus')),
    );
    expect(
      indexOf('getInstallPermissionStatus'),
      lessThan(indexOf('installApk')),
    );
  });

  testWidgets('非 Android（Windows）手动检查、下载并安装流程在升级后保持可用', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final Directory tempDir = Directory.systemTemp.createTempSync(
      'wpt-update-windows-flow-',
    );
    addTearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });
    final File installer = File(
      '${tempDir.path}/wangputong-setup-0.2.0-x64.exe',
    )..writeAsStringSync('windows-installer');
    final ReleaseInfo release = _release(_windowsTag);
    final _MemorySettingsStore settingsStore = _MemorySettingsStore(
      const UpdateSettings(channel: UpdateChannel.edge),
    );
    final _RecordingWindowsUpdateService service =
        _RecordingWindowsUpdateService(
          source: _FakeReleaseSource(<ReleaseInfo>[release]),
          settingsStore: settingsStore,
          installer: installer,
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          isAndroidPlatformProvider.overrideWithValue(false),
          updateSettingsStoreProvider.overrideWithValue(settingsStore),
          updateServiceProvider.overrideWithValue(service),
        ],
        child: const MaterialApp(home: UpdatePage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Edge（内测）'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('update-platform-boundary')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey<String>('update-check-button')));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本：$_windowsTag'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('update-install-button')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('update-install-button')),
    );
    await tester.pumpAndSettle();

    expect(service.downloadCalls, 1);
    expect(service.launchCalls, 1);
    expect(service.lastRelease?.tagName, _windowsTag);
    expect(find.text('安装包已下载并通过 SHA-256 校验，安装程序已启动。'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('update-android-download-card')),
      findsNothing,
    );
  });

  testWidgets('Android 未预先下载时点「下载并安装」走手动下载→强制校验→防降级→授权→备份→installApk', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final Directory tempDir = Directory.systemTemp.createTempSync(
      'wpt-update-android-manual-',
    );
    addTearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });
    const String certSha =
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    final ReleaseInfo release = _release(_androidTag);
    final _MemorySettingsStore settingsStore = _MemorySettingsStore(
      const UpdateSettings(channel: UpdateChannel.edge),
    );
    final _FakeAndroidUpdateBridge bridge = _FakeAndroidUpdateBridge(
      signerSha256: certSha,
    );
    addTearDown(bridge.closeStream);
    final _FakeBackupGuard backupGuard = _FakeBackupGuard();
    final _WritingAndroidUpdateService service = _WritingAndroidUpdateService(
      source: _FakeReleaseSource(<ReleaseInfo>[release]),
      settingsStore: settingsStore,
      tempDirectory: tempDir,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateFeatureIsAndroidProvider.overrideWithValue(true),
          updateSettingsStoreProvider.overrideWithValue(settingsStore),
          updateServiceProvider.overrideWithValue(service),
          androidUpdateBridgeProvider.overrideWithValue(bridge),
          updateDownloadControllerProvider.overrideWith(
            () => UpdateDownloadController(
              bridge: bridge,
              signatureVerifier: UpdateSignatureVerifier(
                bridge: bridge,
                expectedSha256: certSha,
              ),
            ),
          ),
          updateBackupGuardProvider.overrideWithValue(backupGuard),
        ],
        child: const MaterialApp(home: UpdatePage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('update-android-download-card')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey<String>('update-check-button')));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本：$_androidTag'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('update-install-button')),
    );
    await tester.pumpAndSettle();

    expect(service.androidDownloadCalls, 1);
    expect(bridge.log, contains('getDeviceAbis'));
    expect(bridge.log, contains('getApkSignerSha256'));
    int indexOf(String call) => bridge.log.indexOf(call);
    expect(
      indexOf('getApkSignerSha256'),
      greaterThan(indexOf('getDeviceAbis')),
    );
    expect(
      indexOf('getApkVersionCode'),
      greaterThan(indexOf('getApkSignerSha256')),
    );
    expect(
      indexOf('getCurrentVersionCode'),
      greaterThan(indexOf('getApkVersionCode')),
    );
    expect(
      indexOf('getInstallPermissionStatus'),
      greaterThan(indexOf('getCurrentVersionCode')),
    );
    expect(
      indexOf('installApk'),
      greaterThan(indexOf('getInstallPermissionStatus')),
    );
    expect(bridge.installApkCalls, 1);
    expect(backupGuard.calls, 1);
    expect(
      find.byKey(const ValueKey<String>('update-android-download-card')),
      findsOneWidget,
    );
    expect(find.textContaining('SHA-256 与签名证书指纹校验通过'), findsOneWidget);
  });
}
