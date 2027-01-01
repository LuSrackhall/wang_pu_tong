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

const String _releaseTag = 'edge-20270102-0800-bbbbbbb';

class _FakeAndroidUpdateBridge extends AndroidUpdateBridge {
  bool permissionGranted = true;
  int installApkCalls = 0;
  final StreamController<AndroidInstallResult> _results =
      StreamController<AndroidInstallResult>.broadcast();

  @override
  Future<bool> getInstallPermissionStatus() async => permissionGranted;

  @override
  Future<List<String>> getDeviceAbis() async => const <String>['arm64-v8a'];

  @override
  Future<int> getApkVersionCode(String path) async => 2;

  @override
  Future<int> getCurrentVersionCode() async => 1;

  @override
  Future<void> installApk(String path) async {
    installApkCalls += 1;
  }

  @override
  Stream<AndroidInstallResult> get onInstallResult => _results.stream;
}

class _FakeBackupGuard extends UpdateBackupGuard {
  @override
  Future<UpdateBackupResult> ensureBackup() async {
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
  group('安装结果回传与持久化（BR-020 / AC-018 / OQ-023）', () {
    test('success 终态写入 lastInstallResult 并生成 SnackBar 提示', () async {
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
      await controller.handleInstallResult(
        const AndroidInstallResult(
          status: AndroidInstallStatus.success,
          message: '安装完成',
        ),
      );

      final UpdateInstallState state = container
          .read(updateInstallerControllerProvider)
          .value!;
      expect(state.notice!.text, '安装成功');
      expect(state.lastInstallResult!['status'], 'success');
      expect(state.lastInstallResult!['tag'], _releaseTag);
      expect(state.lastInstallResult!['message'], '安装完成');
      expect(
        DateTime.tryParse(state.lastInstallResult!['at'] as String),
        isNotNull,
      );
      expect(store.settings.lastInstallResult, state.lastInstallResult);
    });

    test('failure / canceled 终态文案与状态分别正确', () async {
      for (final (AndroidInstallStatus status, String expected) in [
        (AndroidInstallStatus.failure, '安装失败：签名不一致'),
        (AndroidInstallStatus.canceled, '已取消安装'),
      ]) {
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(channel: UpdateChannel.edge),
        );
        final _FakeAndroidUpdateBridge bridge = _FakeAndroidUpdateBridge();
        final ProviderContainer container = _makeContainer(
          store: store,
          bridge: bridge,
        );
        await container.read(updateInstallerControllerProvider.future);
        final UpdateInstallerController controller = container.read(
          updateInstallerControllerProvider.notifier,
        );
        await controller.installLatest(_release());
        await controller.handleInstallResult(
          AndroidInstallResult(status: status, message: '签名不一致'),
        );
        final UpdateInstallState state = container
            .read(updateInstallerControllerProvider)
            .value!;
        expect(state.notice!.text, expected);
        expect(state.lastInstallResult!['status'], isNot('success'));
        container.dispose();
      }
    });

    test('lastInstallResult 写入存储后重启（新容器）仍可读并展示', () async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FakeAndroidUpdateBridge bridge = _FakeAndroidUpdateBridge();
      final ProviderContainer container = _makeContainer(
        store: store,
        bridge: bridge,
      );
      await container.read(updateInstallerControllerProvider.future);
      await container
          .read(updateInstallerControllerProvider.notifier)
          .handleInstallResult(
            const AndroidInstallResult(
              status: AndroidInstallStatus.success,
              message: '安装完成',
            ),
          );
      container.dispose();

      final ProviderContainer restarted = _makeContainer(
        store: store,
        bridge: bridge,
      );
      addTearDown(restarted.dispose);
      final UpdateInstallState state = await restarted.read(
        updateInstallerControllerProvider.future,
      );
      expect(state.lastInstallResult!['status'], 'success');
    });

    testWidgets(
      'UpdatePage 顶部展示 update-last-install-result 卡片且终态弹出 update-install-result SnackBar',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1200, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(
            channel: UpdateChannel.edge,
            lastInstallResult: <String, dynamic>{
              'status': 'success',
              'tag': _releaseTag,
              'message': '安装完成',
              'at': '2027-01-02T00:00:00.000Z',
            },
          ),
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
        expect(
          find.byKey(const ValueKey<String>('update-last-install-result')),
          findsOneWidget,
        );

        final ProviderContainer container = ProviderScope.containerOf(
          tester.element(find.byType(UpdatePage)),
        );
        await container
            .read(updateInstallerControllerProvider.notifier)
            .handleInstallResult(
              const AndroidInstallResult(
                status: AndroidInstallStatus.success,
                message: '安装完成',
              ),
            );
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('update-install-result')),
          findsOneWidget,
        );
        expect(find.text('安装成功'), findsOneWidget);
      },
    );

    test('pending_user_action 是中间态，不写 lastInstallResult、不弹终态提示', () async {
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
      await container
          .read(updateInstallerControllerProvider.notifier)
          .handleInstallResult(
            const AndroidInstallResult(
              status: AndroidInstallStatus.pendingUserAction,
              message: 'waiting',
            ),
          );
      final UpdateInstallState state = container
          .read(updateInstallerControllerProvider)
          .value!;
      expect(state.notice, isNull);
      expect(store.settings.lastInstallResult, isNull);
      expect(state.message, '等待系统安装确认');
    });
  });
}
