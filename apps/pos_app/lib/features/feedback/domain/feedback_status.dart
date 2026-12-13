/// 反馈处理状态；公开 GitHub Issue 是唯一事实来源。
enum FeedbackIssueState {
  notFound('not_found', '未录入'),
  accepted('accepted', '已受理'),
  inProgress('in_progress', '处理中'),
  fixed('fixed', '已修复'),
  closed('closed', '已关闭'),
  unknown('unknown', '未知');

  const FeedbackIssueState(this.wireName, this.label);

  final String wireName;
  final String label;

  static FeedbackIssueState? tryParse(String? raw) {
    final String value = raw?.trim() ?? '';
    for (final FeedbackIssueState state in values) {
      if (state.wireName == value) {
        return state;
      }
    }
    return null;
  }
}

/// 一次反馈对应的 GitHub Issue 状态快照。
class FeedbackIssueStatus {
  const FeedbackIssueStatus({
    required this.state,
    this.issueNumber,
    this.htmlUrl,
    this.title,
    this.labels = const <String>[],
    this.updatedAt,
    this.fixVersion,
  });

  /// 按反馈编号未搜索到 Issue。
  factory FeedbackIssueStatus.notFound() {
    return const FeedbackIssueStatus(state: FeedbackIssueState.notFound);
  }

  /// 响应无法识别时的保守状态。
  factory FeedbackIssueStatus.unknown() {
    return const FeedbackIssueStatus(state: FeedbackIssueState.unknown);
  }

  final FeedbackIssueState state;
  final int? issueNumber;
  final String? htmlUrl;
  final String? title;
  final List<String> labels;
  final DateTime? updatedAt;

  /// 来自 Issue 正文 `修复版本：x.y.z` 约定行；未回写时为 null。
  final String? fixVersion;

  bool get hasIssue => issueNumber != null;
}
