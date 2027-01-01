import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';
import 'package:pos_app/features/updates/application/update_backup_guard.dart';
import 'package:pos_app/features/updates/application/update_busy_gate.dart';
import 'package:pos_app/features/updates/application/update_controller.dart';
import 'package:pos_app/features/updates/application/update_download_controller.dart';
import 'package:pos_app/features/updates/application/update_install_controller.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/application/update_version_guard.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';

const String _releaseTag = 'edge-20270102-0900-ddddddd';

class _VersionFakeBridge extends AndroidUpdateBridge {
  _VersionFakeBridge({
    this.apkVersionCode = 2,
    this.currentVersionCode = 1,
    this.throwOnApk = false,
  });

  final int apkVersionCode;
  final int currentVersionCode;
  final bool throwOnApk;

  @override
  Future<int> getApkVersionCode(String path) async {
    if (throwOnApk) {
      throw const AndroidUpdateBridgeException('getApkVersionCode 未实现');
    }
    return apkVersionCode;
  }

  @override
  Future<int> getCurrentVersionCode() async => currentVersionCode;
}

class _RecordingBridge extends AndroidUpdateBridge {
  _RecordingBridge(this.log);

  final List<String> log;
  int installApkCalls = 0;

  @override
  Future<int> getApkVersionCode(String path) async {
    log.add('getApkVersionCode');
    return 5;
  }

  @override
  Future<int> getCurrentVersionCode() async {
    log.add('getCurrentVersionCode');
    return 2;
  }

  @override
  Future<bool> getInstallPermissionStatus() async {
    log.add('getInstallPermissionStatus');
    return true;
  }

  @override
  Future<List<String>> getDeviceAbis() async => const <String>['arm64-v8a'];

  @override
  Future<void> installApk(String path) async {
    log.add('installApk');
    installApkCalls += 1;
  }

  @override
  Stream<AndroidInstallResult> get onInstallResult =>
      const Stream<AndroidInstallResult>.empty();
}

class _RecordingDownloadController extends UpdateDownloadController {
  _RecordingDownloadController(this.log);

  final List<String> log;

  @override
  UpdateDownloadState build() {
    log.add('verified');
    return const UpdateDownloadState(
      status: UpdateDownloadStatus.ready,
      downloadedFilePath: '/tmp/verified.apk',
      tag: _releaseTag,
    );
  }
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

ReleaseInfo _release() {
  return ReleaseInfo(
    tagName: _releaseTag,
    name: 'edge',
    prerelease: true,
    publishedAt: DateTime.utc(2027, 1, 2, 9),
    body: '',
    assets: const <ReleaseAsset>[],
  );
}

void main() {
  group('UpdateVersionGuard 防降级（BR-022 / AC-020 / OQ-014）', () {
    test('apkVc < currentVc 拒绝安装并给出明确文案', () async {
      final UpdateVersionGuard guard = UpdateVersionGuard(
        bridge: _VersionFakeBridge(apkVersionCode: 1, currentVersionCode: 2),
      );
      await expectLater(
        guard.ensureNotDowngrade('/tmp/app.apk'),
        throwsA(
          isA<UpdateException>().having(
            (UpdateException error) => error.message,
            'message',
            '安装包版本号（1）不高于当前版本（2），已阻止降级安装',
          ),
        ),
      );
    });

    test('apkVc == currentVc 也拒绝（BR-022 的 <=）', () async {
      final UpdateVersionGuard guard = UpdateVersionGuard(
        bridge: _VersionFakeBridge(apkVersionCode: 2, currentVersionCode: 2),
      );
      await expectLater(
        guard.ensureNotDowngrade('/tmp/app.apk'),
        throwsA(
          isA<UpdateException>().having(
            (UpdateException error) => error.message,
            'message',
            contains('已阻止降级安装'),
          ),
        ),
      );
    });

    test('apkVc <= 0 拒绝（fail-closed）', () async {
      final UpdateVersionGuard guard = UpdateVersionGuard(
        bridge: _VersionFakeBridge(apkVersionCode: 0, currentVersionCode: 1),
      );
      await expectLater(
        guard.ensureNotDowngrade('/tmp/app.apk'),
        throwsA(
          isA<UpdateException>().having(
            (UpdateException error) => error.message,
            'message',
            contains('安装包版本号无效'),
          ),
        ),
      );
    });

    test('apkVc > currentVc 通过', () async {
      final UpdateVersionGuard guard = UpdateVersionGuard(
        bridge: _VersionFakeBridge(apkVersionCode: 3, currentVersionCode: 2),
      );
      await expectLater(guard.ensureNotDowngrade('/tmp/app.apk'), completes);
    });

    test('读取版本号异常时拒绝（fail-closed）', () async {
      final UpdateVersionGuard guard = UpdateVersionGuard(
        bridge: _VersionFakeBridge(throwOnApk: true),
      );
      await expectLater(
        guard.ensureNotDowngrade('/tmp/app.apk'),
        throwsA(
          isA<UpdateException>().having(
            (UpdateException error) => error.message,
            'message',
            contains('读取安装包版本号失败'),
          ),
        ),
      );
    });

    test(
      '正常安装路径调用顺序：强制校验通过 → 防降级 → 权限检查 → ensureBackup → installApk',
      () async {
        final List<String> log = <String>[];
        final _RecordingBridge bridge = _RecordingBridge(log);
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(channel: UpdateChannel.edge),
        );
        final Directory dir = Directory.systemTemp.createTempSync(
          'wpt_version_guard_order_',
        );
        addTearDown(() => dir.deleteSync(recursive: true));
        final UpdateBackupGuard backupGuard = UpdateBackupGuard(
          directoryProvider: () async => dir,
          exportBackup: (String savePath) async {
            log.add('ensureBackup');
            await File(savePath).writeAsString('backup');
            return BackupExportResult(
              filePath: savePath,
              eventCount: 1,
              contentHash: 'hash',
              from: null,
              to: null,
            );
          },
        );
        final ProviderContainer container = ProviderContainer(
          overrides: [
            updateFeatureIsAndroidProvider.overrideWithValue(true),
            updateSettingsStoreProvider.overrideWithValue(store),
            androidUpdateBridgeProvider.overrideWithValue(bridge),
            updateDownloadControllerProvider.overrideWith(
              () => _RecordingDownloadController(log),
            ),
            updateBackupGuardProvider.overrideWithValue(backupGuard),
          ],
        );
        addTearDown(container.dispose);

        await container.read(updateInstallerControllerProvider.future);
        await container
            .read(updateInstallerControllerProvider.notifier)
            .installLatest(_release());

        expect(log, <String>[
          'verified',
          'getApkVersionCode',
          'getCurrentVersionCode',
          'getInstallPermissionStatus',
          'ensureBackup',
          'installApk',
        ]);
        expect(bridge.installApkCalls, 1);
      },
    );

    test('防降级失败时不触发备份、不调用 installApk', () async {
      final List<String> log = <String>[];
      final _BlockingVersionBridge bridge = _BlockingVersionBridge(log);
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      int backupCalls = 0;
      final Directory dir = Directory.systemTemp.createTempSync(
        'wpt_version_guard_block_',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final UpdateBackupGuard backupGuard = UpdateBackupGuard(
        directoryProvider: () async => dir,
        exportBackup: (String savePath) async {
          backupCalls += 1;
          await File(savePath).writeAsString('backup');
          return BackupExportResult(
            filePath: savePath,
            eventCount: 1,
            contentHash: 'hash',
            from: null,
            to: null,
          );
        },
      );
      final ProviderContainer container = ProviderContainer(
        overrides: [
          updateFeatureIsAndroidProvider.overrideWithValue(true),
          updateSettingsStoreProvider.overrideWithValue(store),
          androidUpdateBridgeProvider.overrideWithValue(bridge),
          updateDownloadControllerProvider.overrideWith(
            () => _RecordingDownloadController(log),
          ),
          updateBackupGuardProvider.overrideWithValue(backupGuard),
        ],
      );
      addTearDown(container.dispose);

      await container.read(updateInstallerControllerProvider.future);
      await container
          .read(updateInstallerControllerProvider.notifier)
          .installLatest(_release());

      final UpdateInstallState state = container
          .read(updateInstallerControllerProvider)
          .value!;
      expect(state.message, contains('已阻止降级安装'));
      expect(backupCalls, 0);
      expect(bridge.installApkCalls, 0);
    });
  });
}

class _BlockingVersionBridge extends _RecordingBridge {
  _BlockingVersionBridge(super.log);

  @override
  Future<int> getApkVersionCode(String path) async => 1;
}
