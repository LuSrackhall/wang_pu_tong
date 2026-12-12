import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/desktop/windows_desktop.dart';
import 'app/errors/app_error_handler.dart';
import 'app/hub_sync_bootstrap.dart';
import 'app/logging/app_logger.dart';
import 'platform/hardware_providers.dart';
import 'platform/hardware_settings.dart';
import 'platform/hardware_settings_store.dart';

void main() {
  final AppLogger logger = AppLogger();

  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      AppErrorHandler(logger: logger).install();
      await initializeWindowsDesktop();
      final HardwareSettings hardwareSettings = await _loadHardwareSettings(
        logger,
      );
      logger.info('应用启动');
      runApp(
        ProviderScope(
          overrides: [
            appLoggerProvider.overrideWithValue(logger),
            initialHardwareSettingsProvider.overrideWithValue(hardwareSettings),
          ],
          child: const HubSyncBootstrap(child: WangPuTongApp()),
        ),
      );
    },
    (Object error, StackTrace stackTrace) {
      logger.logError('Zoned 未捕获错误', error, stackTrace);
    },
  );
}

Future<HardwareSettings> _loadHardwareSettings(AppLogger logger) async {
  try {
    return await FileHardwareSettingsStore().read();
  } catch (error) {
    logger.logError('加载外设配置失败', error, StackTrace.current);
    return HardwareSettings.defaults();
  }
}
