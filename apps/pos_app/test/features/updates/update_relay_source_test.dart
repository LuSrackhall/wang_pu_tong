import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/application/update_controller.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/data/github_release_source.dart';
import 'package:pos_app/features/updates/data/update_relay_source.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';

const String _arm64Sha =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const String _arm32Sha =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

class _RelayServerState {
  _RelayServerState(this.body, this.statusCode);

  String body;
  int statusCode;
  int requestCount = 0;
  Uri? lastUri;
}

class _RelayServer {
  _RelayServer(this.server, this.state);

  final HttpServer server;
  final _RelayServerState state;

  String get baseUrl => 'http://${server.address.address}:${server.port}';

  static Future<_RelayServer> start({
    required String body,
    int statusCode = HttpStatus.ok,
  }) async {
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final _RelayServerState state = _RelayServerState(body, statusCode);
    server.listen((HttpRequest request) async {
      state.requestCount += 1;
      state.lastUri = request.uri;
      request.response.statusCode = state.statusCode;
      request.response.headers.contentType = ContentType(
        'application',
        'json',
        charset: 'utf-8',
      );
      request.response.write(state.body);
      await request.response.close();
    });
    return _RelayServer(server, state);
  }

  Future<void> close() => server.close(force: true);
}

class _MemorySettingsStore implements UpdateSettingsStore {
  _MemorySettingsStore(this._settings);

  UpdateSettings _settings;

  @override
  Future<UpdateSettings> read() async => _settings;

  @override
  Future<void> write(UpdateSettings settings) async {
    _settings = settings;
  }
}

String _manifestBody({String tag = 'edge-20270101-1500-abcdef0'}) {
  return jsonEncode(<String, Object?>{
    'tag_name': tag,
    'published_at': '2027-01-01T15:00:00Z',
    'assets': <Map<String, Object?>>[
      <String, Object?>{
        'name': 'app-arm64-v8a-release.apk',
        'size': 12000001,
        'sha256': _arm64Sha.toUpperCase(),
        'download_url':
            'https://relay.example/v1/android/download/app-arm64-v8a-release.apk',
      },
      <String, Object?>{
        'name': 'app-armeabi-v7a-release.apk',
        'size': 11000002,
        'sha256': _arm32Sha,
        'download_url':
            'https://relay.example/v1/android/download/app-armeabi-v7a-release.apk',
      },
    ],
  });
}

void main() {
  group('RelayReleaseSource', () {
    test('manifest 映射为 ReleaseInfo 且 download_url 保持中转地址', () async {
      final _RelayServer server = await _RelayServer.start(
        body: _manifestBody(),
      );
      addTearDown(server.close);
      final RelayReleaseSource source = RelayReleaseSource(
        baseUrl: server.baseUrl,
      );

      final releases = await source.fetchReleases();

      expect(releases, hasLength(1));
      final release = releases.single;
      expect(release.tagName, 'edge-20270101-1500-abcdef0');
      expect(release.isEdge, isTrue);
      expect(release.prerelease, isTrue);
      expect(release.publishedAt, DateTime.utc(2027, 1, 1, 15));
      expect(release.assets, hasLength(2));
      expect(release.assets.first.name, 'app-arm64-v8a-release.apk');
      expect(release.assets.first.size, 12000001);
      expect(
        release.assets.first.downloadUrl,
        'https://relay.example/v1/android/download/app-arm64-v8a-release.apk',
      );
      expect(server.state.lastUri?.path, '/v1/android/latest');
      expect(server.state.lastUri?.queryParameters, <String, String>{
        'channel': 'edge',
      });
    });

    test('fetchChecksums 直接提供 manifest sha256（小写键值）并复用已拉取清单', () async {
      final _RelayServer server = await _RelayServer.start(
        body: _manifestBody(),
      );
      addTearDown(server.close);
      final RelayReleaseSource source = RelayReleaseSource(
        baseUrl: server.baseUrl,
      );

      final release = (await source.fetchReleases()).single;
      final Map<String, String> checksums = await source.fetchChecksums(
        release,
      );

      expect(checksums, <String, String>{
        'app-arm64-v8a-release.apk': _arm64Sha,
        'app-armeabi-v7a-release.apk': _arm32Sha,
      });
      expect(server.state.requestCount, 1);
    });

    test('未先 fetchReleases 时 fetchChecksums 主动拉取 manifest', () async {
      final _RelayServer server = await _RelayServer.start(
        body: _manifestBody(),
      );
      addTearDown(server.close);
      final RelayReleaseSource source = RelayReleaseSource(
        baseUrl: server.baseUrl,
      );
      final release = (await source.fetchReleases()).single;

      final _RelayServer secondServer = await _RelayServer.start(
        body: _manifestBody(),
      );
      addTearDown(secondServer.close);
      final RelayReleaseSource freshSource = RelayReleaseSource(
        baseUrl: secondServer.baseUrl,
      );

      final Map<String, String> checksums = await freshSource.fetchChecksums(
        release,
      );

      expect(checksums['app-arm64-v8a-release.apk'], _arm64Sha);
      expect(secondServer.state.requestCount, 1);
    });

    test('baseUrl 末尾斜杠与路径前缀规范化', () async {
      final _RelayServer server = await _RelayServer.start(
        body: _manifestBody(),
      );
      addTearDown(server.close);
      final RelayReleaseSource source = RelayReleaseSource(
        baseUrl: '${server.baseUrl}/relay/',
      );

      await source.fetchReleases();

      expect(server.state.lastUri?.path, '/relay/v1/android/latest');
      expect(server.state.lastUri?.queryParameters['channel'], 'edge');
    });

    test('HTTP 非 200 时抛 UpdateSourceException', () async {
      final _RelayServer server = await _RelayServer.start(
        body: '{"error":"github_releases_failed"}',
        statusCode: HttpStatus.badGateway,
      );
      addTearDown(server.close);
      final RelayReleaseSource source = RelayReleaseSource(
        baseUrl: server.baseUrl,
      );

      await expectLater(
        source.fetchReleases(),
        throwsA(isA<UpdateSourceException>()),
      );
    });

    test('manifest 缺少 tag_name 或 assets 为空映射时安全处理', () async {
      final _RelayServer missingTagServer = await _RelayServer.start(
        body: '{"assets":[]}',
      );
      addTearDown(missingTagServer.close);
      await expectLater(
        RelayReleaseSource(baseUrl: missingTagServer.baseUrl).fetchReleases(),
        throwsA(isA<UpdateSourceException>()),
      );

      final _RelayServer emptyAssetsServer = await _RelayServer.start(
        body: '{"tag_name":"edge-20270101-1500-abcdef0"}',
      );
      addTearDown(emptyAssetsServer.close);
      final releases = await RelayReleaseSource(
        baseUrl: emptyAssetsServer.baseUrl,
      ).fetchReleases();
      expect(releases.single.assets, isEmpty);
    });
  });

  group('releaseSourceProvider 数据源选择', () {
    test('Android 且 GC_UPDATE_RELAY_URL 非空时使用 RelayReleaseSource', () {
      expect(
        createReleaseSource(
          relayBaseUrl: 'https://update.example.com',
          isAndroid: true,
        ),
        isA<RelayReleaseSource>(),
      );
    });

    test('relay 地址为空时 Android 回退 GitHubReleaseSource', () {
      expect(
        createReleaseSource(relayBaseUrl: '  ', isAndroid: true),
        isA<GitHubReleaseSource>(),
      );
    });

    test('非 Android 即使配置 relay 地址仍使用 GitHubReleaseSource', () {
      expect(
        createReleaseSource(
          relayBaseUrl: 'https://update.example.com',
          isAndroid: false,
        ),
        isA<GitHubReleaseSource>(),
      );
    });

    test('releaseSourceProvider override 后驱动 updateServiceProvider', () async {
      final _RelayServer server = await _RelayServer.start(
        body: _manifestBody(tag: 'edge-20270101-1600-fedcba9'),
      );
      addTearDown(server.close);
      final RelayReleaseSource relaySource = RelayReleaseSource(
        baseUrl: server.baseUrl,
      );
      final ProviderContainer container = ProviderContainer(
        overrides: [
          releaseSourceProvider.overrideWithValue(relaySource),
          updateSettingsStoreProvider.overrideWithValue(
            _MemorySettingsStore(
              const UpdateSettings(channel: UpdateChannel.edge),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(releaseSourceProvider), same(relaySource));
      final UpdateCheckResult result = await container
          .read(updateServiceProvider)
          .checkForUpdate();
      expect(result.channel, UpdateChannel.edge);
      expect(result.latest?.tagName, 'edge-20270101-1600-fedcba9');
    });
  });
}
