/// 应用更新渠道。
///
/// `edge` 跟随 main 的自动构建，`stable` 使用通过 stable Release 发布的产物。
/// 默认渠道可在构建时通过 `--dart-define=GC_UPDATE_CHANNEL=edge|stable` 指定。
enum UpdateChannel {
  edge('edge', 'Edge（内测）', '跟随 main 自动构建，包含最新功能，适合内部与种子门店。'),
  stable('stable', 'Stable（稳定）', '经过 edge 验证后由 stable Release 发布，适合正式门店。');

  const UpdateChannel(this.code, this.label, this.description);

  final String code;
  final String label;
  final String description;

  static const UpdateChannel fallback = UpdateChannel.stable;

  /// 构建时指定的默认渠道。
  static UpdateChannel get buildDefault {
    final String configured = const String.fromEnvironment('GC_UPDATE_CHANNEL');
    return fromCode(configured) ?? fallback;
  }

  static UpdateChannel? fromCode(String? code) {
    for (final UpdateChannel channel in values) {
      if (channel.code == code) {
        return channel;
      }
    }
    return null;
  }
}
