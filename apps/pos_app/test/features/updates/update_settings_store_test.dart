import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';

void main() {
  late Directory tempDir;
  late FileUpdateSettingsStore store;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('update_settings_test_');
    store = FileUpdateSettingsStore(directoryProvider: () async => tempDir);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  File settingsFile() =>
      File('${tempDir.path}/${FileUpdateSettingsStore.relativePath}');

  test('默认设置包含 W2 新增字段默认值', () async {
    final UpdateSettings defaults = UpdateSettings.defaults();
    expect(defaults.channel, UpdateChannel.buildDefault);
    expect(defaults.autoCheckEnabled, isTrue);
    expect(defaults.autoCheckIntervalHours, 24);
    expect(defaults.startupDelaySeconds, 15);
    expect(defaults.snoozedUntil, isNull);
    expect(defaults.ignoredTag, isNull);
    expect(defaults.lastAutoCheckAt, isNull);
    expect(defaults.lastInstallResult, isNull);
    expect(defaults.unknownSourcesGuideShown, isFalse);

    final UpdateSettings readDefault = await store.read();
    expect(readDefault.channel, defaults.channel);
    expect(readDefault.autoCheckEnabled, isTrue);
    expect(readDefault.autoCheckIntervalHours, 24);
    expect(readDefault.startupDelaySeconds, 15);
    expect(readDefault.unknownSourcesGuideShown, isFalse);
  });

  test('A-012 旧 JSON（只有 channel）读取新字段取默认值且不丢 channel', () async {
    final File file = settingsFile();
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode(<String, Object?>{'channel': 'stable'}),
    );

    final UpdateSettings settings = await store.read();
    expect(settings.channel, UpdateChannel.stable);
    expect(settings.autoCheckEnabled, isTrue);
    expect(settings.autoCheckIntervalHours, 24);
    expect(settings.startupDelaySeconds, 15);
    expect(settings.snoozedUntil, isNull);
    expect(settings.ignoredTag, isNull);
    expect(settings.lastAutoCheckAt, isNull);
    expect(settings.lastInstallResult, isNull);
    expect(settings.unknownSourcesGuideShown, isFalse);
  });

  test('A-012 旧 JSON channel 非法时回退 buildDefault 且新字段取默认', () {
    final UpdateSettings settings = UpdateSettings.fromJson(<String, Object?>{
      'channel': 'unknown',
    });
    expect(settings.channel, UpdateChannel.buildDefault);
    expect(settings.autoCheckEnabled, isTrue);
    expect(settings.startupDelaySeconds, 15);
    expect(settings.autoCheckIntervalHours, 24);
  });

  test('新字段持久化 round-trip 后完整恢复', () async {
    final DateTime snoozedUntil = DateTime.utc(2027, 1, 2, 12, 30);
    final DateTime lastAutoCheckAt = DateTime.utc(2027, 1, 1, 12, 30);
    final UpdateSettings initial = UpdateSettings.defaults();
    final UpdateSettings toWrite = initial.copyWith(
      channel: UpdateChannel.stable,
      autoCheckEnabled: false,
      autoCheckIntervalHours: 12,
      startupDelaySeconds: 30,
      snoozedUntil: snoozedUntil,
      ignoredTag: 'edge-20270101-1200-abcdef0',
      lastAutoCheckAt: lastAutoCheckAt,
      lastInstallResult: <String, dynamic>{
        'status': 'success',
        'tag': 'edge-20270101-1200-abcdef0',
        'message': '安装完成',
        'at': '2027-01-01T12:35:00.000Z',
      },
      unknownSourcesGuideShown: true,
    );

    await store.write(toWrite);
    final UpdateSettings read = await store.read();

    expect(read.channel, UpdateChannel.stable);
    expect(read.autoCheckEnabled, isFalse);
    expect(read.autoCheckIntervalHours, 12);
    expect(read.startupDelaySeconds, 30);
    expect(read.snoozedUntil, snoozedUntil);
    expect(read.ignoredTag, 'edge-20270101-1200-abcdef0');
    expect(read.lastAutoCheckAt, lastAutoCheckAt);
    expect(read.lastInstallResult, <String, dynamic>{
      'status': 'success',
      'tag': 'edge-20270101-1200-abcdef0',
      'message': '安装完成',
      'at': '2027-01-01T12:35:00.000Z',
    });
    expect(read.unknownSourcesGuideShown, isTrue);
  });

  test('copyWith 支持清空可空字段并保留其他字段', () {
    final UpdateSettings base = UpdateSettings.defaults().copyWith(
      channel: UpdateChannel.stable,
      snoozedUntil: DateTime.utc(2027, 1, 2),
      ignoredTag: 'edge-x',
      lastInstallResult: <String, dynamic>{'status': 'failed'},
    );
    final UpdateSettings updated = base.copyWith(
      clearSnoozedUntil: true,
      clearIgnoredTag: true,
      clearLastInstallResult: true,
    );
    expect(updated.snoozedUntil, isNull);
    expect(updated.ignoredTag, isNull);
    expect(updated.lastInstallResult, isNull);
    expect(updated.channel, UpdateChannel.stable);
    expect(updated.autoCheckEnabled, isTrue);
  });

  test('部分字段缺失的旧 JSON 仅补缺省字段并保留已有新字段', () {
    final UpdateSettings settings = UpdateSettings.fromJson(<String, Object?>{
      'channel': 'edge',
      'autoCheckIntervalHours': 6,
      'snoozedUntil': '2027-01-03T08:00:00.000Z',
    });
    expect(settings.channel, UpdateChannel.edge);
    expect(settings.autoCheckIntervalHours, 6);
    expect(settings.snoozedUntil, DateTime.parse('2027-01-03T08:00:00.000Z'));
    expect(settings.autoCheckEnabled, isTrue);
    expect(settings.startupDelaySeconds, 15);
    expect(settings.ignoredTag, isNull);
    expect(settings.unknownSourcesGuideShown, isFalse);
  });
}
