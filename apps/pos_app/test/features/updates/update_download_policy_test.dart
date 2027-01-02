import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/updates/application/update_download_policy.dart';
import 'package:pos_app/features/updates/application/update_busy_gate.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('UpdateDownloadPolicy（BR-010 / AC-007 / OQ-022 / F2）', () {
    const UpdateDownloadPolicy policy = UpdateDownloadPolicy();
    const UpdateNetworkStatus wifiUnmetered = UpdateNetworkStatus(
      connected: true,
      isWifi: true,
      isMetered: false,
    );

    test('仅前台闲时 + Wi-Fi 非计费网络自动下载', () {
      expect(
        policy.shouldAutoDownload(
          isIdleNow: UpdateIdlePolicy.isIdleNow(
            isForeground: true,
            isBusy: false,
          ),
          networkStatus: wifiUnmetered,
          isInstalling: false,
        ),
        isTrue,
      );
    });

    test('后台、忙时、非 Wi-Fi、计费网络、无网络、安装中均不自动下载', () {
      final List<(String, bool, UpdateNetworkStatus?, bool)> cases =
          <(String, bool, UpdateNetworkStatus?, bool)>[
            (
              '后台 paused',
              UpdateIdlePolicy.isIdleNow(isForeground: false, isBusy: false),
              wifiUnmetered,
              false,
            ),
            (
              '前台忙时',
              UpdateIdlePolicy.isIdleNow(isForeground: true, isBusy: true),
              wifiUnmetered,
              false,
            ),
            (
              '蜂窝网络',
              true,
              const UpdateNetworkStatus(
                connected: true,
                isWifi: false,
                isMetered: false,
              ),
              false,
            ),
            (
              '计费 Wi-Fi',
              true,
              const UpdateNetworkStatus(
                connected: true,
                isWifi: true,
                isMetered: true,
              ),
              false,
            ),
            (
              '无网络',
              true,
              const UpdateNetworkStatus(
                connected: false,
                isWifi: false,
                isMetered: false,
              ),
              false,
            ),
            ('未知网络', true, null, false),
            ('安装中', true, wifiUnmetered, true),
          ];
      for (final (
            String name,
            bool idle,
            UpdateNetworkStatus? status,
            bool installing,
          )
          in cases) {
        expect(
          policy.shouldAutoDownload(
            isIdleNow: idle,
            networkStatus: status,
            isInstalling: installing,
          ),
          isFalse,
          reason: name,
        );
      }
    });

    test('非 Android 平台永不自动下载', () {
      const UpdateDownloadPolicy windowsPolicy = UpdateDownloadPolicy(
        isAndroid: false,
      );
      expect(
        windowsPolicy.shouldAutoDownload(
          isIdleNow: true,
          networkStatus: wifiUnmetered,
          isInstalling: false,
        ),
        isFalse,
      );
    });
  });

  group('AndroidUpdateBridge 安全降级', () {
    test(
      'MissingPluginException 转为 AndroidUpdateBridgeException，不崩溃',
      () async {
        final AndroidUpdateBridge bridge = AndroidUpdateBridge(
          channel: const MethodChannel('wangputong/test_missing_channel'),
        );
        await expectLater(
          bridge.getNetworkStatus(),
          throwsA(isA<AndroidUpdateBridgeException>()),
        );
        await expectLater(
          bridge.getDeviceAbis(),
          throwsA(isA<AndroidUpdateBridgeException>()),
        );
        await expectLater(
          bridge.getApkSignerSha256('/tmp/app.apk'),
          throwsA(isA<AndroidUpdateBridgeException>()),
        );
      },
    );
  });

  group('前台闲时条件的生命周期驱动（OQ-022 / plan-review F2）', () {
    const UpdateNetworkStatus wifiUnmetered = UpdateNetworkStatus(
      connected: true,
      isWifi: true,
      isMetered: false,
    );
    const UpdateDownloadPolicy policy = UpdateDownloadPolicy();

    test('paused 非前台时 gate.isIdleNow 为 false 不自动下载；resumed 恢复闲时可自动下载', () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final UpdateBusyGate gate = UpdateBusyGate(
        cartHasItems: () => false,
        checkoutInProgress: () => false,
        syncing: () => false,
        isForeground: () => container.read(appForegroundProvider),
      );

      expect(gate.isForeground(), isTrue, reason: '测试环境默认 resumed');
      expect(gate.isIdleNow(), isTrue);
      expect(
        policy.shouldAutoDownload(
          isIdleNow: gate.isIdleNow(),
          networkStatus: wifiUnmetered,
          isInstalling: false,
        ),
        isTrue,
      );

      container
          .read(appForegroundProvider.notifier)
          .setLifecycleState(AppLifecycleState.paused);
      expect(container.read(appForegroundProvider), isFalse);
      expect(gate.isForeground(), isFalse);
      expect(gate.isBusy(), isFalse);
      expect(gate.isIdleNow(), isFalse);
      expect(
        policy.shouldAutoDownload(
          isIdleNow: gate.isIdleNow(),
          networkStatus: wifiUnmetered,
          isInstalling: false,
        ),
        isFalse,
        reason: '后台 paused 非前台不自动下载',
      );

      container
          .read(appForegroundProvider.notifier)
          .setLifecycleState(AppLifecycleState.resumed);
      expect(gate.isForeground(), isTrue);
      expect(gate.isIdleNow(), isTrue);
      expect(
        policy.shouldAutoDownload(
          isIdleNow: gate.isIdleNow(),
          networkStatus: wifiUnmetered,
          isInstalling: false,
        ),
        isTrue,
        reason: '回到前台 resumed 恢复闲时可自动下载',
      );
    });
  });
}
