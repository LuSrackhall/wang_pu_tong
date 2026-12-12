import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/app/logging/app_logger.dart';

void main() {
  test('日志器按级别记录并保留环形缓冲', () {
    final AppLogger logger = AppLogger(
      maxEntries: 3,
      clock: () => DateTime.utc(2026, 12, 12),
    );
    addTearDown(logger.dispose);

    logger.debug('调试');
    logger.info('信息');
    logger.warning('警告');
    logger.logError('错误', StateError('数据库不可用'));

    expect(logger.entries.length, 3);
    expect(logger.entries.first.level, AppLogLevel.info);
    expect(logger.entries.last.level, AppLogLevel.error);
    expect(logger.errorCount, 1);
    expect(logger.latestEntry?.formattedMessage, contains('数据库不可用'));
  });
}
