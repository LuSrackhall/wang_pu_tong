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
import 'package:pos_app/features/updates/domain/update_channel.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';
import 'package:pos_app/features/updates/update_page.dart';

const String _releaseTag = 'edge-20270102-0900-eeeeeee';
const String _signatureConflictMessage =
    '当前安装包与设备签名不一致：可能为签名不一致的旧 debug 包，请先备份数据后卸载重装，不能直接覆盖安装（APK 签名证书指纹不一致）';

class _FakeBridge extends AndroidUpdateBridge {
  bool permissionGranted = true;
  int installApkCalls = 0;

  @override
  Future<bool> getInstallPermissionStatus() async => permissionGranted;

  @override
  Future<List<String>> getDeviceAbis() async => const <String>['arm64-v8a'];

  @override
  Future<int> getApkVersionCode(String path) async => 5;

  @override
  Future<int> getCurrentVersionCode() async => 2;

  @override
  Future<void> installApk(String path) async {
    installApkCalls += 1;
  }

  @override
  Stream<AndroidInstallResult> get onInstallResult =>
      const Stream<AndroidInstallResult>.empty();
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

class _FakeBackupGuard extends UpdateBackupGuard {
  int calls = 0;

  @override
  Future<UpdateBackupResult> ensureBackup() async {
    calls += 1;
    return const UpdateBackupResult(filePath: '/tmp/wang_pu_tong_auto_ok.json');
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

class _FailedDownloadController extends UpdateDownloadController {
  @override
  UpdateDownloadState build() => const UpdateDownloadState(
    status: UpdateDownloadStatus.failed,
    errorMessage: _signatureConflictMessage,
  );
}

ProviderContainer _makeContainer({
  required _MemorySettingsStore store,
  required _FakeBridge bridge,
  UpdateDownloadController Function()? downloadController,
  _FakeBackupGuard? backupGuard,
}) {
  return ProviderContainer(
    overrides: [
      updateFeatureIsAndroidProvider.overrideWithValue(true),
      updateSettingsStoreProvider.overrideWithValue(store),
      androidUpdateBridgeProvider.overrideWithValue(bridge),
      updateDownloadControllerProvider.overrideWith(
        downloadController ?? _ReadyDownloadController.new,
      ),
      updateBackupGuardProvider.overrideWithValue(
        backupGuard ?? _FakeBackupGuard(),
      ),
    ],
  );
}

void main() {
  group('签名不一致旧 debug 包（BR-023 / AC-021 / OQ-015）', () {
    test('安装回调 signatureConflict=true 映射为 failure 并持久化标志', () async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FakeBridge bridge = _FakeBridge();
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
              status: AndroidInstallStatus.failure,
              message: 'INSTALL_FAILED_UPDATE_INCOMPATIBLE',
              signatureConflict: true,
            ),
          );

      final UpdateInstallState state = container
          .read(updateInstallerControllerProvider)
          .value!;
      expect(state.signatureConflict, isTrue);
      expect(state.lastInstallResult!['status'], 'failure');
      expect(state.lastInstallResult!['signatureConflict'], isTrue);
      expect(state.notice!.text, contains('安装失败'));
    });

    test('message 含 signatures do not match 也识别为签名冲突', () async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FakeBridge bridge = _FakeBridge();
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
              status: AndroidInstallStatus.failure,
              message: 'Package install failed: signatures do not match',
            ),
          );

      final UpdateInstallState state = container
          .read(updateInstallerControllerProvider)
          .value!;
      expect(state.signatureConflict, isTrue);
      expect(state.lastInstallResult!['signatureConflict'], isTrue);
    });

    test('冷启动时 lastInstallResult 的 signatureConflict 标志恢复提示状态', () async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(
          channel: UpdateChannel.edge,
          lastInstallResult: <String, dynamic>{
            'status': 'failure',
            'tag': _releaseTag,
            'message': 'INSTALL_FAILED_UPDATE_INCOMPATIBLE',
            'at': '2027-01-02T00:00:00.000Z',
            'signatureConflict': true,
          },
        ),
      );
      final _FakeBridge bridge = _FakeBridge();
      final ProviderContainer container = _makeContainer(
        store: store,
        bridge: bridge,
      );
      addTearDown(container.dispose);

      final UpdateInstallState state = await container.read(
        updateInstallerControllerProvider.future,
      );
      expect(state.signatureConflict, isTrue);
    });

    testWidgets('UpdatePage 展示 update-signature-conflict-hint 与备份入口并调用备份', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(
          channel: UpdateChannel.edge,
          lastInstallResult: <String, dynamic>{
            'status': 'failure',
            'tag': _releaseTag,
            'message': 'INSTALL_FAILED_UPDATE_INCOMPATIBLE',
            'at': '2027-01-02T00:00:00.000Z',
            'signatureConflict': true,
          },
        ),
      );
      final _FakeBridge bridge = _FakeBridge();
      final _FakeBackupGuard backupGuard = _FakeBackupGuard();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            updateFeatureIsAndroidProvider.overrideWithValue(true),
            updateSettingsStoreProvider.overrideWithValue(store),
            androidUpdateBridgeProvider.overrideWithValue(bridge),
            updateDownloadControllerProvider.overrideWith(
              _ReadyDownloadController.new,
            ),
            updateBackupGuardProvider.overrideWithValue(backupGuard),
          ],
          child: const MaterialApp(home: UpdatePage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('update-signature-conflict-hint')),
        findsOneWidget,
      );
      expect(find.textContaining('签名不一致'), findsWidgets);
      expect(find.textContaining('备份后'), findsWidgets);
      expect(find.textContaining('卸载重装'), findsWidgets);
      expect(find.text('忽略签名继续安装'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('update-signature-conflict-backup')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('update-signature-conflict-backup')),
      );
      await tester.pumpAndSettle();
      expect(backupGuard.calls, 1);
    });

    testWidgets('下载签名校验不一致（download.errorMessage）时也展示冲突提示', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FakeBridge bridge = _FakeBridge();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            updateFeatureIsAndroidProvider.overrideWithValue(true),
            updateSettingsStoreProvider.overrideWithValue(store),
            androidUpdateBridgeProvider.overrideWithValue(bridge),
            updateDownloadControllerProvider.overrideWith(
              _FailedDownloadController.new,
            ),
            updateBackupGuardProvider.overrideWithValue(_FakeBackupGuard()),
          ],
          child: const MaterialApp(home: UpdatePage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('update-signature-conflict-hint')),
        findsOneWidget,
      );
    });
  });
}
