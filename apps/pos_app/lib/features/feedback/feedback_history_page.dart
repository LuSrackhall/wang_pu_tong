// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'application/feedback_history_controller.dart';
import 'data/feedback_history_store.dart';
import 'domain/feedback_status.dart';

/// 我的反馈页：按时间倒序展示本地反馈记录与公开 Issue 处理状态。
class FeedbackHistoryPage extends ConsumerWidget {
  const FeedbackHistoryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<FeedbackHistoryState> asyncState = ref.watch(
      feedbackHistoryControllerProvider,
    );
    final FeedbackHistoryState? current = asyncState.asData?.value;
    final bool canRefreshAll =
        current != null && current.entries.isNotEmpty && !current.refreshingAll;
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的反馈'),
        actions: <Widget>[
          IconButton(
            key: const ValueKey<String>('feedback-history-refresh-all'),
            tooltip: '刷新全部',
            onPressed: canRefreshAll ? () => _refreshAll(context, ref) : null,
            icon: current?.refreshingAll ?? false
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: asyncState.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.error_outline, size: 48),
                const SizedBox(height: 12),
                Text('反馈记录加载失败：$error', textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(
                  key: const ValueKey<String>('feedback-history-retry'),
                  onPressed: () =>
                      ref.invalidate(feedbackHistoryControllerProvider),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
        data: (FeedbackHistoryState state) => _HistoryBody(state: state),
      ),
    );
  }

  Future<void> _refreshAll(BuildContext context, WidgetRef ref) async {
    final FeedbackHistoryRefreshResult result = await ref
        .read(feedbackHistoryControllerProvider.notifier)
        .refreshAll();
    if (!context.mounted) {
      return;
    }
    final String message = result.failed == 0
        ? '已刷新 ${result.succeeded} 条记录'
        : '已刷新 ${result.succeeded} 条，${result.failed} 条失败，已显示缓存状态';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _HistoryBody extends ConsumerWidget {
  const _HistoryBody({required this.state});

  final FeedbackHistoryState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? lastRefreshError = state.lastRefreshError;
    if (state.entries.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const _FeedbackRecoveryEntry(),
          if (lastRefreshError != null)
            _RefreshErrorBanner(message: lastRefreshError),
          const SizedBox(height: 48),
          Column(
            children: <Widget>[
              const Icon(Icons.inbox_outlined, size: 56),
              const SizedBox(height: 12),
              Text(
                '暂无反馈记录',
                key: const ValueKey<String>('feedback-history-empty'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              const Text(
                '在「意见反馈」页发送或导出反馈后，可在这里查看处理进度。',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        const _FeedbackRecoveryEntry(),
        if (lastRefreshError != null)
          _RefreshErrorBanner(message: lastRefreshError),
        for (final FeedbackHistoryEntry entry in state.entries)
          _HistoryCard(
            entry: entry,
            refreshing: state.refreshingIds.contains(entry.feedbackId),
            onRefresh: state.refreshingAll
                ? null
                : () => _refreshEntry(context, ref, entry.feedbackId),
          ),
      ],
    );
  }

  Future<void> _refreshEntry(
    BuildContext context,
    WidgetRef ref,
    String feedbackId,
  ) async {
    final bool succeeded = await ref
        .read(feedbackHistoryControllerProvider.notifier)
        .refreshEntry(feedbackId);
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(succeeded ? '已刷新 $feedbackId' : '状态刷新失败，已显示缓存状态，请稍后重试'),
      ),
    );
  }
}

class _FeedbackRecoveryEntry extends StatelessWidget {
  const _FeedbackRecoveryEntry();

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey<String>('feedback-recovery-entry'),
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: const Icon(Icons.manage_search_outlined),
        title: const Text('找回我的反馈'),
        subtitle: const Text('不依赖本地历史，按反馈编号或公开列表查找'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/settings/feedback/recovery'),
      ),
    );
  }
}

class _RefreshErrorBanner extends StatelessWidget {
  const _RefreshErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      key: const ValueKey<String>('feedback-history-error'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            Icons.cloud_off_outlined,
            color: theme.colorScheme.onErrorContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '状态刷新失败，已显示上次缓存状态，请稍后重试。\n$message',
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.entry,
    required this.refreshing,
    required this.onRefresh,
  });

  final FeedbackHistoryEntry entry;
  final bool refreshing;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DateTime? updatedAt = entry.issueUpdatedAt ?? entry.lastCheckedAt;
    final String issueLabel = switch (entry.status) {
      FeedbackIssueState.notFound => '未录入',
      FeedbackIssueState.unknown => '—',
      _ => entry.issueNumber == null ? '—' : '#${entry.issueNumber}',
    };
    return Card(
      key: ValueKey<String>('feedback-history-entry-${entry.feedbackId}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Text(
                    '${entry.kind.label} · ${entry.summary}',
                    key: ValueKey<String>(
                      'feedback-history-summary-${entry.feedbackId}',
                    ),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                const SizedBox(width: 8),
                FeedbackStatusChip(
                  key: ValueKey<String>(
                    'feedback-history-status-${entry.feedbackId}',
                  ),
                  state: entry.status,
                ),
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(
              '编号：${entry.feedbackId}',
              key: ValueKey<String>('feedback-history-id-${entry.feedbackId}'),
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Issue：$issueLabel',
              key: ValueKey<String>(
                'feedback-history-issue-${entry.feedbackId}',
              ),
              style: theme.textTheme.bodySmall,
            ),
            if (entry.fixVersion != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                '修复版本：${entry.fixVersion}',
                key: ValueKey<String>(
                  'feedback-history-fix-version-${entry.feedbackId}',
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 4),
            Text(
              updatedAt == null
                  ? '更新时间：尚未查询'
                  : '更新时间：${_formatDateTime(updatedAt)}',
              key: ValueKey<String>(
                'feedback-history-updated-${entry.feedbackId}',
              ),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                OutlinedButton.icon(
                  key: ValueKey<String>(
                    'feedback-history-refresh-${entry.feedbackId}',
                  ),
                  onPressed: refreshing ? null : onRefresh,
                  icon: refreshing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, size: 18),
                  label: const Text('刷新'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class FeedbackStatusChip extends StatelessWidget {
  const FeedbackStatusChip({super.key, required this.state});

  final FeedbackIssueState state;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color color = switch (state) {
      FeedbackIssueState.notFound => theme.colorScheme.outline,
      FeedbackIssueState.accepted => const Color(0xFF1565C0),
      FeedbackIssueState.inProgress => const Color(0xFFEF6C00),
      FeedbackIssueState.fixed => const Color(0xFF2E7D32),
      FeedbackIssueState.closed => theme.colorScheme.outline,
      FeedbackIssueState.unknown => theme.colorScheme.outline,
    };
    return Chip(
      label: Text(state.label),
      labelStyle: TextStyle(color: color, fontWeight: FontWeight.w600),
      backgroundColor: color.withValues(alpha: 0.10),
      side: BorderSide(color: color.withValues(alpha: 0.35)),
      visualDensity: VisualDensity.compact,
    );
  }
}

String _formatDateTime(DateTime value) {
  final DateTime local = value.toLocal();
  String two(int part) => part.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
