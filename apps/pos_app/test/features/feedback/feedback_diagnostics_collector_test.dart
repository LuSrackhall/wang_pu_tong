import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/app/app_info.dart';
import 'package:pos_app/app/device/device_info.dart';
import 'package:pos_app/app/logging/app_logger.dart';
import 'package:pos_app/features/feedback/data/feedback_diagnostics_collector.dart';
import 'package:pos_app/features/feedback/domain/feedback_models.dart';

void main() {
  const String storeId = '01J8ZQ4V7K2M9R5T3X6B8N0C1D';
  const String deviceId = 'device-abcdefghijklmnopqrstuvwxyz';

  test('采集全部诊断字段并脱敏店铺/设备 ID 与日志', () async {
    final DateTime now = DateTime.utc(2026, 12, 13, 4);
    final _FakeSource source = _FakeSource(
      deviceInfo: const DeviceInfo(
        appVersion: '1.2.3',
        platform: 'android',
        osVersion: 'Android 15',
        processorCount: 8,
        dartVersion: 'Dart 3.9',
        deviceModel: 'Pixel 9',
      ),
      storeId: storeId,
      deviceId: deviceId,
      config: StoreConfig(
        storeId: 'store-1',
        deviceId: 'device-1',
        topology: StoreTopology.hub,
        role: StoreRole.storeHost,
      ),
      pairedDeviceCount: 2,
      syncSummary: FeedbackSyncSummary(
        lastSuccessfulSyncAt: DateTime.utc(2026, 12, 13, 3, 50),
        consecutiveFailureCount: 3,
        missingEventCount: 4,
      ),
      ledgerStats: FeedbackLedgerStats(
        eventCount: 123,
        lastEventAt: DateTime.utc(2026, 12, 13, 3, 55),
      ),
      logEntries: <AppLogEntry>[
        AppLogEntry(
          timestamp: DateTime.utc(2026, 12, 13, 3, 59),
          level: AppLogLevel.info,
          message: '应用启动',
        ),
        AppLogEntry(
          timestamp: DateTime.utc(2026, 12, 13, 3, 59, 30),
          level: AppLogLevel.error,
          message: '同步失败 store=$storeId device=$deviceId 金额 ¥12.50 商品 苹果',
          error: 'token=abcdef123456',
        ),
        AppLogEntry(
          timestamp: DateTime.utc(2026, 12, 13, 3, 59, 45),
          level: AppLogLevel.error,
          message: '崩溃',
          error: StateError('x'),
          stackTrace: StackTrace.fromString('Z' * 5000),
        ),
      ],
    );

    final FeedbackDiagnostics diagnostics = await FeedbackDiagnosticsCollector(
      source,
      clock: () => now,
    ).collect();

    expect(diagnostics.generatedAt, now);
    expect(diagnostics.appVersion, '1.2.3');
    expect(diagnostics.platform, 'android');
    expect(diagnostics.osVersion, 'Android 15');
    expect(diagnostics.processorCount, 8);
    expect(diagnostics.deviceModel, 'Pixel 9');
    expect(diagnostics.storeIdHash, _hash(storeId));
    expect(diagnostics.deviceIdHash, _hash(deviceId));
    expect(diagnostics.topology, StoreTopology.hub);
    expect(diagnostics.role, StoreRole.storeHost);
    expect(diagnostics.pairedDeviceCount, 2);
    expect(diagnostics.lastSuccessfulSyncAt, DateTime.utc(2026, 12, 13, 3, 50));
    expect(diagnostics.syncFailureCount, 3);
    expect(diagnostics.syncGapEventCount, 4);
    expect(diagnostics.eventCount, 123);
    expect(diagnostics.lastEventAt, DateTime.utc(2026, 12, 13, 3, 55));
    expect(diagnostics.recentLogs, hasLength(3));
    expect(diagnostics.recentLogs.first, contains('INFO 应用启动'));

    final String secondLog = diagnostics.recentLogs[1];
    expect(secondLog, isNot(contains(storeId)));
    expect(secondLog, isNot(contains(deviceId)));
    expect(secondLog, contains(_hash(storeId)));
    expect(secondLog, contains(_hash(deviceId)));
    expect(secondLog, isNot(contains('12.50')));
    expect(secondLog, isNot(contains('abcdef123456')));
    expect(secondLog, isNot(contains('苹果')));
    expect(secondLog, contains('[金额已隐藏]'));
    expect(secondLog, contains('[密钥已隐藏]'));

    final String thirdLog = diagnostics.recentLogs[2];
    expect(thirdLog, contains('Z' * 4096));
    expect(thirdLog, isNot(contains('Z' * 4097)));

    final String encoded = jsonEncode(diagnostics.toJson());
    expect(encoded, isNot(contains(storeId)));
    expect(encoded, isNot(contains(deviceId)));
    expect(encoded, isNot(contains('12.50')));
    expect(encoded, isNot(contains('苹果')));
    expect(encoded, isNot(contains('abcdef123456')));
  });

  test('日志只保留最近 100 条', () async {
    final List<AppLogEntry> entries = List<AppLogEntry>.generate(
      120,
      (int index) => AppLogEntry(
        timestamp: DateTime.utc(2026, 1, 1).add(Duration(minutes: index)),
        level: AppLogLevel.info,
        message: 'log-$index',
      ),
    );
    final FeedbackDiagnostics diagnostics = await FeedbackDiagnosticsCollector(
      _FakeSource(logEntries: entries),
    ).collect();

    expect(diagnostics.recentLogs, hasLength(100));
    expect(diagnostics.recentLogs.first, contains('log-20'));
    expect(diagnostics.recentLogs.last, contains('log-119'));
  });

  test('子系统不可用时降级为未知且不抛错', () async {
    final FeedbackDiagnostics diagnostics = await FeedbackDiagnosticsCollector(
      _FakeSource(
        deviceInfoThrows: true,
        storeIdThrows: true,
        deviceIdThrows: true,
        configThrows: true,
        pairedDeviceCountThrows: true,
        syncSummaryThrows: true,
        ledgerStatsThrows: true,
        logEntriesThrow: true,
      ),
    ).collect();

    expect(diagnostics.appVersion, AppInfo.version);
    expect(diagnostics.platform, '未知');
    expect(diagnostics.osVersion, '未知');
    expect(diagnostics.processorCount, isNull);
    expect(diagnostics.deviceModel, isNull);
    expect(diagnostics.storeIdHash, isNull);
    expect(diagnostics.deviceIdHash, isNull);
    expect(diagnostics.topology, isNull);
    expect(diagnostics.role, isNull);
    expect(diagnostics.pairedDeviceCount, isNull);
    expect(diagnostics.syncFailureCount, isNull);
    expect(diagnostics.eventCount, isNull);
    expect(diagnostics.recentLogs, isEmpty);

    final String markdown = FeedbackPackage(
      draft: const FeedbackDraft(kind: FeedbackKind.issue, description: '无法启动'),
      diagnostics: diagnostics,
    ).toMarkdown();
    expect(markdown, contains('| 店铺 ID（哈希） | 未知 |'));
    expect(markdown, contains('| 店铺拓扑 | 未知 |'));
    expect(markdown, contains('| 店铺数据事件总数 | 未知 |'));
    expect(markdown, contains('（无日志）'));
  });

  test('redactFeedbackLogText 隐藏金额、密钥、商品名与完整 ID', () {
    final String redacted = redactFeedbackLogText(
      'store=$storeId device=$deviceId 金额 ¥12.50，共 30 元，商品 苹果，password=abc123',
      storeId: storeId,
      deviceId: deviceId,
      storeIdHash: _hash(storeId),
      deviceIdHash: _hash(deviceId),
    );

    expect(redacted, isNot(contains(storeId)));
    expect(redacted, isNot(contains(deviceId)));
    expect(redacted, contains(_hash(storeId)));
    expect(redacted, contains(_hash(deviceId)));
    expect(redacted, isNot(contains('12.50')));
    expect(redacted, isNot(contains('30 元')));
    expect(redacted, isNot(contains('苹果')));
    expect(redacted, isNot(contains('abc123')));
  });

  test('feedbackDiagnosticsProvider 释放后再次读取会重新采集', () async {
    var now = DateTime.utc(2026, 12, 13, 4);
    final _CountingCollector collector = _CountingCollector(
      clock: () => now = now.add(const Duration(minutes: 1)),
    );
    final ProviderContainer container = ProviderContainer(
      overrides: [
        feedbackDiagnosticsCollectorProvider.overrideWithValue(collector),
      ],
    );
    addTearDown(container.dispose);

    final ProviderSubscription<AsyncValue<FeedbackDiagnostics>> firstListen =
        container.listen(
          feedbackDiagnosticsProvider,
          (
            AsyncValue<FeedbackDiagnostics>? previous,
            AsyncValue<FeedbackDiagnostics> next,
          ) {},
        );
    final FeedbackDiagnostics first = await container.read(
      feedbackDiagnosticsProvider.future,
    );
    firstListen.close();
    await container.pump();

    final ProviderSubscription<AsyncValue<FeedbackDiagnostics>> secondListen =
        container.listen(
          feedbackDiagnosticsProvider,
          (
            AsyncValue<FeedbackDiagnostics>? previous,
            AsyncValue<FeedbackDiagnostics> next,
          ) {},
        );
    final FeedbackDiagnostics second = await container.read(
      feedbackDiagnosticsProvider.future,
    );
    secondListen.close();

    expect(collector.calls, 2);
    expect(second.generatedAt.isAfter(first.generatedAt), isTrue);
  });
}

String _hash(String value) {
  return sha256.convert(utf8.encode(value)).toString().substring(0, 12);
}

class _FakeSource implements FeedbackDiagnosticsSource {
  _FakeSource({
    this.deviceInfo,
    this.storeId,
    this.deviceId,
    this.config,
    this.pairedDeviceCount,
    this.syncSummary,
    this.ledgerStats,
    this.logEntries = const <AppLogEntry>[],
    this.deviceInfoThrows = false,
    this.storeIdThrows = false,
    this.deviceIdThrows = false,
    this.configThrows = false,
    this.pairedDeviceCountThrows = false,
    this.syncSummaryThrows = false,
    this.ledgerStatsThrows = false,
    this.logEntriesThrow = false,
  });

  final DeviceInfo? deviceInfo;
  final String? storeId;
  final String? deviceId;
  final StoreConfig? config;
  final int? pairedDeviceCount;
  final FeedbackSyncSummary? syncSummary;
  final FeedbackLedgerStats? ledgerStats;
  final List<AppLogEntry> logEntries;
  final bool deviceInfoThrows;
  final bool storeIdThrows;
  final bool deviceIdThrows;
  final bool configThrows;
  final bool pairedDeviceCountThrows;
  final bool syncSummaryThrows;
  final bool ledgerStatsThrows;
  final bool logEntriesThrow;

  @override
  Future<DeviceInfo> loadDeviceInfo() async {
    if (deviceInfoThrows) {
      throw StateError('device info unavailable');
    }
    return deviceInfo ??
        const DeviceInfo(
          appVersion: '0.1.0+1',
          platform: 'unknown',
          osVersion: 'unknown',
          processorCount: 1,
          dartVersion: 'Dart',
        );
  }

  @override
  Future<String?> loadStoreId() async {
    if (storeIdThrows) {
      throw StateError('store identity unavailable');
    }
    return storeId;
  }

  @override
  Future<String?> loadDeviceId() async {
    if (deviceIdThrows) {
      throw StateError('device id unavailable');
    }
    return deviceId;
  }

  @override
  Future<StoreConfig?> loadStoreConfig() async {
    if (configThrows) {
      throw StateError('store config unavailable');
    }
    return config;
  }

  @override
  Future<int?> loadPairedDeviceCount() async {
    if (pairedDeviceCountThrows) {
      throw StateError('pairing unavailable');
    }
    return pairedDeviceCount;
  }

  @override
  Future<FeedbackSyncSummary?> loadSyncSummary() async {
    if (syncSummaryThrows) {
      throw StateError('sync unavailable');
    }
    return syncSummary;
  }

  @override
  Future<FeedbackLedgerStats?> loadLedgerStats() async {
    if (ledgerStatsThrows) {
      throw StateError('ledger unavailable');
    }
    return ledgerStats;
  }

  @override
  List<AppLogEntry> loadLogEntries() {
    if (logEntriesThrow) {
      throw StateError('log unavailable');
    }
    return logEntries;
  }
}

class _CountingCollector extends FeedbackDiagnosticsCollector {
  _CountingCollector({super.clock}) : super(_FakeSource());

  int calls = 0;

  @override
  Future<FeedbackDiagnostics> collect() {
    calls += 1;
    return super.collect();
  }
}
