// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/application/update_controller.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/data/github_release_source.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';
import 'package:pos_app/features/updates/update_page.dart';

class _FakeReleaseSource implements ReleaseSource {
  _FakeReleaseSource(this.releases);

  final List<ReleaseInfo> releases;

  @override
  Future<List<ReleaseInfo>> fetchReleases() async => releases;

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async {
    return const <String, String>{};
  }
}

class _ThrowingReleaseSource implements ReleaseSource {
  @override
  Future<List<ReleaseInfo>> fetchReleases() async {
    throw const UpdateSourceException('网络错误');
  }

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async {
    return const <String, String>{};
  }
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

void main() {
  testWidgets('更新页展示渠道并检查到新版本', (WidgetTester tester) async {
    final _MemorySettingsStore settingsStore = _MemorySettingsStore(
      const UpdateSettings(channel: UpdateChannel.stable),
    );
    final _FakeReleaseSource source = _FakeReleaseSource(<ReleaseInfo>[
      ReleaseInfo(
        tagName: 'v0.2.0',
        name: 'v0.2.0',
        prerelease: false,
        publishedAt: DateTime.utc(2026, 12, 5),
        body: '修复若干问题',
        assets: const <ReleaseAsset>[],
      ),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateSettingsStoreProvider.overrideWithValue(settingsStore),
          releaseSourceProvider.overrideWithValue(source),
        ],
        child: const MaterialApp(home: UpdatePage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('应用更新'), findsOneWidget);
    expect(find.text('当前版本'), findsOneWidget);
    expect(find.text('Stable（稳定）'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('update-check-button')));
    await tester.pumpAndSettle();

    expect(find.text('发现新版本：v0.2.0'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('update-install-button')),
      findsOneWidget,
    );
  });

  testWidgets('更新页展示构建注入的当前版本', (WidgetTester tester) async {
    final UpdateService service = UpdateService(
      source: _FakeReleaseSource(const <ReleaseInfo>[]),
      settingsStore: _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.stable),
      ),
      currentVersion: '0.2.0+42',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [updateServiceProvider.overrideWithValue(service)],
        child: const MaterialApp(home: UpdatePage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('0.2.0+42'), findsOneWidget);
    expect(find.textContaining('0.1.0+1'), findsNothing);
  });

  test('setChannel 检查失败时不写文件且保持旧渠道', () async {
    final _MemorySettingsStore settingsStore = _MemorySettingsStore(
      const UpdateSettings(channel: UpdateChannel.stable),
    );
    final UpdateService service = UpdateService(
      source: _ThrowingReleaseSource(),
      settingsStore: settingsStore,
    );
    final ProviderContainer container = ProviderContainer(
      overrides: [updateServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);

    await container.read(updateControllerProvider.future);
    await container
        .read(updateControllerProvider.notifier)
        .setChannel(UpdateChannel.edge);

    expect((await settingsStore.read()).channel, UpdateChannel.stable);
    final UpdateViewState? state = container
        .read(updateControllerProvider)
        .value;
    expect(state?.settings.channel, UpdateChannel.stable);
    expect(state?.message, contains('切换渠道失败'));
  });
}
