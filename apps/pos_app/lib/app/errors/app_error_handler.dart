import 'dart:ui';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../logging/app_logger.dart';

/// 安装全局错误处理器，把框架/平台错误统一写入 [AppLogger]。
class AppErrorHandler {
  const AppErrorHandler({required this.logger});

  final AppLogger logger;

  void install() {
    FlutterError.onError = (FlutterErrorDetails details) {
      logger.logError('Flutter 框架错误', details.exception, details.stack);
      FlutterError.presentError(details);
    };

    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      logger.logError('未捕获的平台错误', error, stack);
      return true;
    };

    ErrorWidget.builder = (FlutterErrorDetails details) =>
        _AppErrorWidget(message: details.exceptionAsString());
  }
}

class _AppErrorWidget extends StatelessWidget {
  const _AppErrorWidget({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFFFDE7E9),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(
                  Icons.error_outline,
                  size: 48,
                  color: Color(0xFFB3261E),
                ),
                const SizedBox(height: 12),
                const Text(
                  '页面出现错误，请返回重试。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, color: Color(0xFF410002)),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF410002),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
