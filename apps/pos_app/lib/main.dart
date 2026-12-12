import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/errors/app_error_handler.dart';
import 'app/hub_sync_bootstrap.dart';
import 'app/logging/app_logger.dart';

void main() {
  final AppLogger logger = AppLogger();

  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      AppErrorHandler(logger: logger).install();
      logger.info('应用启动');
      runApp(
        ProviderScope(
          overrides: [appLoggerProvider.overrideWithValue(logger)],
          child: const HubSyncBootstrap(child: WangPuTongApp()),
        ),
      );
    },
    (Object error, StackTrace stackTrace) {
      logger.logError('Zoned 未捕获错误', error, stackTrace);
    },
  );
}
