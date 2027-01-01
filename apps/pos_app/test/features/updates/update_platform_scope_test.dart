import 'dart:async';

import 'package:fake_async/fake_async.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/app/update_check_bootstrap.dart';
import 'package:pos_app/features/updates/application/update_busy_gate.dart';
import 'package:pos_app/features/updates/application/update_check_scheduler.dart';
import 'package:pos_app/features/updates/application/update_controller.dart';
import 'package:pos_app/features/updates/application/update_download_controller.dart';
import 'package:pos_app/features/updates/application/update_install_controller.dart';
import 'package:pos_app/features/updates/application/update_notice_controller.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/data/github_release_source.dart';
import 'package:pos_app/features/updates/data/update_relay_source.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';

const String _tag = 'edge-20270102-0800-aaaaaaaa';

ReleaseInfo _release() => ReleaseInfo(
  tagName: _tag,
  name: 'edge',
  prerelease: true,
  publishedAt: DateTime.utc(2027, 1, 2, 8),
  body: '',
  assets: const <ReleaseAsset>[],
);

UpdateCheckResult _result() => UpdateCheckResult(
  channel: UpdateChannel.edge,
  currentVersion: '0.1.0+1',
  checkedAt: DateTime.utc(2027, 1, 2, 10),
  latest: _release(),
  buildTimestamp: DateTime.utc(2027, 1, 1),
  buildCommitSha: '0000000',
);

class _MemorySettingsStore implements UpdateSettingsStore {
  _MemorySettingsStore(this.settings);

  UpdateSettings settings;
  int writeCount = 0;

  @override
  Future<UpdateSettings> read() async => settings;

  @override
  Future<void> write(UpdateSettings value) async {
    settings = value;
    writeCount += 1;
  }
}

class _CountingReleaseSource implements ReleaseSource {
  int fetchCalls = 0;

  @override
  Future<List<ReleaseInfo>> fetchReleases() async {
    fetchCalls += 1;
    return <ReleaseInfo>[_release()];
  }

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async =>
      const <String, String>{};
}

class _RecordingBridge extends AndroidUpdateBridge {
  final List<String> calls = <String>[];

  @override
  Future<List<String>> getDeviceAbis() async {
    calls.add('getDeviceAbis');
    return const <String>['arm64-v8a'];
  }

  @override
  Future<UpdateNetworkStatus> getNetworkStatus() async {
    calls.add('getNetworkStatus');
    return const UpdateNetworkStatus(
      connected: true,
      isWifi: true,
      isMetered: false,
    );
  }

  @override
  Future<bool> getInstallPermissionStatus() async {
    calls.add('getInstallPermissionStatus');
    return true;
  }

  @override
  Future<bool> openInstallPermissionSettings() async {
    calls.add('openInstallPermissionSettings');
    return true;
  }

  @override
  Future<int> getApkVersionCode(String path) async {
    calls.add('getApkVersionCode');
    return 5;
  }

  @override
  Future<int> getCurrentVersionCode() async {
    calls.add('getCurrentVersionCode');
    return 2;
  }

  @override
  Future<String> getApkSignerSha256(String path) async {
    calls.add('getApkSignerSha256');
    return List<String>.filled(64, 'a').join();
  }

  @override
  Future<void> installApk(String path) async {
    calls.add('installApk');
  }

  @override
  Stream<AndroidInstallResult> get onInstallResult =>
      const Stream<AndroidInstallResult>.empty();
}

void main() {
  group('仅 Android 平台门（BR-004 / AC-004 / EX-004）', () {
    test(
      'isAndroidPlatformProvider 是平台判定单一注入点并驱动 updateFeatureIsAndroidProvider',
      () {
        final ProviderContainer android = ProviderContainer(
          overrides: [isAndroidPlatformProvider.overrideWithValue(true)],
        );
        addTearDown(android.dispose);
        expect(android.read(isAndroidPlatformProvider), isTrue);
        expect(android.read(updateFeatureIsAndroidProvider), isTrue);

        final ProviderContainer other = ProviderContainer(
          overrides: [isAndroidPlatformProvider.overrideWithValue(false)],
        );
        addTearDown(other.dispose);
        expect(other.read(isAndroidPlatformProvider), isFalse);
        expect(other.read(updateFeatureIsAndroidProvider), isFalse);
      },
    );

    test('非 Android：releaseSourceProvider 始终使用 GitHubReleaseSource', () {
      final ProviderContainer container = ProviderContainer(
        overrides: [isAndroidPlatformProvider.overrideWithValue(false)],
      );
      addTearDown(container.dispose);
      final ReleaseSource source = container.read(releaseSourceProvider);
      expect(source, isA<GitHubReleaseSource>());
      expect(source, isNot(isA<RelayReleaseSource>()));
      expect(
        createReleaseSource(
          relayBaseUrl: 'https://update.example.com',
          isAndroid: false,
        ),
        isA<GitHubReleaseSource>(),
      );
    });

    test('非 Android：updateCheckSchedulerProvider 在 15s 与 24h/48h 均不触发检查', () {
      fakeAsync((FakeAsync async) {
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(channel: UpdateChannel.edge),
        );
        final _CountingReleaseSource source = _CountingReleaseSource();
        final ProviderContainer container = ProviderContainer(
          overrides: [
            isAndroidPlatformProvider.overrideWithValue(false),
            updateSettingsStoreProvider.overrideWithValue(store),
            releaseSourceProvider.overrideWithValue(source),
          ],
        );
        final UpdateCheckScheduler scheduler = container.read(
          updateCheckSchedulerProvider,
        );
        unawaited(scheduler.start());
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 15));
        async.flushMicrotasks();
        expect(source.fetchCalls, 0, reason: '15s 启动延迟后不自动检查');
        async.elapse(const Duration(hours: 48));
        async.flushMicrotasks();
        expect(source.fetchCalls, 0, reason: '24h/48h 周期不自动检查');
        expect(store.settings.lastAutoCheckAt, isNull);
        container.dispose();
      });
    });

    test('Android 注入：updateCheckSchedulerProvider 15s 后触发自动检查', () {
      fakeAsync((FakeAsync async) {
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(channel: UpdateChannel.edge),
        );
        final _CountingReleaseSource source = _CountingReleaseSource();
        final ProviderContainer container = ProviderContainer(
          overrides: [
            isAndroidPlatformProvider.overrideWithValue(true),
            updateSettingsStoreProvider.overrideWithValue(store),
            releaseSourceProvider.overrideWithValue(source),
          ],
        );
        final UpdateCheckScheduler scheduler = container.read(
          updateCheckSchedulerProvider,
        );
        unawaited(scheduler.start());
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 15));
        async.flushMicrotasks();
        expect(source.fetchCalls, 1);
        container.dispose();
      });
    });

    test(
      '非 Android：收到新版本不出 banner、不自动下载、不触发 getNetworkStatus/installApk',
      () async {
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(channel: UpdateChannel.edge),
        );
        final _RecordingBridge bridge = _RecordingBridge();
        final ProviderContainer container = ProviderContainer(
          overrides: [
            isAndroidPlatformProvider.overrideWithValue(false),
            updateSettingsStoreProvider.overrideWithValue(store),
            androidUpdateBridgeProvider.overrideWithValue(bridge),
          ],
        );
        addTearDown(container.dispose);

        final UpdateNoticeController notice = container.read(
          updateNoticeControllerProvider.notifier,
        );
        await notice.considerResult(_result());
        expect(
          container.read(updateNoticeControllerProvider),
          isNull,
          reason: '非 Android 不出提醒',
        );

        final UpdateDownloadController download = container.read(
          updateDownloadControllerProvider.notifier,
        );
        await download.considerCandidate(
          UpdateDownloadCandidate(
            release: _release(),
            abis: const <String>['arm64-v8a'],
          ),
        );
        await download.retryFromScheduler();
        expect(
          container.read(updateDownloadControllerProvider).status,
          UpdateDownloadStatus.idle,
        );

        await container.read(updateInstallerControllerProvider.future);
        await container
            .read(updateInstallerControllerProvider.notifier)
            .installLatest(_release());
        await container
            .read(updateInstallerControllerProvider.notifier)
            .handleInstallResult(
              const AndroidInstallResult(
                status: AndroidInstallStatus.success,
                message: '安装完成',
              ),
            );
        expect(
          container
              .read(updateInstallerControllerProvider)
              .value!
              .lastInstallResult,
          isNull,
        );
        expect(store.writeCount, 0);
        expect(bridge.calls, isEmpty);
      },
    );

    testWidgets('非 Android：挂载 UpdateCheckBootstrap 不启动调度器、不触发检查与安装', (
      WidgetTester tester,
    ) async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      var checkCalls = 0;
      final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
        settingsStore: store,
        isAndroid: false,
        checkForUpdate: () async {
          checkCalls += 1;
          return _result();
        },
      );
      addTearDown(scheduler.dispose);
      final _RecordingBridge bridge = _RecordingBridge();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            isAndroidPlatformProvider.overrideWithValue(false),
            updateSettingsStoreProvider.overrideWithValue(store),
            updateCheckSchedulerProvider.overrideWithValue(scheduler),
            androidUpdateBridgeProvider.overrideWithValue(bridge),
          ],
          child: const MaterialApp(
            home: UpdateCheckBootstrap(child: Scaffold(body: Text('child'))),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 20));
      await tester.pump(const Duration(hours: 24));
      expect(checkCalls, 0);
      expect(scheduler.isStarted, isFalse);
      expect(bridge.calls, isEmpty);
      expect(find.text('child'), findsOneWidget);
    });
  });
}
