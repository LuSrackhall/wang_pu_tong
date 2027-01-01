import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/data/github_release_source.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';

class _FakeReleaseSource implements ReleaseSource {
  _FakeReleaseSource(this.releases);

  final List<ReleaseInfo> releases;
  int fetchCount = 0;

  @override
  Future<List<ReleaseInfo>> fetchReleases() async {
    fetchCount += 1;
    return releases;
  }

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async {
    return const <String, String>{};
  }
}

class _ChecksumReleaseSource implements ReleaseSource {
  _ChecksumReleaseSource(this.releases, this.checksums);

  final List<ReleaseInfo> releases;
  final Map<String, String> checksums;

  @override
  Future<List<ReleaseInfo>> fetchReleases() async => releases;

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async {
    return checksums;
  }
}

class _ThrowingChecksumReleaseSource implements ReleaseSource {
  _ThrowingChecksumReleaseSource(this.releases);

  final List<ReleaseInfo> releases;

  @override
  Future<List<ReleaseInfo>> fetchReleases() async => releases;

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async {
    throw const UpdateSourceException('HTTP 500');
  }
}

class _MemorySettingsStore implements UpdateSettingsStore {
  _MemorySettingsStore([UpdateSettings? initial])
    : _settings = initial ?? UpdateSettings.defaults();

  UpdateSettings _settings;

  @override
  Future<UpdateSettings> read() async => _settings;

  @override
  Future<void> write(UpdateSettings settings) async {
    _settings = settings;
  }
}

ReleaseInfo _release({
  required String tag,
  required DateTime publishedAt,
  bool prerelease = false,
  String body = '',
  List<ReleaseAsset> assets = const <ReleaseAsset>[],
}) {
  return ReleaseInfo(
    tagName: tag,
    name: tag,
    prerelease: prerelease,
    publishedAt: publishedAt,
    body: body,
    assets: assets,
  );
}

void main() {
  group('selectLatest', () {
    test('stable 渠道忽略预发布与非语义化标签，选择最新稳定版', () {
      final List<ReleaseInfo> releases = <ReleaseInfo>[
        _release(tag: 'v0.1.0', publishedAt: DateTime.utc(2026, 12, 1)),
        _release(tag: 'v0.2.0', publishedAt: DateTime.utc(2026, 12, 5)),
        _release(
          tag: 'v0.3.0',
          publishedAt: DateTime.utc(2026, 12, 6),
          prerelease: true,
        ),
        _release(
          tag: 'edge-20261206-0300-abcdef0',
          publishedAt: DateTime.utc(2026, 12, 6),
          prerelease: true,
        ),
      ];
      final ReleaseInfo? latest = UpdateService.selectLatest(
        releases,
        UpdateChannel.stable,
      );
      expect(latest?.tagName, 'v0.2.0');
    });

    test('edge 渠道选择发布时间最新的 edge 标签', () {
      final List<ReleaseInfo> releases = <ReleaseInfo>[
        _release(
          tag: 'edge-20261205-0300-aaaaaaa',
          publishedAt: DateTime.utc(2026, 12, 5),
          prerelease: true,
        ),
        _release(
          tag: 'edge-20261206-0300-bbbbbbb',
          publishedAt: DateTime.utc(2026, 12, 6),
          prerelease: true,
        ),
        _release(tag: 'v0.2.0', publishedAt: DateTime.utc(2026, 12, 7)),
      ];
      final ReleaseInfo? latest = UpdateService.selectLatest(
        releases,
        UpdateChannel.edge,
      );
      expect(latest?.tagName, 'edge-20261206-0300-bbbbbbb');
    });

    test('没有匹配渠道的版本时返回 null', () {
      final List<ReleaseInfo> releases = <ReleaseInfo>[
        _release(
          tag: 'v0.2.0',
          publishedAt: DateTime.utc(2026, 12, 5),
          prerelease: true,
        ),
      ];
      expect(
        UpdateService.selectLatest(releases, UpdateChannel.stable),
        isNull,
      );
      expect(UpdateService.selectLatest(releases, UpdateChannel.edge), isNull);
    });
  });

  group('版本比较', () {
    test('compareVersions 支持 v 前缀、构建号与位数补齐', () {
      expect(UpdateService.compareVersions('v0.2.0', '0.1.9'), greaterThan(0));
      expect(UpdateService.compareVersions('0.1.0+1', '0.1.0'), 0);
      expect(UpdateService.compareVersions('0.1', '0.1.0'), 0);
      expect(UpdateService.compareVersions('0.0.9', '0.1.0'), lessThan(0));
    });

    test('stable 渠道仅在新版本号更大时提示更新', () {
      final ReleaseInfo release = _release(
        tag: 'v0.2.0',
        publishedAt: DateTime.utc(2026, 12, 5),
      );
      expect(
        UpdateService.isUpdateAvailable(
          release: release,
          channel: UpdateChannel.stable,
          currentVersion: '0.1.0+1',
        ),
        isTrue,
      );
      expect(
        UpdateService.isUpdateAvailable(
          release: release,
          channel: UpdateChannel.stable,
          currentVersion: '0.2.0+3',
        ),
        isFalse,
      );
    });

    test('edge 渠道按构建时间与发布时间比较', () {
      final ReleaseInfo release = _release(
        tag: 'edge-20261206-0300-bbbbbbb',
        publishedAt: DateTime.utc(2026, 12, 6, 3),
        prerelease: true,
      );
      expect(
        UpdateService.isUpdateAvailable(
          release: release,
          channel: UpdateChannel.edge,
          currentVersion: '0.1.0',
          buildTimestamp: DateTime.utc(2026, 12, 5),
        ),
        isTrue,
      );
      expect(
        UpdateService.isUpdateAvailable(
          release: release,
          channel: UpdateChannel.edge,
          currentVersion: '0.1.0',
          buildTimestamp: DateTime.utc(2026, 12, 7),
        ),
        isFalse,
      );
    });

    test('edge 渠道同一提交的 release 不提示更新', () {
      final ReleaseInfo release = _release(
        tag: 'edge-20261206-0300-bbbbbbb',
        publishedAt: DateTime.utc(2026, 12, 6, 3),
        prerelease: true,
      );
      expect(
        UpdateService.isUpdateAvailable(
          release: release,
          channel: UpdateChannel.edge,
          currentVersion: '0.1.0',
          buildCommitSha: 'bbbbbbb1234567890abcdef1234567890abcdef12',
          buildTimestamp: DateTime.utc(2026, 12, 5),
        ),
        isFalse,
      );
      expect(
        UpdateService.isUpdateAvailable(
          release: release,
          channel: UpdateChannel.edge,
          currentVersion: '0.1.0',
          buildCommitSha: 'ccccccc1234567890abcdef1234567890abcdef12',
          buildTimestamp: DateTime.utc(2026, 12, 5),
        ),
        isTrue,
      );
    });
  });

  group('UpdateService', () {
    test('checkForUpdate 使用持久化的渠道并返回最新版本', () async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FakeReleaseSource source = _FakeReleaseSource(<ReleaseInfo>[
        _release(
          tag: 'edge-20261206-0300-bbbbbbb',
          publishedAt: DateTime.utc(2026, 12, 6, 3),
          prerelease: true,
        ),
        _release(tag: 'v0.2.0', publishedAt: DateTime.utc(2026, 12, 7)),
      ]);
      final UpdateService service = UpdateService(
        source: source,
        settingsStore: store,
        currentVersion: '0.1.0+1',
        buildTimestamp: DateTime.utc(2026, 12, 5),
        clock: () => DateTime.utc(2026, 12, 8),
      );

      final UpdateCheckResult result = await service.checkForUpdate();

      expect(result.channel, UpdateChannel.edge);
      expect(result.latest?.tagName, 'edge-20261206-0300-bbbbbbb');
      expect(result.updateAvailable, isTrue);
      expect(result.checkedAt, DateTime.utc(2026, 12, 8));
      expect(source.fetchCount, 1);
    });

    test('setChannel 持久化后影响后续检查', () async {
      final _MemorySettingsStore store = _MemorySettingsStore();
      final _FakeReleaseSource source = _FakeReleaseSource(<ReleaseInfo>[
        _release(
          tag: 'edge-20261206-0300-bbbbbbb',
          publishedAt: DateTime.utc(2026, 12, 6, 3),
          prerelease: true,
        ),
        _release(tag: 'v0.2.0', publishedAt: DateTime.utc(2026, 12, 7)),
      ]);
      final UpdateService service = UpdateService(
        source: source,
        settingsStore: store,
        currentVersion: '0.1.0+1',
      );
      await service.setChannel(UpdateChannel.edge);
      final UpdateCheckResult result = await service.checkForUpdate();
      expect((await store.read()).channel, UpdateChannel.edge);
      expect(result.latest?.tagName, 'edge-20261206-0300-bbbbbbb');
    });

    test('checkForUpdate channelOverride 按指定渠道选择且不写设置', () async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.stable),
      );
      final _FakeReleaseSource source = _FakeReleaseSource(<ReleaseInfo>[
        _release(
          tag: 'edge-20261206-0300-bbbbbbb',
          publishedAt: DateTime.utc(2026, 12, 6, 3),
          prerelease: true,
        ),
        _release(tag: 'v0.2.0', publishedAt: DateTime.utc(2026, 12, 7)),
      ]);
      final UpdateService service = UpdateService(
        source: source,
        settingsStore: store,
        currentVersion: '0.1.0+1',
      );

      final UpdateCheckResult result = await service.checkForUpdate(
        channelOverride: UpdateChannel.edge,
      );

      expect(result.channel, UpdateChannel.edge);
      expect(result.latest?.tagName, 'edge-20261206-0300-bbbbbbb');
      expect((await store.read()).channel, UpdateChannel.stable);
    });

    test('findInstallerAsset 优先选择 setup 安装包', () {
      final ReleaseInfo release = _release(
        tag: 'v0.2.0',
        publishedAt: DateTime.utc(2026, 12, 5),
        assets: const <ReleaseAsset>[
          ReleaseAsset(
            name: 'wangputong-windows-x64-portable-0.2.0.zip',
            downloadUrl: 'https://example.test/portable.zip',
          ),
          ReleaseAsset(
            name: 'wangputong-setup-0.2.0-x64.exe',
            downloadUrl: 'https://example.test/setup.exe',
          ),
          ReleaseAsset(
            name: 'SHA256SUMS-windows.txt',
            downloadUrl: 'https://example.test/SHA256SUMS-windows.txt',
          ),
        ],
      );
      expect(
        UpdateService.findInstallerAsset(release)?.name,
        'wangputong-setup-0.2.0-x64.exe',
      );
    });
  });

  group('downloadInstaller', () {
    Future<HttpServer> startServer(List<int> bytes) async {
      final HttpServer server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      server.listen((HttpRequest request) async {
        request.response.add(bytes);
        await request.response.close();
      });
      return server;
    }

    ReleaseInfo releaseFor(HttpServer server, String assetName) {
      return _release(
        tag: 'v0.2.0',
        publishedAt: DateTime.utc(2026, 12, 5),
        assets: <ReleaseAsset>[
          ReleaseAsset(
            name: assetName,
            downloadUrl:
                'http://${server.address.address}:${server.port}/$assetName',
          ),
        ],
      );
    }

    test('校验和条目带 ./ 前缀时下载校验通过', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp(
        'wpt-update-download-',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final List<int> bytes = utf8.encode('installer-binary');
      final HttpServer server = await startServer(bytes);
      addTearDown(() => server.close(force: true));

      const String assetName = 'wangputong-setup-0.2.0-x64.exe';
      final ReleaseInfo release = releaseFor(server, assetName);
      final String digest = sha256.convert(bytes).toString();
      final Map<String, String> checksums = GitHubReleaseSource.parseChecksums(
        '$digest  ./$assetName\n',
      );
      final UpdateService service = UpdateService(
        source: _ChecksumReleaseSource(<ReleaseInfo>[release], checksums),
        settingsStore: _MemorySettingsStore(),
        tempDirectoryProvider: () async => tempDir,
      );

      final UpdateInstallResult result = await service.downloadInstaller(
        release,
      );

      expect(result.checksumVerified, isTrue);
      expect(result.installer.existsSync(), isTrue);
    });

    test('校验和非空但缺少安装包条目时删除文件并抛出 UpdateException', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp(
        'wpt-update-missing-',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final List<int> bytes = utf8.encode('installer-binary');
      final HttpServer server = await startServer(bytes);
      addTearDown(() => server.close(force: true));

      const String assetName = 'wangputong-setup-0.2.0-x64.exe';
      final ReleaseInfo release = releaseFor(server, assetName);
      final String digest = sha256.convert(bytes).toString();
      final Map<String, String> checksums = <String, String>{
        'other-file.zip': digest,
      };
      final UpdateService service = UpdateService(
        source: _ChecksumReleaseSource(<ReleaseInfo>[release], checksums),
        settingsStore: _MemorySettingsStore(),
        tempDirectoryProvider: () async => tempDir,
      );

      await expectLater(
        service.downloadInstaller(release),
        throwsA(
          isA<UpdateException>().having(
            (UpdateException error) => error.message,
            'message',
            contains('校验和文件缺少安装包'),
          ),
        ),
      );
      final File installer = File('${tempDir.path}/updates/$assetName');
      expect(installer.existsSync(), isFalse);
    });

    test('没有校验和资产时保持未校验兼容路径', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp(
        'wpt-update-nosums-',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final List<int> bytes = utf8.encode('installer-binary');
      final HttpServer server = await startServer(bytes);
      addTearDown(() => server.close(force: true));

      const String assetName = 'wangputong-setup-0.2.0-x64.exe';
      final ReleaseInfo release = releaseFor(server, assetName);
      final UpdateService service = UpdateService(
        source: _FakeReleaseSource(<ReleaseInfo>[release]),
        settingsStore: _MemorySettingsStore(),
        tempDirectoryProvider: () async => tempDir,
      );

      final UpdateInstallResult result = await service.downloadInstaller(
        release,
      );

      expect(result.checksumVerified, isFalse);
      expect(result.installer.existsSync(), isTrue);
    });
  });

  group('downloadAndroidInstaller', () {
    Future<HttpServer> startServer(
      List<int> bytes, {
      bool fail = false,
      void Function()? onRequest,
    }) async {
      final HttpServer server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      server.listen((HttpRequest request) async {
        onRequest?.call();
        if (fail) {
          request.response.statusCode = HttpStatus.internalServerError;
          await request.response.close();
          return;
        }
        request.response.contentLength = bytes.length;
        request.response.add(bytes);
        await request.response.close();
      });
      return server;
    }

    ReleaseInfo releaseFor(HttpServer server, String assetName) {
      return _release(
        tag: 'edge-20270102-0800-aaaaaaa',
        publishedAt: DateTime.utc(2027, 1, 2, 8),
        assets: <ReleaseAsset>[
          ReleaseAsset(
            name: assetName,
            downloadUrl:
                'http://${server.address.address}:${server.port}/$assetName',
          ),
        ],
      );
    }

    UpdateService serviceFor(
      Directory tempDir,
      ReleaseInfo release,
      Map<String, String> checksums, {
      List<Duration>? backoff,
      List<Duration>? delays,
    }) {
      return UpdateService(
        source: _ChecksumReleaseSource(<ReleaseInfo>[release], checksums),
        settingsStore: _MemorySettingsStore(),
        tempDirectoryProvider: () async => tempDir,
        networkRetryBackoff: backoff ?? const <Duration>[],
        retryDelay: (Duration duration) async {
          delays?.add(duration);
        },
      );
    }

    Future<Directory> freshTemp() =>
        Directory.systemTemp.createTemp('wpt-android-download-');

    test('正确校验和走 .part 写入并改名为 APK，checksumVerified 恒为 true', () async {
      final Directory tempDir = await freshTemp();
      addTearDown(() => tempDir.delete(recursive: true));
      final List<int> bytes = utf8.encode('apk-binary');
      final HttpServer server = await startServer(bytes);
      addTearDown(() => server.close(force: true));
      const String assetName = 'app-arm64-v8a-release.apk';
      final ReleaseInfo release = releaseFor(server, assetName);
      final String digest = sha256.convert(bytes).toString().toUpperCase();
      final UpdateService service = serviceFor(
        tempDir,
        release,
        <String, String>{assetName: digest},
      );

      final AndroidDownloadResult result = await service
          .downloadAndroidInstaller(release, release.assets.single);

      expect(result.checksumVerified, isTrue);
      expect(result.assetName, assetName);
      expect(result.installer.existsSync(), isTrue);
      expect(File('${result.installer.path}.part').existsSync(), isFalse);
      expect(
        sha256.convert(result.installer.readAsBytesSync()).toString(),
        digest.toLowerCase(),
      );
    });

    test('fetchChecksums 抛错、空表、缺条目、摘要不匹配均抛 UpdateException 且清理文件', () async {
      final Directory tempDir = await freshTemp();
      addTearDown(() => tempDir.delete(recursive: true));
      final List<int> bytes = utf8.encode('apk-binary');
      final HttpServer server = await startServer(bytes);
      addTearDown(() => server.close(force: true));
      const String assetName = 'app-arm64-v8a-release.apk';
      final ReleaseInfo release = releaseFor(server, assetName);
      final String digest = sha256.convert(bytes).toString();
      final File target = File('${tempDir.path}/updates/$assetName');

      final Map<String, Object?> cases = <String, Object?>{
        'empty': const <String, String>{},
        'missing': <String, String>{'other.apk': digest},
        'mismatch': <String, String>{
          assetName: List<String>.filled(64, '0').join(),
        },
      };
      for (final MapEntry<String, Object?> entry in cases.entries) {
        final UpdateService service = serviceFor(
          tempDir,
          release,
          entry.value as Map<String, String>,
        );
        await expectLater(
          service.downloadAndroidInstaller(release, release.assets.single),
          throwsA(isA<UpdateException>()),
          reason: entry.key,
        );
        expect(target.existsSync(), isFalse, reason: '${entry.key} target');
        expect(
          File('${target.path}.part').existsSync(),
          isFalse,
          reason: '${entry.key} part',
        );
      }

      final UpdateService throwingService = UpdateService(
        source: _ThrowingChecksumReleaseSource(<ReleaseInfo>[release]),
        settingsStore: _MemorySettingsStore(),
        tempDirectoryProvider: () async => tempDir,
        networkRetryBackoff: const <Duration>[],
      );
      await expectLater(
        throwingService.downloadAndroidInstaller(
          release,
          release.assets.single,
        ),
        throwsA(
          isA<UpdateException>().having(
            (UpdateException error) => error.message,
            'message',
            contains('SHA256SUMS'),
          ),
        ),
      );
      expect(target.existsSync(), isFalse);
      expect(File('${target.path}.part').existsSync(), isFalse);
    });

    test('网络失败重试 2 次、退避 2s/5s，且不保留 .part 残留', () async {
      final Directory tempDir = await freshTemp();
      addTearDown(() => tempDir.delete(recursive: true));
      final HttpServer server = await startServer(<int>[], fail: true);
      addTearDown(() => server.close(force: true));
      const String assetName = 'app-arm64-v8a-release.apk';
      final ReleaseInfo release = releaseFor(server, assetName);
      int requests = 0;
      final List<Duration> delays = <Duration>[];
      final UpdateService service = serviceFor(
        tempDir,
        release,
        const <String, String>{},
        backoff: const <Duration>[Duration(seconds: 2), Duration(seconds: 5)],
        delays: delays,
      );
      final int initialRequests = requests;
      final int retryCount = service.networkRetryBackoff.length;

      await expectLater(
        service.downloadAndroidInstaller(release, release.assets.single),
        throwsA(isA<UpdateException>()),
      );
      expect(requests - initialRequests, retryCount + 1);
      expect(delays, const <Duration>[
        Duration(seconds: 2),
        Duration(seconds: 5),
      ]);
      expect(
        File('${tempDir.path}/updates/$assetName.part').existsSync(),
        isFalse,
      );
    });

    test('onProgress 随下载分块回调 0..1 的进度', () async {
      final Directory tempDir = await freshTemp();
      addTearDown(() => tempDir.delete(recursive: true));
      final List<int> bytes = utf8.encode('apk-binary-with-progress');
      final HttpServer server = await startServer(bytes);
      addTearDown(() => server.close(force: true));
      const String assetName = 'app-arm64-v8a-release.apk';
      final ReleaseInfo release = releaseFor(server, assetName);
      final String digest = sha256.convert(bytes).toString();
      final UpdateService service = serviceFor(
        tempDir,
        release,
        <String, String>{assetName: digest},
      );
      final List<double> progress = <double>[];

      await service.downloadAndroidInstaller(
        release,
        release.assets.single,
        onProgress: progress.add,
      );

      expect(progress, isNotEmpty);
      expect(progress.last, 1.0);
      expect(
        progress.every((double value) => value >= 0 && value <= 1),
        isTrue,
      );
    });
  });

  group('文件与解析', () {
    test('FileUpdateSettingsStore 读写渠道', () async {
      final Directory directory = await Directory.systemTemp.createTemp(
        'wpt-update-settings-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final FileUpdateSettingsStore store = FileUpdateSettingsStore(
        directoryProvider: () async => directory,
      );

      expect((await store.read()).channel, UpdateChannel.buildDefault);
      await store.write(const UpdateSettings(channel: UpdateChannel.edge));
      expect((await store.read()).channel, UpdateChannel.edge);
    });

    test('parseChecksums 解析 sha256sum 格式', () {
      const String content =
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  wangputong-setup-0.2.0-x64.exe\n'
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb *wangputong-windows-x64-portable-0.2.0.zip\n'
          'not-a-hash  ignored.txt\n';
      final Map<String, String> checksums = GitHubReleaseSource.parseChecksums(
        content,
      );
      expect(checksums.keys, contains('wangputong-setup-0.2.0-x64.exe'));
      expect(
        checksums.keys,
        contains('wangputong-windows-x64-portable-0.2.0.zip'),
      );
      expect(checksums.keys, isNot(contains('ignored.txt')));
    });

    test('parseChecksums 去除 ./ 前缀并支持 *./ 与含空格文件名', () {
      const String content =
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  ./wangputong-setup-0.2.0-x64.exe\n'
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb *./wangputong-windows-x64-portable-0.2.0.zip\n'
          'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc  my installer file.exe\n'
          'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd\n'
          'not-a-hash  ignored.txt\n';
      final Map<String, String> checksums = GitHubReleaseSource.parseChecksums(
        content,
      );
      expect(
        checksums['wangputong-setup-0.2.0-x64.exe'],
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );
      expect(
        checksums['wangputong-windows-x64-portable-0.2.0.zip'],
        'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      );
      expect(
        checksums['my installer file.exe'],
        'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
      );
      expect(checksums.keys, isNot(contains('ignored.txt')));
      expect(checksums, hasLength(3));
    });

    test('findChecksumAsset 优先选择 SHA256SUMS-windows.txt', () {
      final ReleaseInfo release = _release(
        tag: 'v0.2.0',
        publishedAt: DateTime.utc(2026, 12, 5),
        assets: const <ReleaseAsset>[
          ReleaseAsset(
            name: 'SHA256SUMS',
            downloadUrl: 'https://example.test/SHA256SUMS',
          ),
          ReleaseAsset(
            name: 'SHA256SUMS-windows.txt',
            downloadUrl: 'https://example.test/SHA256SUMS-windows.txt',
          ),
        ],
      );
      expect(
        GitHubReleaseSource.findChecksumAsset(release)?.name,
        'SHA256SUMS-windows.txt',
      );
    });

    test('ReleaseInfo.fromJson 解析资产与版本', () {
      final ReleaseInfo release = ReleaseInfo.fromJson(<String, Object?>{
        'tag_name': 'v0.2.0',
        'name': 'v0.2.0',
        'prerelease': false,
        'published_at': '2026-12-05T10:00:00Z',
        'body': 'release notes',
        'assets': <Object?>[
          <String, Object?>{
            'name': 'wangputong-setup-0.2.0-x64.exe',
            'browser_download_url': 'https://example.test/setup.exe',
            'size': 1234,
          },
        ],
      });
      expect(release.version, '0.2.0');
      expect(release.isStableSemver, isTrue);
      expect(release.assets.single.name, 'wangputong-setup-0.2.0-x64.exe');
      expect(release.assets.single.size, 1234);
    });
  });
}
