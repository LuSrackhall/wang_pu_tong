import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';

const List<ReleaseAsset> _allAndroidAssets = <ReleaseAsset>[
  ReleaseAsset(
    name: 'app-arm64-v8a-release.apk',
    downloadUrl: 'https://example.test/app-arm64-v8a-release.apk',
    size: 101,
  ),
  ReleaseAsset(
    name: 'app-armeabi-v7a-release.apk',
    downloadUrl: 'https://example.test/app-armeabi-v7a-release.apk',
    size: 102,
  ),
  ReleaseAsset(
    name: 'app-x86_64-release.apk',
    downloadUrl: 'https://example.test/app-x86_64-release.apk',
    size: 103,
  ),
  ReleaseAsset(
    name: 'app-release.aab',
    downloadUrl: 'https://example.test/app-release.aab',
    size: 201,
  ),
  ReleaseAsset(
    name: 'app-release.apk',
    downloadUrl: 'https://example.test/app-release.apk',
    size: 202,
  ),
  ReleaseAsset(
    name: 'wangputong-setup-0.1.0-x64.exe',
    downloadUrl: 'https://example.test/setup.exe',
    size: 301,
  ),
  ReleaseAsset(
    name: 'SHA256SUMS',
    downloadUrl: 'https://example.test/SHA256SUMS',
    size: 401,
  ),
];

ReleaseInfo _releaseWithAssets(List<ReleaseAsset> assets) {
  return ReleaseInfo(
    tagName: 'edge-20270101-1500-abcdef0',
    name: 'Edge abcdef0',
    prerelease: true,
    publishedAt: DateTime.utc(2027, 1, 1, 15),
    body: '',
    assets: assets,
  );
}

void main() {
  group('UpdateService.selectAndroidAsset', () {
    test('arm64-v8a 优先时命中 app-arm64-v8a-release.apk', () {
      final ReleaseAsset? selected = UpdateService.selectAndroidAsset(
        _releaseWithAssets(_allAndroidAssets),
        const <String>['arm64-v8a', 'armeabi-v7a'],
      );
      expect(selected?.name, 'app-arm64-v8a-release.apk');
      expect(selected?.size, 101);
    });

    test('armeabi-v7a 优先时命中 app-armeabi-v7a-release.apk', () {
      final ReleaseAsset? selected = UpdateService.selectAndroidAsset(
        _releaseWithAssets(_allAndroidAssets),
        const <String>['armeabi-v7a', 'arm64-v8a'],
      );
      expect(selected?.name, 'app-armeabi-v7a-release.apk');
    });

    test('x86_64 优先时命中 app-x86_64-release.apk', () {
      final ReleaseAsset? selected = UpdateService.selectAndroidAsset(
        _releaseWithAssets(_allAndroidAssets),
        const <String>['x86_64', 'arm64-v8a'],
      );
      expect(selected?.name, 'app-x86_64-release.apk');
    });

    test('严格按设备 supportedAbis 顺序跳过未提供的 ABI', () {
      final ReleaseAsset? selected = UpdateService.selectAndroidAsset(
        _releaseWithAssets(const <ReleaseAsset>[
          ReleaseAsset(
            name: 'app-x86_64-release.apk',
            downloadUrl: 'https://example.test/x64.apk',
          ),
        ]),
        const <String>['arm64-v8a', 'armeabi-v7a', 'x86_64'],
      );
      expect(selected?.name, 'app-x86_64-release.apk');
    });

    test('忽略不受支持的 ABI 名称（如 riscv64）继续向后匹配', () {
      final ReleaseAsset? selected = UpdateService.selectAndroidAsset(
        _releaseWithAssets(_allAndroidAssets),
        const <String>['riscv64', 'arm64-v8a'],
      );
      expect(selected?.name, 'app-arm64-v8a-release.apk');
    });

    test('app-release.aab 与未分 ABI 的 app-release.apk 永不选中', () {
      final ReleaseInfo release = _releaseWithAssets(const <ReleaseAsset>[
        ReleaseAsset(
          name: 'app-release.aab',
          downloadUrl: 'https://example.test/app-release.aab',
        ),
        ReleaseAsset(
          name: 'app-release.apk',
          downloadUrl: 'https://example.test/app-release.apk',
        ),
      ]);
      expect(
        UpdateService.selectAndroidAsset(release, const <String>[
          'arm64-v8a',
          'armeabi-v7a',
          'x86_64',
        ]),
        isNull,
      );
    });

    test('只有 Windows exe 或 SHA256SUMS 时返回 null', () {
      final ReleaseAsset? selected = UpdateService.selectAndroidAsset(
        _releaseWithAssets(const <ReleaseAsset>[
          ReleaseAsset(
            name: 'wangputong-setup-0.1.0-x64.exe',
            downloadUrl: 'https://example.test/setup.exe',
          ),
          ReleaseAsset(
            name: 'SHA256SUMS',
            downloadUrl: 'https://example.test/SHA256SUMS',
          ),
        ]),
        const <String>['arm64-v8a'],
      );
      expect(selected, isNull);
    });

    test('supportedAbis 为空或无匹配 ABI 时返回 null', () {
      final ReleaseInfo release = _releaseWithAssets(_allAndroidAssets);
      expect(
        UpdateService.selectAndroidAsset(release, const <String>[]),
        isNull,
      );
      expect(
        UpdateService.selectAndroidAsset(release, const <String>['riscv64']),
        isNull,
      );
    });

    test('Windows findInstallerAsset 行为保持不变', () {
      final ReleaseAsset? selected = UpdateService.findInstallerAsset(
        _releaseWithAssets(_allAndroidAssets),
      );
      expect(selected?.name, 'wangputong-setup-0.1.0-x64.exe');
    });
  });
}
