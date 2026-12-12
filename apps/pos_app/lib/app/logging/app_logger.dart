import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 日志级别，按严重程度递增。
enum AppLogLevel { debug, info, warning, error }

/// 一条应用日志。
@immutable
class AppLogEntry {
  const AppLogEntry({
    required this.timestamp,
    required this.level,
    required this.message,
    this.error,
    this.stackTrace,
  });

  final DateTime timestamp;
  final AppLogLevel level;
  final String message;
  final Object? error;
  final StackTrace? stackTrace;

  String get formattedMessage {
    final buffer = StringBuffer('${level.name.toUpperCase()} $message');
    if (error != null) {
      buffer.write('：$error');
    }
    return buffer.toString();
  }
}

/// 轻量级应用日志器：内存环形缓冲 + debugPrint 输出。
class AppLogger extends ChangeNotifier {
  AppLogger({this.maxEntries = 200, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final int maxEntries;
  final DateTime Function() _clock;
  final List<AppLogEntry> _entries = <AppLogEntry>[];

  List<AppLogEntry> get entries => List<AppLogEntry>.unmodifiable(_entries);

  int get errorCount =>
      _entries.where((entry) => entry.level == AppLogLevel.error).length;

  AppLogEntry? get latestEntry => _entries.isEmpty ? null : _entries.last;

  void debug(String message) => _log(AppLogLevel.debug, message);

  void info(String message) => _log(AppLogLevel.info, message);

  void warning(String message) => _log(AppLogLevel.warning, message);

  void logError(String message, Object error, [StackTrace? stackTrace]) {
    _log(AppLogLevel.error, message, error: error, stackTrace: stackTrace);
  }

  void _log(
    AppLogLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    final entry = AppLogEntry(
      timestamp: _clock(),
      level: level,
      message: message,
      error: error,
      stackTrace: stackTrace,
    );
    _entries.add(entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    debugPrint(
      '[${entry.timestamp.toIso8601String()}] ${entry.formattedMessage}',
    );
    notifyListeners();
  }
}

final appLoggerProvider = Provider<AppLogger>((ref) {
  final logger = AppLogger();
  ref.onDispose(logger.dispose);
  return logger;
});
