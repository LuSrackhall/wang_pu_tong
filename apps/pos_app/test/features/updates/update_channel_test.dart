import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';

void main() {
  group('UpdateChannel 默认渠道', () {
    test('fallback 为 edge', () {
      expect(UpdateChannel.fallback, UpdateChannel.edge);
    });

    test('GC_UPDATE_CHANNEL 构建期注入优先，未注入时回退 edge', () {
      const String configured = String.fromEnvironment('GC_UPDATE_CHANNEL');
      final UpdateChannel expected =
          UpdateChannel.fromCode(configured) ?? UpdateChannel.fallback;
      expect(UpdateChannel.buildDefault, expected);
      if (configured.isEmpty) {
        expect(UpdateChannel.buildDefault, UpdateChannel.edge);
      } else {
        expect(UpdateChannel.buildDefault, UpdateChannel.fromCode(configured));
        expect(UpdateChannel.buildDefault.code, configured);
      }
    });

    test('显式指定 stable 时 fromCode 结果覆盖 fallback，不删除 stable 选项', () {
      expect(
        UpdateChannel.fromCode('stable') ?? UpdateChannel.fallback,
        UpdateChannel.stable,
      );
      expect(UpdateChannel.fromCode('unknown'), isNull);
    });

    test('UpdateSettings.defaults 与无文件偏好读取使用 buildDefault', () async {
      expect(UpdateSettings.defaults().channel, UpdateChannel.buildDefault);

      final Directory directory = await Directory.systemTemp.createTemp(
        'wpt-update-channel-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final FileUpdateSettingsStore store = FileUpdateSettingsStore(
        directoryProvider: () async => directory,
      );
      expect((await store.read()).channel, UpdateChannel.buildDefault);
    });
  });
}
