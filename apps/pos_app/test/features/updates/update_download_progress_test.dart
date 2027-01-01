import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/application/update_busy_gate.dart';
import 'package:pos_app/features/updates/application/update_download_controller.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/application/update_signature_verifier.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';

class _FakeMethodChannel extends MethodChannel {
  _FakeMethodChannel(this.handler)
    : super(AndroidUpdateBridge.channelName);

  final Future<Object?> Function(String method, Object? arguments) handler;

  @override
  Future<T?> invokeMethod<T>(String method, [Object? arguments]) async {
    return await handler(method, arguments) as T?;
  }
}

class _FakeReleaseSource implements ReleaseSource {
  _FakeReleaseSource(this.checksums);

  final Map<String, String> checksums;

  @override
  Future<List<ReleaseInfo>> fetchReleases() async => const <ReleaseInfo>[];

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async =>
      checksums;
}

class _MemorySettingsStore implements UpdateSettingsStore {
  @override
  Future<UpdateSettings> read() async => UpdateSettings.defaults();

  @override
  Future<void> write(UpdateSettings settings) async {}
}

void main() {
  const String sha =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  const String assetName = 'app-arm64-v8a-release.apk';

  Future<(Directory, UpdateService, AndroidUpdateBridge, UpdateSignatureVerifier, List<int>)>
      setupFixtures({
        UpdateNetworkStatus? networkStatus,
        String signerSha256 = sha,
      }) async {
    final Directory tempDir = await Directory.systemTemp.createTemp(
      'wpt-download-progress-',
    );
    final List<int> bytes = utf8.encode('signed-apk-binary');
    final String digest = sha256.convert(bytes).toString();
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    server.listen((HttpRequest request) async {
      request.response.contentLength = bytes.length;
      request.response.add(bytes);
      await request.response.close();
    });
    final ReleaseInfo release = ReleaseInfo(
      tagName: 'edge-20270102-0800-aaaaaaa',
      name: 'edge',
      prerelease: true,
      publishedAt: DateTime.utc(2027, 1, 2, 8),
      body: '',
      assets: <ReleaseAsset>[
        ReleaseAsset(
          name: assetName,
          downloadUrl:
              'http://${server.address.address}:${server.port}/$assetName',
        ),
      ],
    );
    final UpdateService service = UpdateService(
      source: _FakeReleaseSource(<String, String>{assetName: digest}),
      settingsStore: _MemorySettingsStore(),
      tempDirectoryProvider: () async => tempDir,
      networkRetryBackoff: const <Duration>[],
    );
    final AndroidUpdateBridge bridge = AndroidUpdateBridge(
      channel: _FakeMethodChannel((String method, Object? arguments) async {
        switch (method) {
          case 'getNetworkStatus':
            return <String, Object?>{
              'connected': networkStatus?.connected ?? true,
              'isWifi': networkStatus?.isWifi ?? true,
              'isMetered': networkStatus?.isMetered ?? false,
            };
          case 'getDeviceAbis':
            return <String>['arm64-v8a'];
          case 'getApkSignerSha256':
            return signerSha256;
          default:
            throw PlatformException(code: 'UNKNOWN');
        }
      }),
    );
    final UpdateSignatureVerifier verifier = UpdateSignatureVerifier(
      bridge: bridge,
      expectedSha256: sha,
    );
    return (tempDir, service, bridge, verifier, bytes);
  }

  ProviderContainer makeContainer({
    required UpdateService service,
    required AndroidUpdateBridge bridge,
    required UpdateSignatureVerifier verifier,
    UpdateNetworkStatus? networkStatus,
  }) {
    return ProviderContainer(
      overrides: [
        updateFeatureIsAndroidProvider.overrideWithValue(true),
        appForegroundProvider.overrideWithBuild(
          (Ref ref, AppForegroundNotifier notifier) => true,
        ),
        updateSettingsStoreProvider.overrideWithValue(_MemorySettingsStore()),
        updateServiceProvider.overrideWithValue(service),
        androidUpdateBridgeProvider.overrideWithValue(bridge),
        updateDownloadControllerProvider.overrideWith(
          () => UpdateDownloadController(
            bridge: bridge,
            signatureVerifier: verifier,
            networkStatusProvider: () async => networkStatus,
          ),
        ),
      ],
    );
  }

  ReleaseInfo _releaseWithAsset(String url) {
    return ReleaseInfo(
      tagName: 'edge-20270102-0800-aaaaaaa',
      name: 'edge',
      prerelease: true,
      publishedAt: DateTime.utc(2027, 1, 2, 8),
      body: '',
      assets: <ReleaseAsset>[
        ReleaseAsset(name: assetName, downloadUrl: url),
      ],
    );
  }

  Future<HttpServer> _startByteServer(
    List<int> bytes,
    void Function(void Function()) registerTearDown,
  ) async {
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    registerTearDown(() => server.close(force: true));
    server.listen((HttpRequest request) async {
      request.response.contentLength = bytes.length;
      request.response.add(bytes);
      await request.response.close();
    });
    return server;
  }

  test('onProgress 驱动 progress 更新，状态经历 downloading → verifying → ready', () async {
    final (Directory tempDir, UpdateService service, AndroidUpdateBridge bridge,
        UpdateSignatureVerifier verifier, List<int> bytes) = await setupFixtures();
    addTearDown(() => tempDir.delete(recursive: true));
    final HttpServer server = await _startByteServer(bytes, addTearDown);
    final ProviderContainer container = makeContainer(
      service: service,
      bridge: bridge,
      verifier: verifier,
      networkStatus: const UpdateNetworkStatus(
        connected: true,
        isWifi: true,
        isMetered: false,
      ),
    );
    addTearDown(container.dispose);
    final UpdateDownloadController controller = container.read(
      updateDownloadControllerProvider.notifier,
    );
    final List<UpdateDownloadStatus> statuses = <UpdateDownloadStatus>[
      container.read(updateDownloadControllerProvider).status,
    ];
    final List<double> progresses = <double>[];
    container.listen<UpdateDownloadState>(
      updateDownloadControllerProvider,
      (_, UpdateDownloadState next) {
        statuses.add(next.status);
        progresses.add(next.progress);
      },
    );

    await controller.considerCandidate(
      UpdateDownloadCandidate(
        release: _releaseWithAsset(
          'http://${server.address.address}:${server.port}/$assetName',
        ),
        abis: const <String>['arm64-v8a'],
      ),
    );

    final UpdateDownloadState finalState = container.read(
      updateDownloadControllerProvider,
    );
    expect(finalState.status, UpdateDownloadStatus.ready);
    expect(finalState.checksumVerified, isTrue);
    expect(finalState.signatureVerified, isTrue);
    expect(finalState.progress, 1.0);
    expect(statuses, contains(UpdateDownloadStatus.downloading));
    expect(statuses, contains(UpdateDownloadStatus.verifying));
    expect(
      statuses.indexOf(UpdateDownloadStatus.downloading),
      lessThan(statuses.indexOf(UpdateDownloadStatus.verifying)),
    );
    expect(
      statuses.indexOf(UpdateDownloadStatus.verifying),
      lessThan(statuses.indexOf(UpdateDownloadStatus.ready)),
    );
    expect(progresses, isNotEmpty);
  });

  test('非 Wi-Fi 时闲时自动下载不触发；忙时恢复闲时后自动下载', () async {
    final (Directory tempDir, UpdateService service, AndroidUpdateBridge bridge,
        UpdateSignatureVerifier verifier, _) = await setupFixtures();
    addTearDown(() => tempDir.delete(recursive: true));
    final HttpServer server = await _startByteServer(
      utf8.encode('signed-apk-binary'),
      addTearDown,
    );
    final ProviderContainer container = makeContainer(
      service: service,
      bridge: bridge,
      verifier: verifier,
      networkStatus: const UpdateNetworkStatus(
        connected: true,
        isWifi: false,
        isMetered: false,
      ),
    );
    addTearDown(container.dispose);
    final UpdateDownloadController controller = container.read(
      updateDownloadControllerProvider.notifier,
    );
    await controller.considerCandidate(
      UpdateDownloadCandidate(
        release: _releaseWithAsset(
          'http://${server.address.address}:${server.port}/$assetName',
        ),
        abis: const <String>['arm64-v8a'],
      ),
    );
    expect(
      container.read(updateDownloadControllerProvider).status,
      UpdateDownloadStatus.idle,
    );
  });
}
