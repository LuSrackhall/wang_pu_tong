import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/application/update_backup_guard.dart';
import 'package:pos_app/features/updates/application/update_busy_gate.dart';
import 'package:pos_app/features/updates/application/update_controller.dart';
import 'package:pos_app/features/updates/application/update_download_controller.dart';
import 'package:pos_app/features/updates/application/update_install_controller.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';
import 'package:pos_app/features/updates/update_page.dart';

const String _releaseTag = 'edge-20270102-0800-aaaaaaa';

class _FakeAndroidUpdateBridge extends AndroidUpdateBridge {
  bool permissionGranted = false;
  int openSettingsCalls = 0;
  int installApkCalls = 0;
  String? lastInstallPath;
  final StreamController<AndroidInstallResult> _results =
      StreamController<AndroidInstallResult>.broadcast();

  @override
  Future<bool> getInstallPermissionStatus() async => permissionGranted;

  @override
  Future<bool> openInstallPermissionSettings() async {
    openSettingsCalls += 1;
    return true;
  }

  @override
  Future<List<String>> getDeviceAbis() async => const <String>['arm64-v8a'];

  @override
  Future<int> getApkVersionCode(String path) async => 2;

  @override
  Future<int> getCurrentVersionCode() async => 1;

  @override
  Future<void> installApk(String path) async {
    installApkCalls += 1;
    lastInstallPath = path;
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
      filePath: '/tmp/wang_pu_tong_auto_test.json',
    );
  }
}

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

class _ReadyDownloadController extends UpdateDownloadController {
  @override
  UpdateDownloadState build() => const UpdateDownloadState(
    status: UpdateDownloadStatus.ready,
    downloadedFilePath: '/tmp/verified.apk',
    tag: _releaseTag,
  );
}

ReleaseInfo _release() {
  return ReleaseInfo(
    tagName: _releaseTag,
    name: 'edge',
    prerelease: true,
    publishedAt: DateTime.utc(2027, 1, 2, 8),
    body: '',
    assets: const <ReleaseAsset>[],
  );
}

ProviderContainer _makeContainer({
  required _MemorySettingsStore store,
  required _FakeAndroidUpdateBridge bridge,
}) {
  return ProviderContainer(
    overrides: [
      updateFeatureIsAndroidProvider.overrideWithValue(true),
      updateSettingsStoreProvider.overrideWithValue(store),
      androidUpdateBridgeProvider.overrideWithValue(bridge),
      updateDownloadControllerProvider.overrideWith(
        _ReadyDownloadController.new,
      ),
      updateBackupGuardProvider.overrideWithValue(_FakeBackupGuard()),
    ],
  );
}

void main() {
  group('安装未知来源授权引导（BR-016 / AC-014 / OQ-008）', () {
    test('首次未授权显示引导并持久化 unknownSourcesGuideShown，点去授权调系统设置', () async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FakeAndroidUpdateBridge bridge = _FakeAndroidUpdateBridge();
      final ProviderContainer container = _makeContainer(
        store: store,
        bridge: bridge,
      );
      addTearDown(container.dispose);

      await container.read(updateInstallerControllerProvider.future);
      final UpdateInstallerController controller = container.read(
        updateInstallerControllerProvider.notifier,
      );
      await controller.installLatest(_release());

      final UpdateInstallState state = container
          .read(updateInstallerControllerProvider)
          .value!;
      expect(state.guideVisible, isTrue);
      expect(state.permissionGranted, isFalse);
      expect(store.settings.unknownSourcesGuideShown, isTrue);
      expect(bridge.openSettingsCalls, 0, reason: '首次只展示非模态引导，不自动跳设置');

      await controller.openPermissionSettings();
      expect(bridge.openSettingsCalls, 1);
    });

    test('从系统设置返回（resumed）复检已授权后收起引导并继续安装', () async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FakeAndroidUpdateBridge bridge = _FakeAndroidUpdateBridge();
      final ProviderContainer container = _makeContainer(
        store: store,
        bridge: bridge,
      );
      addTearDown(container.dispose);

      await container.read(updateInstallerControllerProvider.future);
      final UpdateInstallerController controller = container.read(
        updateInstallerControllerProvider.notifier,
      );
      await controller.installLatest(_release());
      expect(
        container.read(updateInstallerControllerProvider).value!.guideVisible,
        isTrue,
      );

      bridge.permissionGranted = true;
      await controller.onAppResumed();

      final UpdateInstallState state = container
          .read(updateInstallerControllerProvider)
          .value!;
      expect(state.guideVisible, isFalse);
      expect(state.permissionGranted, isTrue);
      expect(bridge.installApkCalls, 1);
      expect(bridge.lastInstallPath, '/tmp/verified.apk');
    });

    test('非首次（unknownSourcesGuideShown=true）未授权只展示常驻入口，不自动跳设置', () async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(
          channel: UpdateChannel.edge,
          unknownSourcesGuideShown: true,
        ),
      );
      final _FakeAndroidUpdateBridge bridge = _FakeAndroidUpdateBridge();
      final ProviderContainer container = _makeContainer(
        store: store,
        bridge: bridge,
      );
      addTearDown(container.dispose);

      await container.read(updateInstallerControllerProvider.future);
      final UpdateInstallerController controller = container.read(
        updateInstallerControllerProvider.notifier,
      );
      await controller.installLatest(_release());
      expect(
        container.read(updateInstallerControllerProvider).value!.guideVisible,
        isTrue,
      );
      expect(store.writeCount, 0);
      expect(bridge.openSettingsCalls, 0);

      await controller.onAppResumed();
      expect(
        container.read(updateInstallerControllerProvider).value!.guideVisible,
        isTrue,
      );
      expect(bridge.installApkCalls, 0);
      expect(bridge.openSettingsCalls, 0);
    });

    testWidgets(
      '更新页显示 update-permission-guide 卡片，点按钮调 openInstallPermissionSettings',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1200, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(channel: UpdateChannel.edge),
        );
        final _FakeAndroidUpdateBridge bridge = _FakeAndroidUpdateBridge();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              updateFeatureIsAndroidProvider.overrideWithValue(true),
              updateSettingsStoreProvider.overrideWithValue(store),
              androidUpdateBridgeProvider.overrideWithValue(bridge),
              updateDownloadControllerProvider.overrideWith(
                _ReadyDownloadController.new,
              ),
              updateBackupGuardProvider.overrideWithValue(_FakeBackupGuard()),
            ],
            child: const MaterialApp(home: UpdatePage()),
          ),
        );
        await tester.pumpAndSettle();

        final ProviderContainer container = ProviderScope.containerOf(
          tester.element(find.byType(UpdatePage)),
        );
        await container
            .read(updateInstallerControllerProvider.notifier)
            .installLatest(_release());
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('update-permission-guide')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('update-permission-open-settings')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('update-permission-open-settings')),
        );
        await tester.pump();
        expect(bridge.openSettingsCalls, 1);
      },
    );
  });
}
