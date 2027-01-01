import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/logging/app_logger.dart';
import '../data/update_settings_store.dart';
import 'update_busy_gate.dart';
import 'update_controller.dart';
import 'update_service.dart';

typedef UpdateAutoCheckRunner = Future<UpdateCheckResult> Function();

/// 自动检查调度器（BR-002 / AC-002 / OQ-019）：
/// - 启动后延迟 `startupDelaySeconds`（默认 15s）执行首次自动检查；
/// - 之后按 `autoCheckIntervalHours`（默认 24h，`Timer.periodic`）周期检查；
///   若启动首次触发时距 `lastAutoCheckAt` 不足一个周期，跳过该次立即触发，
///   周期定时器仍按自身节奏到点触发（本策略固定并由单测锁定）；
/// - 单飞防重入：上一次检查未结束时跳过重入触发；
/// - 无网络或检查异常静默记录日志、不弹错，并更新 `lastAutoCheckAt` 避免频繁重试；
/// - 仅 `isAndroid` 且 `autoCheckEnabled` 时启动 Timer，其余情况零副作用。
/// 手动入口保留在 `UpdatePage` 的「检查更新」与 `UpdateController.refresh`。
class UpdateCheckScheduler {
  UpdateCheckScheduler({
    required UpdateSettingsStore settingsStore,
    required UpdateAutoCheckRunner checkForUpdate,
    required bool isAndroid,
    DateTime Function()? clock,
    void Function(String message, [Object? error])? onLog,
  }) : _settingsStore = settingsStore,
       _checkForUpdate = checkForUpdate,
       _isAndroid = isAndroid,
       _clock = clock ?? DateTime.now,
       _onLog = onLog;

  final UpdateSettingsStore _settingsStore;
  final UpdateAutoCheckRunner _checkForUpdate;
  final bool _isAndroid;
  final DateTime Function() _clock;
  final void Function(String message, [Object? error])? _onLog;

  final StreamController<UpdateCheckResult> _resultsController =
      StreamController<UpdateCheckResult>.broadcast();

  Timer? _startupTimer;
  Timer? _periodicTimer;
  bool _started = false;
  bool _inFlight = false;
  Future<void>? _startFuture;

  bool get isStarted => _started;
  bool get isInFlight => _inFlight;
  UpdateCheckResult? get lastResult => _lastResult;
  UpdateCheckResult? _lastResult;

  /// 自动检查成功结果流（异常不发结果、不弹错）。
  Stream<UpdateCheckResult> get results => _resultsController.stream;

  /// 启动调度；重复调用幂等。非 Android 或关闭自动检查时返回且不创建任何 Timer。
  Future<void> start() {
    if (_started) {
      return _startFuture ?? Future<void>.value();
    }
    _started = true;
    _startFuture = _startInternal();
    return _startFuture!;
  }

  Future<void> _startInternal() async {
    if (!_isAndroid) {
      return;
    }
    final UpdateSettings settings = await _settingsStore.read();
    if (!_started || !settings.autoCheckEnabled) {
      return;
    }
    final int delaySeconds = settings.startupDelaySeconds >= 0
        ? settings.startupDelaySeconds
        : 15;
    final int intervalHours = settings.autoCheckIntervalHours > 0
        ? settings.autoCheckIntervalHours
        : 24;
    final Duration interval = Duration(hours: intervalHours);

    _startupTimer?.cancel();
    _startupTimer = Timer(Duration(seconds: delaySeconds), () {
      unawaited(_runStartupCheck(interval));
    });
    _periodicTimer?.cancel();
    _periodicTimer = Timer.periodic(interval, (Timer timer) {
      unawaited(runAutoCheck());
    });
  }

  Future<void> _runStartupCheck(Duration interval) async {
    if (!_started || !_isAndroid) {
      return;
    }
    try {
      final UpdateSettings settings = await _settingsStore.read();
      if (!_started || !settings.autoCheckEnabled) {
        return;
      }
      final DateTime? last = settings.lastAutoCheckAt;
      final DateTime now = _clock().toUtc();
      if (last != null && now.difference(last.toUtc()) < interval) {
        _onLog?.call('自动更新检查：距上次检查不足一个周期，跳过启动立即触发');
        return;
      }
    } on Object catch (error) {
      _onLog?.call('自动更新检查：读取偏好失败', error);
      return;
    }
    await runAutoCheck();
  }

  /// 立即执行一次自动检查（受 Android 门、autoCheckEnabled 与单飞守卫约束）。
  /// 返回检查结果；被跳过或异常时返回 null。
  Future<UpdateCheckResult?> runAutoCheck() async {
    if (!_isAndroid || _inFlight) {
      return null;
    }
    _inFlight = true;
    try {
      final UpdateSettings settings = await _settingsStore.read();
      if (!_isAndroid || !settings.autoCheckEnabled) {
        return null;
      }
      final UpdateCheckResult result = await _checkForUpdate();
      _lastResult = result;
      await _recordAutoCheckAt();
      if (!_resultsController.isClosed) {
        _resultsController.add(result);
      }
      return result;
    } on Object catch (error) {
      // A-011：无网络/检查异常静默记录不弹错，仍记 lastAutoCheckAt。
      _onLog?.call('自动更新检查失败（静默忽略）', error);
      await _recordAutoCheckAtQuietly();
      return null;
    } finally {
      _inFlight = false;
    }
  }

  Future<void> _recordAutoCheckAt() async {
    final UpdateSettings latest = await _settingsStore.read();
    await _settingsStore.write(
      latest.copyWith(lastAutoCheckAt: _clock().toUtc()),
    );
  }

  Future<void> _recordAutoCheckAtQuietly() async {
    try {
      await _recordAutoCheckAt();
    } on Object catch (error) {
      _onLog?.call('自动更新检查：写入 lastAutoCheckAt 失败', error);
    }
  }

  void stop() {
    _started = false;
    _startupTimer?.cancel();
    _startupTimer = null;
    _periodicTimer?.cancel();
    _periodicTimer = null;
  }

  void dispose() {
    stop();
    unawaited(_resultsController.close());
  }
}

/// 调度器实例 provider：由 `UpdateCheckBootstrap` watch 并驱动启停。
final updateCheckSchedulerProvider = Provider<UpdateCheckScheduler>((Ref ref) {
  final AppLogger logger = ref.watch(appLoggerProvider);
  final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
    settingsStore: ref.watch(updateSettingsStoreProvider),
    checkForUpdate: () => ref.read(updateServiceProvider).checkForUpdate(),
    isAndroid: ref.watch(updateFeatureIsAndroidProvider),
    onLog: (String message, [Object? error]) {
      logger.warning(error == null ? message : '$message：$error');
    },
  );
  ref.onDispose(scheduler.dispose);
  return scheduler;
});
