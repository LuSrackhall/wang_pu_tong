import 'dart:async';

import 'package:fake_async/fake_async.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/app/logging/app_logger.dart';
import 'package:pos_app/app/update_check_bootstrap.dart';
import 'package:pos_app/features/updates/application/update_check_scheduler.dart';
import 'package:pos_app/features/updates/application/update_controller.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';

class _MemorySettingsStore implements UpdateSettingsStore {
  _MemorySettingsStore(this.settings);

  UpdateSettings settings;
  int writeCount = 0;

  @override
  Future<UpdateSettings> read() async => settings;

  @override
  Future<void> write(UpdateSettings value) async {
    settings = value;
    writeCount += 1;
  }
}

UpdateCheckResult _result() {
  return UpdateCheckResult(
    channel: UpdateChannel.edge,
    currentVersion: '0.1.0+1',
    checkedAt: DateTime.utc(2027, 1, 1),
    latest: ReleaseInfo(
      tagName: 'edge-20270101-1200-abcdef0',
      name: 'edge',
      prerelease: true,
      publishedAt: DateTime.utc(2027, 1, 1, 12),
      body: '',
      assets: const <ReleaseAsset>[],
    ),
    buildCommitSha: '0000000',
  );
}

void main() {
  group('UpdateCheckScheduler fake_async 调度（BR-002 / AC-002 / OQ-019）', () {
    test('默认启动 15 秒首次检查、每 24 小时周期检查并更新 lastAutoCheckAt', () {
      fakeAsync((FakeAsync async) {
        DateTime now = DateTime.utc(2027, 1, 1, 8);
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(channel: UpdateChannel.edge),
        );
        final List<DateTime> checkTimes = <DateTime>[];
        final List<String> logs = <String>[];
        final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
          settingsStore: store,
          isAndroid: true,
          clock: () => now,
          onLog: (String m, [Object? e]) => logs.add(m),
          checkForUpdate: () async {
            checkTimes.add(now);
            return _result();
          },
        );
        addTearDown(scheduler.dispose);

        void advance(Duration duration) {
          now = now.add(duration);
          async.elapse(duration);
          async.flushMicrotasks();
        }

        unawaited(scheduler.start());
        async.flushMicrotasks();
        expect(scheduler.isStarted, isTrue);
        expect(checkTimes, isEmpty);

        advance(const Duration(seconds: 14));
        expect(checkTimes, isEmpty, reason: '14 秒时尚未到 15 秒启动延迟');

        advance(const Duration(seconds: 1));
        expect(checkTimes, hasLength(1), reason: '满 15 秒触发首次自动检查');
        expect(
          store.settings.lastAutoCheckAt,
          DateTime.utc(2027, 1, 1, 8, 0, 15),
        );

        // 周期 Timer 从 start()（08:00:00）起算 24 小时，即次日 08:00:00 触发。
        advance(const Duration(hours: 23, minutes: 59, seconds: 44));
        expect(
          checkTimes,
          hasLength(1),
          reason: '次日 07:59:59（距 start 差 1 秒满 24h）不触发',
        );

        advance(const Duration(seconds: 1));
        expect(checkTimes, hasLength(2), reason: '距 start 满 24 小时触发第二次检查');
        expect(store.settings.lastAutoCheckAt, DateTime.utc(2027, 1, 2, 8));

        advance(const Duration(hours: 24));
        expect(checkTimes, hasLength(3), reason: '第 48 小时第三次周期检查');
        expect(logs, isEmpty);
        scheduler.dispose();
      });
    });

    test('可配 startupDelaySeconds 与 autoCheckIntervalHours 生效', () {
      fakeAsync((FakeAsync async) {
        DateTime now = DateTime.utc(2027, 1, 1);
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(
            channel: UpdateChannel.edge,
            startupDelaySeconds: 5,
            autoCheckIntervalHours: 2,
          ),
        );
        var calls = 0;
        final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
          settingsStore: store,
          isAndroid: true,
          clock: () => now,
          checkForUpdate: () async {
            calls++;
            return _result();
          },
        );
        addTearDown(scheduler.dispose);

        void advance(Duration duration) {
          now = now.add(duration);
          async.elapse(duration);
          async.flushMicrotasks();
        }

        unawaited(scheduler.start());
        async.flushMicrotasks();
        advance(const Duration(seconds: 4));
        expect(calls, 0);
        advance(const Duration(seconds: 1));
        expect(calls, 1);

        advance(const Duration(hours: 2));
        expect(calls, 2);
        scheduler.dispose();
      });
    });

    test('距 lastAutoCheckAt 不足一个周期时跳过启动立即触发，周期定时器仍生效', () {
      fakeAsync((FakeAsync async) {
        final DateTime startTime = DateTime.utc(2027, 1, 1, 8);
        DateTime now = startTime;
        final _MemorySettingsStore store = _MemorySettingsStore(
          UpdateSettings(
            channel: UpdateChannel.edge,
            lastAutoCheckAt: startTime.subtract(const Duration(hours: 2)),
          ),
        );
        var calls = 0;
        final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
          settingsStore: store,
          isAndroid: true,
          clock: () => now,
          checkForUpdate: () async {
            calls++;
            return _result();
          },
        );
        addTearDown(scheduler.dispose);

        void advance(Duration duration) {
          now = now.add(duration);
          async.elapse(duration);
          async.flushMicrotasks();
        }

        unawaited(scheduler.start());
        async.flushMicrotasks();
        advance(const Duration(seconds: 15));
        expect(calls, 0, reason: '2 小时前刚检查过，跳过启动立即触发');

        advance(const Duration(hours: 24, seconds: 5));
        expect(calls, 1, reason: '周期定时器按固定间隔到点触发');
        scheduler.dispose();
      });
    });

    test('单飞防重入：上一次检查未完成时跳过重入', () {
      fakeAsync((FakeAsync async) {
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(channel: UpdateChannel.edge),
        );
        var calls = 0;
        final List<Completer<UpdateCheckResult>> completers =
            <Completer<UpdateCheckResult>>[];
        final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
          settingsStore: store,
          isAndroid: true,
          checkForUpdate: () {
            calls++;
            final Completer<UpdateCheckResult> completer =
                Completer<UpdateCheckResult>();
            completers.add(completer);
            return completer.future;
          },
        );
        addTearDown(scheduler.dispose);

        unawaited(scheduler.runAutoCheck());
        async.flushMicrotasks();
        expect(scheduler.isInFlight, isTrue);
        expect(calls, 1);

        unawaited(scheduler.runAutoCheck());
        async.flushMicrotasks();
        expect(calls, 1, reason: '重入被单飞守卫拦截');

        completers.first.complete(_result());
        async.flushMicrotasks();
        expect(scheduler.isInFlight, isFalse);

        unawaited(scheduler.runAutoCheck());
        async.flushMicrotasks();
        expect(calls, 2);
        completers.last.complete(_result());
        async.flushMicrotasks();
        scheduler.dispose();
      });
    });

    test('A-011 检查异常静默记录不抛错不发结果流并记录 lastAutoCheckAt', () {
      fakeAsync((FakeAsync async) {
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(channel: UpdateChannel.edge),
        );
        final List<String> logs = <String>[];
        final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
          settingsStore: store,
          isAndroid: true,
          onLog: (String m, [Object? e]) => logs.add(m),
          checkForUpdate: () async {
            throw StateError('network offline');
          },
        );
        addTearDown(scheduler.dispose);
        final List<UpdateCheckResult> emitted = <UpdateCheckResult>[];
        final StreamSubscription<UpdateCheckResult> sub = scheduler.results
            .listen(emitted.add);
        addTearDown(sub.cancel);

        unawaited(scheduler.runAutoCheck());
        async.flushMicrotasks();

        expect(logs, hasLength(1));
        expect(logs.single, contains('静默'));
        expect(emitted, isEmpty);
        expect(store.settings.lastAutoCheckAt, isNotNull);
        expect(scheduler.isInFlight, isFalse);
        scheduler.dispose();
      });
    });

    test(
      '非 Android（Windows/macOS/Linux/HarmonyOS）不启动 Timer，手动触发也不执行（BR-004）',
      () {
        fakeAsync((FakeAsync async) {
          final _MemorySettingsStore store = _MemorySettingsStore(
            const UpdateSettings(channel: UpdateChannel.edge),
          );
          var calls = 0;
          final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
            settingsStore: store,
            isAndroid: false,
            checkForUpdate: () async {
              calls++;
              return _result();
            },
          );
          addTearDown(scheduler.dispose);

          unawaited(scheduler.start());
          async.flushMicrotasks();
          async.elapse(const Duration(days: 7));
          async.flushMicrotasks();
          expect(calls, 0);

          unawaited(scheduler.runAutoCheck());
          async.flushMicrotasks();
          expect(calls, 0);
          expect(store.settings.lastAutoCheckAt, isNull);
          scheduler.dispose();
        });
      },
    );

    test('autoCheckEnabled=false 时 start 不创建周期 Timer 且 runAutoCheck 跳过', () {
      fakeAsync((FakeAsync async) {
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(
            channel: UpdateChannel.edge,
            autoCheckEnabled: false,
          ),
        );
        var calls = 0;
        final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
          settingsStore: store,
          isAndroid: true,
          checkForUpdate: () async {
            calls++;
            return _result();
          },
        );
        addTearDown(scheduler.dispose);

        unawaited(scheduler.start());
        async.flushMicrotasks();
        async.elapse(const Duration(days: 3));
        async.flushMicrotasks();
        expect(calls, 0);

        unawaited(scheduler.runAutoCheck());
        async.flushMicrotasks();
        expect(calls, 0);
        scheduler.dispose();
      });
    });
  });

  group('UpdateCheckBootstrap 生命周期与 Android 门（RK-06 / AC-004）', () {
    testWidgets('非 Android：挂载 Bootstrap 不触发自动检查；dispose 安全无 Timer 泄漏', (
      WidgetTester tester,
    ) async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
        settingsStore: store,
        isAndroid: false,
        checkForUpdate: () async {
          throw StateError('should not auto check on non-Android');
        },
      );
      addTearDown(scheduler.dispose);
      final AppLogger logger = AppLogger();
      addTearDown(logger.dispose);

      bool mountBootstrap = true;
      late StateSetter rebuildOuter;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (BuildContext context, StateSetter setState) {
            rebuildOuter = setState;
            return ProviderScope(
              overrides: [
                updateSettingsStoreProvider.overrideWithValue(store),
                updateCheckSchedulerProvider.overrideWithValue(scheduler),
                appLoggerProvider.overrideWithValue(logger),
              ],
              child: MaterialApp(
                home: mountBootstrap
                    ? const UpdateCheckBootstrap(
                        isAndroidOverride: false,
                        child: Scaffold(body: Text('child')),
                      )
                    : const Scaffold(body: Text('unmounted')),
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('child'), findsOneWidget);
      expect(store.settings.lastAutoCheckAt, isNull);

      rebuildOuter(() => mountBootstrap = false);
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      expect(scheduler.isStarted, isFalse);
    });

    testWidgets('Android：挂载启动调度器 15s 后自动检查并触发提醒；卸载后停止 Timer', (
      WidgetTester tester,
    ) async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      var calls = 0;
      final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
        settingsStore: store,
        isAndroid: true,
        checkForUpdate: () async {
          calls++;
          return _result();
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            updateSettingsStoreProvider.overrideWithValue(store),
            updateCheckSchedulerProvider.overrideWithValue(scheduler),
          ],
          child: const MaterialApp(
            home: UpdateCheckBootstrap(
              isAndroidOverride: true,
              child: Scaffold(body: Text('child')),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 15));
      await tester.pump();
      await tester.pump();
      expect(calls, 1);
      expect(scheduler.isStarted, isTrue);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('detached'))),
      );
      await tester.pump();
      expect(scheduler.isStarted, isFalse);
      await tester.pump(const Duration(hours: 48));
      expect(calls, 1, reason: 'dispose 后周期 Timer 已取消');
    });
  });
}
