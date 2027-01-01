import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';
import 'package:pos_app/features/updates/application/update_backup_guard.dart';
import 'package:pos_app/features/updates/application/update_busy_gate.dart';
import 'package:pos_app/features/updates/application/update_controller.dart';
import 'package:pos_app/features/updates/application/update_download_controller.dart';
import 'package:pos_app/features/updates/application/update_install_controller.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';

const String _releaseTag = 'edge-20270102-0900-ccccccc';

class _FakeBridge extends AndroidUpdateBridge {
  int installApkCalls = 0;

  @override
  Future<bool> getInstallPermissionStatus() async => true;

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
    publishedAt: DateTime.utc(2027, 1, 2, 9),
    body: '',
    assets: const <ReleaseAsset>[],
  );
}

ProviderContainer _makeContainer({
  required _MemorySettingsStore store,
  required _FakeBridge bridge,
  required UpdateBackupGuard backupGuard,
}) {
  return ProviderContainer(
    overrides: [
      updateFeatureIsAndroidProvider.overrideWithValue(true),
      updateSettingsStoreProvider.overrideWithValue(store),
      androidUpdateBridgeProvider.overrideWithValue(bridge),
      updateDownloadControllerProvider.overrideWith(
        _ReadyDownloadController.new,
      ),
      updateBackupGuardProvider.overrideWithValue(backupGuard),
    ],
  );
}

BackupExportResult _exportResult(String path) {
  return BackupExportResult(
    filePath: path,
    eventCount: 1,
    contentHash: 'hash',
    from: null,
    to: null,
  );
}

void main() {
  group('UpdateBackupGuard 升级前自动备份（BR-021 / AC-019 / OQ-024）', () {
    test(
      'ensureBackup 写 backups/auto/wang_pu_tong_auto_<yyyyMMdd_HHmmss>.json',
      () async {
        final Directory dir = Directory.systemTemp.createTempSync(
          'wpt_backup_guard_test_',
        );
        addTearDown(() => dir.deleteSync(recursive: true));
        String? capturedPath;
        final UpdateBackupGuard guard = UpdateBackupGuard(
          directoryProvider: () async => dir,
          exportBackup: (String savePath) async {
            capturedPath = savePath;
            await File(savePath).writeAsString('{"events":[]}');
            return _exportResult(savePath);
          },
          clock: () => DateTime(2027, 1, 2, 9, 30, 5),
        );

        final UpdateBackupResult result = await guard.ensureBackup();

        expect(
          capturedPath,
          '${dir.path}/backups/auto/wang_pu_tong_auto_20270102_093005.json',
        );
        expect(result.filePath, capturedPath);
        expect(File(capturedPath!).existsSync(), isTrue);
        expect(File(capturedPath!).lengthSync(), greaterThan(0));
      },
    );

    test('备份成功后只保留最新 3 份自动备份，旧 2 份被删，手动备份不动', () async {
      final Directory dir = Directory.systemTemp.createTempSync(
        'wpt_backup_guard_prune_',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final Directory autoDir = Directory('${dir.path}/backups/auto')
        ..createSync(recursive: true);
      for (int i = 1; i <= 4; i += 1) {
        final File file = File(
          '${autoDir.path}/wang_pu_tong_auto_20260101_00000$i.json',
        );
        file.writeAsStringSync('old-$i');
        file.setLastModifiedSync(DateTime(2026, 1, 1, 0, 0, i));
      }
      final File manual = File(
        '${dir.path}/backups/wang_pu_tong_backup_20260101_000000.json',
      );
      manual.writeAsStringSync('manual');

      final UpdateBackupGuard guard = UpdateBackupGuard(
        directoryProvider: () async => dir,
        exportBackup: (String savePath) async {
          await File(savePath).writeAsString('new');
          return _exportResult(savePath);
        },
        clock: () => DateTime(2027, 1, 2, 10, 0, 0),
      );

      await guard.ensureBackup();

      final List<String> autoNames =
          autoDir
              .listSync()
              .whereType<File>()
              .map((File file) => file.path.split('/').last)
              .toList()
            ..sort();
      expect(autoNames.length, 3);
      expect(
        autoNames.contains('wang_pu_tong_auto_20270102_100000.json'),
        isTrue,
      );
      expect(
        autoNames.contains('wang_pu_tong_auto_20260101_000001.json'),
        isFalse,
      );
      expect(
        autoNames.contains('wang_pu_tong_auto_20260101_000002.json'),
        isFalse,
      );
      expect(manual.existsSync(), isTrue);
      expect(manual.readAsStringSync(), 'manual');
    });

    test('备份抛错时抛 UpdateBackupException（fail-closed）', () async {
      final Directory dir = Directory.systemTemp.createTempSync(
        'wpt_backup_guard_error_',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final UpdateBackupGuard guard = UpdateBackupGuard(
        directoryProvider: () async => dir,
        exportBackup: (String savePath) async {
          throw const UpdateBackupException('磁盘已满');
        },
      );

      await expectLater(
        guard.ensureBackup(),
        throwsA(
          isA<UpdateBackupException>().having(
            (UpdateBackupException error) => error.message,
            'message',
            contains('磁盘已满'),
          ),
        ),
      );
    });

    test('产出文件为空或不存在时抛 UpdateBackupException', () async {
      final Directory dir = Directory.systemTemp.createTempSync(
        'wpt_backup_guard_empty_',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final UpdateBackupGuard emptyGuard = UpdateBackupGuard(
        directoryProvider: () async => dir,
        exportBackup: (String savePath) async {
          await File(savePath).writeAsString('');
          return _exportResult(savePath);
        },
      );
      await expectLater(
        emptyGuard.ensureBackup(),
        throwsA(
          isA<UpdateBackupException>().having(
            (UpdateBackupException error) => error.message,
            'message',
            contains('备份文件为空'),
          ),
        ),
      );

      final Directory missingDir = Directory.systemTemp.createTempSync(
        'wpt_backup_guard_missing_',
      );
      addTearDown(() => missingDir.deleteSync(recursive: true));
      final UpdateBackupGuard missingGuard = UpdateBackupGuard(
        directoryProvider: () async => missingDir,
        exportBackup: (String savePath) async => _exportResult(savePath),
      );
      await expectLater(
        missingGuard.ensureBackup(),
        throwsA(
          isA<UpdateBackupException>().having(
            (UpdateBackupException error) => error.message,
            'message',
            contains('备份文件不存在'),
          ),
        ),
      );
    });

    test('备份失败时更新安装状态为失败并阻断 installApk', () async {
      final Directory dir = Directory.systemTemp.createTempSync(
        'wpt_backup_guard_block_',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final _FakeBridge bridge = _FakeBridge();
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final UpdateBackupGuard guard = UpdateBackupGuard(
        directoryProvider: () async => dir,
        exportBackup: (String savePath) async {
          throw const UpdateBackupException('磁盘已满');
        },
      );
      final ProviderContainer container = _makeContainer(
        store: store,
        bridge: bridge,
        backupGuard: guard,
      );
      addTearDown(container.dispose);

      await container.read(updateInstallerControllerProvider.future);
      await container
          .read(updateInstallerControllerProvider.notifier)
          .installLatest(_release());

      final UpdateInstallState state = container
          .read(updateInstallerControllerProvider)
          .value!;
      expect(state.message, '升级前自动备份失败，已取消安装：磁盘已满');
      expect(state.installing, isFalse);
      expect(bridge.installApkCalls, 0);
    });

    test('备份成功后正常路径调用 installApk 一次', () async {
      final Directory dir = Directory.systemTemp.createTempSync(
        'wpt_backup_guard_ok_',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final _FakeBridge bridge = _FakeBridge();
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final UpdateBackupGuard guard = UpdateBackupGuard(
        directoryProvider: () async => dir,
        exportBackup: (String savePath) async {
          await File(savePath).writeAsString('backup');
          return _exportResult(savePath);
        },
      );
      final ProviderContainer container = _makeContainer(
        store: store,
        bridge: bridge,
        backupGuard: guard,
      );
      addTearDown(container.dispose);

      await container.read(updateInstallerControllerProvider.future);
      await container
          .read(updateInstallerControllerProvider.notifier)
          .installLatest(_release());

      expect(bridge.installApkCalls, 1);
      expect(
        Directory('${dir.path}/backups/auto').listSync().whereType<File>().any(
          (File file) => file.path.contains('wang_pu_tong_auto_'),
        ),
        isTrue,
      );
    });
  });
}
