import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'application/feedback_recovery_controller.dart';
import 'domain/feedback_status.dart';
import 'feedback_history_page.dart' show FeedbackStatusChip;

/// 「找回我的反馈」页：按反馈编号查询或浏览公开反馈 Issue 列表。
class FeedbackRecoveryPage extends ConsumerStatefulWidget {
  const FeedbackRecoveryPage({super.key});

  @override
  ConsumerState<FeedbackRecoveryPage> createState() =>
      _FeedbackRecoveryPageState();
}

class _FeedbackRecoveryPageState extends ConsumerState<FeedbackRecoveryPage> {
  final TextEditingController _feedbackIdController = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _feedbackIdController.dispose();
    super.dispose();
  }

  void _submitSearch() {
    final String normalized = normalizeFeedbackRecoveryId(
      _feedbackIdController.text,
    );
    if (!feedbackRecoveryIdPattern.hasMatch(normalized)) {
      setState(() {
        _validationError = '请输入正确的反馈编号：WPT-FB-YYYYMMDD-XXXXXX';
      });
      return;
    }
    setState(() {
      _validationError = null;
    });
    unawaited(
      ref
          .read(feedbackRecoveryControllerProvider.notifier)
          .searchByFeedbackId(normalized),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<FeedbackRecoveryState> asyncState = ref.watch(
      feedbackRecoveryControllerProvider,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('找回我的反馈')),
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
                Text('找回反馈加载失败：$error', textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(
                  key: const ValueKey<String>('feedback-recovery-page-retry'),
                  onPressed: () =>
                      ref.invalidate(feedbackRecoveryControllerProvider),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
        data: (FeedbackRecoveryState state) => ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            _buildQueryCard(context, state),
            const SizedBox(height: 16),
            _buildPublicListCard(context, state),
          ],
        ),
      ),
    );
  }

  Widget _buildQueryCard(BuildContext context, FeedbackRecoveryState state) {
    final ThemeData theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('按反馈编号查询', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey<String>('feedback-recovery-input'),
              controller: _feedbackIdController,
              decoration: const InputDecoration(
                hintText: 'WPT-FB-YYYYMMDD-XXXXXX',
                border: OutlineInputBorder(),
              ),
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submitSearch(),
            ),
            if (_validationError != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _validationError!,
                key: const ValueKey<String>('feedback-recovery-validation'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey<String>('feedback-recovery-search'),
              onPressed: state.querying ? null : _submitSearch,
              child: const Text('查询'),
            ),
            ..._buildQueryOutcome(context, state),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildQueryOutcome(
    BuildContext context,
    FeedbackRecoveryState state,
  ) {
    if (state.querying) {
      return <Widget>[
        const SizedBox(height: 12),
        const Center(child: CircularProgressIndicator()),
      ];
    }
    if (state.queryError != null) {
      return <Widget>[
        const SizedBox(height: 12),
        Container(
          key: const ValueKey<String>('feedback-recovery-error'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('查询失败：${state.queryError}'),
              TextButton(
                key: const ValueKey<String>('feedback-recovery-error-retry'),
                onPressed: () => unawaited(
                  ref
                      .read(feedbackRecoveryControllerProvider.notifier)
                      .retrySearch(),
                ),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      ];
    }
    if (state.hasQueried && state.queryResults.isEmpty) {
      return <Widget>[
        const SizedBox(height: 12),
        Text(
          '未找到相关反馈',
          key: const ValueKey<String>('feedback-recovery-not-found'),
        ),
      ];
    }
    return <Widget>[
      for (final FeedbackIssueStatus status in state.queryResults) ...<Widget>[
        const SizedBox(height: 12),
        _RecoveryResultCard(status: status),
      ],
    ];
  }

  Widget _buildPublicListCard(
    BuildContext context,
    FeedbackRecoveryState state,
  ) {
    final ThemeData theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('公开反馈列表', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (state.listLoading)
              const Center(child: CircularProgressIndicator())
            else if (state.listError != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    key: const ValueKey<String>('feedback-recovery-list-error'),
                    child: Text('公开反馈列表加载失败：${state.listError}'),
                  ),
                  TextButton(
                    key: const ValueKey<String>('feedback-recovery-list-retry'),
                    onPressed: () => unawaited(
                      ref
                          .read(feedbackRecoveryControllerProvider.notifier)
                          .reloadPublicFeedback(),
                    ),
                    child: const Text('重试'),
                  ),
                ],
              )
            else if (state.listItems.isEmpty)
              const Text(
                '暂未找到公开反馈',
                key: ValueKey<String>('feedback-recovery-list-empty'),
              )
            else ...<Widget>[
              for (final FeedbackIssueStatus status in state.listItems)
                _PublicFeedbackListItem(status: status),
              if (state.listLoadingMore)
                const Center(child: CircularProgressIndicator()),
              if (state.listLoadMoreError != null)
                Text(
                  '加载更多失败：${state.listLoadMoreError}',
                  key: const ValueKey<String>(
                    'feedback-recovery-load-more-error',
                  ),
                ),
              if (state.listHasMore)
                TextButton(
                  key: const ValueKey<String>('feedback-recovery-load-more'),
                  onPressed: state.listLoadingMore
                      ? null
                      : () => unawaited(
                          ref
                              .read(feedbackRecoveryControllerProvider.notifier)
                              .loadMorePublicFeedback(),
                        ),
                  child: const Text('加载更多'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PublicFeedbackListItem extends StatefulWidget {
  const _PublicFeedbackListItem({required this.status});

  final FeedbackIssueStatus status;

  @override
  State<_PublicFeedbackListItem> createState() =>
      _PublicFeedbackListItemState();
}

class _PublicFeedbackListItemState extends State<_PublicFeedbackListItem> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final FeedbackIssueStatus status = widget.status;
    final String id = status.feedbackId ?? status.issueNumber?.toString() ?? '';
    final String title = (status.title ?? '').trim().isNotEmpty
        ? status.title!.trim()
        : '反馈 $id';
    final String updatedAt = status.updatedAt == null
        ? '—'
        : _formatDateTime(status.updatedAt!);
    return Card(
      key: ValueKey<String>('feedback-recovery-list-item-$id'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ListTile(
            title: Text(title),
            subtitle: Text('${status.state.label} · 更新时间：$updatedAt'),
            trailing: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
            onTap: () => setState(() => _expanded = !_expanded),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: _RecoveryResultCard(status: status),
            ),
        ],
      ),
    );
  }
}

class _RecoveryResultCard extends ConsumerStatefulWidget {
  const _RecoveryResultCard({required this.status});

  final FeedbackIssueStatus status;

  @override
  ConsumerState<_RecoveryResultCard> createState() =>
      _RecoveryResultCardState();
}

class _RecoveryResultCardState extends ConsumerState<_RecoveryResultCard> {
  List<String> _comments = const <String>[];

  @override
  void initState() {
    super.initState();
    unawaited(_loadComments());
  }

  Future<void> _loadComments() async {
    final int? issueNumber = widget.status.issueNumber;
    if (issueNumber == null) {
      return;
    }
    final List<String> comments = await ref
        .read(feedbackRecoveryControllerProvider.notifier)
        .loadComments(issueNumber);
    if (mounted) {
      setState(() => _comments = comments);
    }
  }

  Future<void> _openIssueLink(String url) async {
    bool opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } on Object {
      opened = false;
    }
    if (opened || !mounted) {
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: url));
    } on Object {
      return;
    }
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已复制 Issue 链接')));
  }

  Future<void> _addToMyFeedback() async {
    final bool ok = await ref
        .read(feedbackRecoveryControllerProvider.notifier)
        .addToMyFeedback(widget.status);
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(ok ? '已加入我的反馈' : '加入我的反馈失败，请稍后重试')));
  }

  @override
  Widget build(BuildContext context) {
    final FeedbackIssueStatus status = widget.status;
    final String id = status.feedbackId ?? status.issueNumber?.toString() ?? '';
    final FeedbackRecoveryState? state = ref
        .watch(feedbackRecoveryControllerProvider)
        .asData
        ?.value;
    final List<String> notes = ref
        .read(feedbackRecoveryControllerProvider.notifier)
        .mergeProgressNotes(status, _comments);
    final bool added = state?.addedFeedbackIds.contains(id) ?? false;
    final bool adding = state?.addingFeedbackIds.contains(id) ?? false;
    return Card(
      key: ValueKey<String>('feedback-recovery-result-$id'),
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
                    (status.title ?? '').trim().isNotEmpty
                        ? status.title!.trim()
                        : '反馈 $id',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                const SizedBox(width: 8),
                FeedbackStatusChip(
                  key: ValueKey<String>('feedback-recovery-status-$id'),
                  state: status.state,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('处理进展', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            if (notes.isEmpty)
              Text(
                '暂无处理进展',
                key: ValueKey<String>('feedback-recovery-progress-$id'),
              )
            else
              Column(
                key: ValueKey<String>('feedback-recovery-progress-$id'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  for (final String note in notes) Text(note),
                ],
              ),
            if (status.fixVersion != null &&
                status.fixVersion!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                '修复版本：${status.fixVersion}',
                key: ValueKey<String>('feedback-recovery-fix-version-$id'),
              ),
            ],
            const SizedBox(height: 4),
            if (status.htmlUrl != null && status.htmlUrl!.trim().isNotEmpty)
              TextButton(
                key: ValueKey<String>('feedback-recovery-issue-link-$id'),
                onPressed: () => unawaited(_openIssueLink(status.htmlUrl!)),
                child: Text(status.htmlUrl!),
              )
            else
              const Text('Issue 链接：—'),
            const SizedBox(height: 4),
            Text(
              status.updatedAt == null
                  ? '更新时间：—'
                  : '更新时间：${_formatDateTime(status.updatedAt!)}',
              key: ValueKey<String>('feedback-recovery-updated-$id'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: ValueKey<String>('feedback-recovery-add-$id'),
              onPressed: added || adding
                  ? null
                  : () => unawaited(_addToMyFeedback()),
              child: Text(added ? '已在我的反馈' : '加入我的反馈'),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatDateTime(DateTime value) {
  final DateTime local = value.toLocal();
  String two(int part) => part.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
