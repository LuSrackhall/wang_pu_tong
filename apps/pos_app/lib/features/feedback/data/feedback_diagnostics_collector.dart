import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../../app/app_info.dart';
import '../../../app/device/device_info.dart';
import '../../../app/ledger/ledger_providers.dart';
import '../../../app/logging/app_logger.dart';
import '../../settings/application/store_role_controller.dart';
import '../../settings/data/store_config_repository.dart';
import '../../sync/application/sync_status_controller.dart';
import '../domain/feedback_models.dart';

/// 反馈诊断数据源；任一方法抛出异常时，采集器降级为「未知」。
abstract interface class FeedbackDiagnosticsSource {
  Future<DeviceInfo?> loadDeviceInfo();

  Future<String?> loadStoreId();

  Future<String?> loadDeviceId();

  Future<StoreConfig?> loadStoreConfig();

  Future<int?> loadPairedDeviceCount();

  Future<FeedbackSyncSummary?> loadSyncSummary();

  Future<FeedbackLedgerStats?> loadLedgerStats();

  List<AppLogEntry> loadLogEntries();
}

/// 默认数据源：从 Riverpod providers 读取，子系统缺失时由采集器兜底。
class RiverpodFeedbackDiagnosticsSource implements FeedbackDiagnosticsSource {
  RiverpodFeedbackDiagnosticsSource(this._ref);

  final Ref _ref;

  @override
  Future<DeviceInfo?> loadDeviceInfo() => _ref.read(deviceInfoProvider.future);

  @override
  Future<String?> loadStoreId() async {
    final SqliteEventStore eventStore = await _ref.read(
      eventStoreProvider.future,
    );
    return eventStore.meta('store_id');
  }

  @override
  Future<String?> loadDeviceId() async {
    final SqliteEventStore eventStore = await _ref.read(
      eventStoreProvider.future,
    );
    return eventStore.meta('device_id');
  }

  @override
  Future<StoreConfig?> loadStoreConfig() async {
    final StoreConfigRepository repository = await _ref.read(
      storeConfigRepositoryProvider.future,
    );
    return repository.load();
  }

  @override
  Future<int?> loadPairedDeviceCount() async {
    final List<PairedDevice> devices = await _ref.read(
      syncPairedDevicesProvider.future,
    );
    return devices.length;
  }

  @override
  Future<FeedbackSyncSummary?> loadSyncSummary() async {
    final SyncStatusState state = await _ref.read(
      syncStatusControllerProvider.future,
    );
    DateTime? lastSuccess;
    var failures = 0;
    var gaps = 0;
    for (final SyncPeerView peer in state.peers) {
      final DateTime? success = peer.lastSuccessAt;
      if (success != null &&
          (lastSuccess == null || success.isAfter(lastSuccess))) {
        lastSuccess = success;
      }
      failures += peer.consecutiveFailures;
      gaps += peer.missingPeerEvents;
    }
    return FeedbackSyncSummary(
      lastSuccessfulSyncAt: lastSuccess,
      consecutiveFailureCount: failures,
      missingEventCount: gaps,
    );
  }

  @override
  Future<FeedbackLedgerStats?> loadLedgerStats() async {
    final SqliteEventStore eventStore = await _ref.read(
      eventStoreProvider.future,
    );
    final List<LedgerEvent> latest = eventStore.latest(limit: 1);
    return FeedbackLedgerStats(
      eventCount: eventStore.count(),
      lastEventAt: latest.isEmpty ? null : latest.first.receivedAt,
    );
  }

  @override
  List<AppLogEntry> loadLogEntries() => _ref.read(appLoggerProvider).entries;
}

/// 反馈诊断采集器：逐个子系统尽力采集，任何失败只降级为未知，不阻塞反馈。
class FeedbackDiagnosticsCollector {
  FeedbackDiagnosticsCollector(this._source, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final FeedbackDiagnosticsSource _source;
  final DateTime Function() _clock;

  Future<FeedbackDiagnostics> collect() async {
    final DeviceInfo? deviceInfo = await _guard(_source.loadDeviceInfo);
    final String? storeId = await _guard(_source.loadStoreId);
    final String? deviceId = await _guard(_source.loadDeviceId);
    final StoreConfig? config = await _guard(_source.loadStoreConfig);
    final int? pairedDeviceCount = await _guard(_source.loadPairedDeviceCount);
    final FeedbackSyncSummary? syncSummary = await _guard(
      _source.loadSyncSummary,
    );
    final FeedbackLedgerStats? ledgerStats = await _guard(
      _source.loadLedgerStats,
    );
    final List<AppLogEntry> logEntries =
        _guardSync(_source.loadLogEntries) ?? const <AppLogEntry>[];

    final String? storeIdHash = shortIdentifierHash(storeId);
    final String? deviceIdHash = shortIdentifierHash(deviceId);

    return FeedbackDiagnostics(
      generatedAt: _clock().toUtc(),
      appVersion: deviceInfo?.appVersion ?? AppInfo.version,
      buildCommit: _nonEmpty(AppInfo.buildCommit),
      buildTimestamp: _nonEmpty(AppInfo.buildTimestamp),
      platform: deviceInfo?.platform ?? '未知',
      osVersion: deviceInfo?.osVersion ?? '未知',
      processorCount: deviceInfo?.processorCount,
      deviceModel: _nonEmpty(deviceInfo?.deviceModel),
      storeIdHash: storeIdHash,
      deviceIdHash: deviceIdHash,
      topology: config?.topology,
      role: config?.role,
      pairedDeviceCount: pairedDeviceCount,
      lastSuccessfulSyncAt: syncSummary?.lastSuccessfulSyncAt,
      syncFailureCount: syncSummary?.consecutiveFailureCount,
      syncGapEventCount: syncSummary?.missingEventCount,
      eventCount: ledgerStats?.eventCount,
      lastEventAt: ledgerStats?.lastEventAt,
      recentLogs: _recentLogs(logEntries, storeId, deviceId),
    );
  }

  List<String> _recentLogs(
    List<AppLogEntry> entries,
    String? storeId,
    String? deviceId,
  ) {
    final List<AppLogEntry> recent =
        entries.length <= FeedbackDiagnostics.maxLogEntries
        ? entries
        : entries.sublist(entries.length - FeedbackDiagnostics.maxLogEntries);
    return <String>[
      for (final AppLogEntry entry in recent)
        redactFeedbackLogText(
          _formatLogEntry(entry),
          storeId: storeId,
          deviceId: deviceId,
          storeIdHash: shortIdentifierHash(storeId),
          deviceIdHash: shortIdentifierHash(deviceId),
        ),
    ];
  }

  String _formatLogEntry(AppLogEntry entry) {
    final StringBuffer buffer = StringBuffer(
      '[${entry.timestamp.toUtc().toIso8601String()}] ${entry.formattedMessage}',
    );
    final String? stackTrace = entry.stackTrace?.toString();
    if (stackTrace != null && stackTrace.trim().isNotEmpty) {
      buffer
        ..writeln()
        ..write(
          stackTrace.length > FeedbackDiagnostics.maxStackTraceLength
              ? stackTrace.substring(0, FeedbackDiagnostics.maxStackTraceLength)
              : stackTrace,
        );
    }
    return buffer.toString();
  }
}

final _moneyPattern = RegExp(r'(?:¥|￥|\$)\s*\d+(?:[.,]\d{1,2})?');
final _yuanPattern = RegExp(r'\d+(?:[.,]\d{1,2})?\s*元');
final _secretPattern = RegExp(
  r'(?:private[_\s-]?key|secret|token|password|密码|密钥)\s*[:=：]\s*\S+',
  caseSensitive: false,
);
final _productPattern = RegExp(r'(?:商品|品名|顾客|客户|会员)\s*[:：]?\s*[^\s，。；、,;:：]+');
final _phonePattern = RegExp(r'1[3-9]\d{9}');

/// 日志脱敏：隐藏金额、密钥、商品/顾客信息与完整店铺/设备 ID。
String redactFeedbackLogText(
  String text, {
  String? storeId,
  String? deviceId,
  String? storeIdHash,
  String? deviceIdHash,
}) {
  var result = text;
  if (storeId != null && storeId.isNotEmpty && storeIdHash != null) {
    result = result.replaceAll(storeId, storeIdHash);
  }
  if (deviceId != null && deviceId.isNotEmpty && deviceIdHash != null) {
    result = result.replaceAll(deviceId, deviceIdHash);
  }
  return result
      .replaceAll(_moneyPattern, '[金额已隐藏]')
      .replaceAll(_yuanPattern, '[金额已隐藏]')
      .replaceAll(_secretPattern, '[密钥已隐藏]')
      .replaceAll(_productPattern, '[敏感信息已隐藏]')
      .replaceAll(_phonePattern, '[联系方式已隐藏]');
}

Future<T?> _guard<T>(Future<T?> Function() load) async {
  try {
    return await load();
  } on Object {
    return null;
  }
}

T? _guardSync<T>(T? Function() load) {
  try {
    return load();
  } on Object {
    return null;
  }
}

String? _nonEmpty(String? value) {
  final String? trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

final feedbackDiagnosticsSourceProvider = Provider<FeedbackDiagnosticsSource>(
  (Ref ref) => RiverpodFeedbackDiagnosticsSource(ref),
);

final feedbackDiagnosticsCollectorProvider =
    Provider<FeedbackDiagnosticsCollector>(
      (Ref ref) => FeedbackDiagnosticsCollector(
        ref.watch(feedbackDiagnosticsSourceProvider),
      ),
    );

/// 当前诊断信息；逐项失败均降级为未知，不会让反馈入口加载失败。
/// autoDispose 确保离开反馈页后释放缓存，再次进入时重新采集当前状态。
final feedbackDiagnosticsProvider = FutureProvider<FeedbackDiagnostics>(
  (Ref ref) => ref.watch(feedbackDiagnosticsCollectorProvider).collect(),
  isAutoDispose: true,
);
