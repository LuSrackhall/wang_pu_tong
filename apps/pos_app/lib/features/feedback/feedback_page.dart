// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/feedback_diagnostics_collector.dart';
import 'data/feedback_export_service.dart';
import 'domain/feedback_models.dart';

/// 意见反馈页：类型选择、描述与联系方式、诊断信息开关与预览、复制/分享/保存。
class FeedbackPage extends ConsumerStatefulWidget {
  const FeedbackPage({super.key});

  @override
  ConsumerState<FeedbackPage> createState() => _FeedbackPageState();
}

class _FeedbackPageState extends ConsumerState<FeedbackPage> {
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _contactController = TextEditingController();
  FeedbackKind _kind = FeedbackKind.issue;
  bool _includeDiagnostics = true;
  bool _busy = false;

  @override
  void dispose() {
    _descriptionController.dispose();
    _contactController.dispose();
    super.dispose();
  }

  bool get _canSubmit =>
      !_busy && _descriptionController.text.trim().isNotEmpty;

  FeedbackPackage _buildPackage(FeedbackDiagnostics? diagnostics) {
    final String contact = _contactController.text.trim();
    return FeedbackPackage(
      draft: FeedbackDraft(
        kind: _kind,
        description: _descriptionController.text.trim(),
        contact: contact.isEmpty ? null : contact,
        includeDiagnostics: _includeDiagnostics,
      ),
      diagnostics: diagnostics,
    );
  }

  Future<void> _copy() {
    return _runExport((String markdown) async {
      await ref.read(feedbackExportServiceProvider).copyText(markdown);
      _showMessage('反馈内容已复制');
    });
  }

  Future<void> _share() {
    return _runExport((String markdown) async {
      final FeedbackExportService service = ref.read(
        feedbackExportServiceProvider,
      );
      final FeedbackShareResult result = await service.shareText(
        markdown,
        subject: '旺铺通意见反馈',
      );
      if (result == FeedbackShareResult.unavailable) {
        await service.copyText(markdown);
        _showMessage('系统分享不可用，已复制到剪贴板');
      } else {
        _showMessage('已打开系统分享');
      }
    });
  }

  Future<void> _saveMarkdown() {
    return _runExport((String markdown) async {
      final String? path = await ref
          .read(feedbackExportServiceProvider)
          .saveMarkdown(feedbackMarkdownFileName(DateTime.now()), markdown);
      if (path != null) {
        _showMessage('反馈文件已保存到 $path');
      }
    });
  }

  Future<void> _runExport(Future<void> Function(String markdown) action) async {
    if (!_canSubmit) {
      return;
    }
    setState(() => _busy = true);
    try {
      FeedbackDiagnostics? diagnostics;
      if (_includeDiagnostics) {
        try {
          diagnostics = await ref.read(feedbackDiagnosticsProvider.future);
        } on Object {
          _showMessage('诊断信息采集失败，未导出反馈内容。如仍需反馈，请关闭「附带诊断信息」后重试。');
          return;
        }
      }
      await action(_buildPackage(diagnostics).toMarkdown());
    } on Object catch (error) {
      _showMessage('操作失败：$error');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<FeedbackDiagnostics> asyncDiagnostics = ref.watch(
      feedbackDiagnosticsProvider,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('意见反馈')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('反馈类型', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  SegmentedButton<FeedbackKind>(
                    key: const ValueKey<String>('feedback-kind'),
                    segments: const <ButtonSegment<FeedbackKind>>[
                      ButtonSegment<FeedbackKind>(
                        value: FeedbackKind.issue,
                        icon: Icon(Icons.bug_report_outlined),
                        label: Text('问题反馈'),
                      ),
                      ButtonSegment<FeedbackKind>(
                        value: FeedbackKind.suggestion,
                        icon: Icon(Icons.lightbulb_outline),
                        label: Text('功能建议'),
                      ),
                    ],
                    selected: <FeedbackKind>{_kind},
                    onSelectionChanged: (Set<FeedbackKind> selection) {
                      setState(() => _kind = selection.first);
                    },
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const ValueKey<String>('feedback-description'),
                    controller: _descriptionController,
                    minLines: 3,
                    maxLines: 8,
                    decoration: const InputDecoration(
                      labelText: '反馈描述（必填）',
                      hintText: '请描述遇到的问题或希望改进的功能',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey<String>('feedback-contact'),
                    controller: _contactController,
                    decoration: const InputDecoration(
                      labelText: '联系方式（可选）',
                      hintText: '邮箱、微信或其他方便联系的方式',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SwitchListTile(
                  key: const ValueKey<String>('feedback-diagnostics-toggle'),
                  title: const Text('附带诊断信息'),
                  subtitle: const Text('包含应用版本、设备信息与同步状态，不含账目明细'),
                  value: _includeDiagnostics,
                  onChanged: (bool value) async {
                    if (!value) {
                      final bool? confirmed = await showDialog<bool>(
                        context: context,
                        builder: (BuildContext dialogContext) => AlertDialog(
                          title: const Text('关闭诊断信息'),
                          content: const Text('关闭后将不带诊断信息，可能影响问题定位。仍要关闭？'),
                          actions: <Widget>[
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(false),
                              child: const Text('取消'),
                            ),
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(true),
                              child: const Text('仍要关闭'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true) {
                        return;
                      }
                    }
                    setState(() => _includeDiagnostics = value);
                  },
                ),
                if (_includeDiagnostics)
                  _DiagnosticsPreview(asyncDiagnostics: asyncDiagnostics),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: <Widget>[
              OutlinedButton.icon(
                key: const ValueKey<String>('feedback-copy'),
                onPressed: _canSubmit ? _copy : null,
                icon: const Icon(Icons.copy_all_outlined),
                label: const Text('复制反馈内容'),
              ),
              OutlinedButton.icon(
                key: const ValueKey<String>('feedback-share'),
                onPressed: _canSubmit ? _share : null,
                icon: const Icon(Icons.share_outlined),
                label: const Text('系统分享'),
              ),
              OutlinedButton.icon(
                key: const ValueKey<String>('feedback-save'),
                onPressed: _canSubmit ? _saveMarkdown : null,
                icon: const Icon(Icons.save_alt_outlined),
                label: const Text('保存 Markdown'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DiagnosticsPreview extends StatelessWidget {
  const _DiagnosticsPreview({required this.asyncDiagnostics});

  final AsyncValue<FeedbackDiagnostics> asyncDiagnostics;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: asyncDiagnostics.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(8),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 12),
              Text('正在采集诊断信息…'),
            ],
          ),
        ),
        error: (Object error, StackTrace stackTrace) => const Text(
          '诊断信息暂不可用，可关闭「附带诊断信息」后导出。',
          key: ValueKey<String>('feedback-diagnostics-error'),
        ),
        data: (FeedbackDiagnostics diagnostics) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('诊断信息预览', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Container(
              key: const ValueKey<String>('feedback-diagnostics-preview'),
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                <String>[
                  for (final MapEntry<String, String> row
                      in diagnostics.markdownRows)
                    '${row.key}：${row.value}',
                ].join('\n'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            ExpansionTile(
              key: const ValueKey<String>('feedback-diagnostics-logs'),
              tilePadding: EdgeInsets.zero,
              title: Text('最近日志（${diagnostics.recentLogs.length} 条）'),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: diagnostics.recentLogs.isEmpty
                  ? <Widget>[const Text('（无日志）')]
                  : <Widget>[
                      for (final String log in diagnostics.recentLogs)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            log,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                            ),
                          ),
                        ),
                    ],
            ),
          ],
        ),
      ),
    );
  }
}
