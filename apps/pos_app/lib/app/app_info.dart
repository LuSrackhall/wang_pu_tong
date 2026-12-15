/// 应用级静态信息。
abstract final class AppInfo {
  static const String name = '旺铺通';
  static const String description = '离线优先收银系统';
  static const String version = String.fromEnvironment(
    'GC_APP_VERSION',
    defaultValue: '0.0.0-dev',
  );

  /// 构建时通过 `--dart-define=GC_BUILD_COMMIT=<git sha>` 写入的提交。
  static const String buildCommit = String.fromEnvironment('GC_BUILD_COMMIT');

  /// 构建时通过 `--dart-define=GC_BUILD_TIMESTAMP=<utc 秒>` 写入的构建时间。
  static const String buildTimestamp = String.fromEnvironment(
    'GC_BUILD_TIMESTAMP',
  );
}
