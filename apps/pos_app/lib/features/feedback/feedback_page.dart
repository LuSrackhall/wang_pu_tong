import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'application/feedback_history_controller.dart';
import 'application/feedback_relay_providers.dart';
import 'data/feedback_diagnostics_collector.dart';
import 'data/feedback_export_service.dart';
import 'data/feedback_history_store.dart';
import 'data/feedback_relay_client.dart';
import 'domain/feedback_models.dart';
import 'domain/feedback_status.dart';

/// 意见反馈页：类型选择、描述与联系方式、图片附件、诊断信息与完整反馈包预览。
class FeedbackPage extends ConsumerStatefulWidget {
  const FeedbackPage({super.key});

  @override
  ConsumerState<FeedbackPage> createState() => _FeedbackPageState();
}

class _FeedbackPageState extends ConsumerState<FeedbackPage> {
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _contactController = TextEditingController();
  final List<FeedbackAttachment> _attachments = <FeedbackAttachment>[];

  /// 本次反馈的编号在进入页面时生成一次，预览与导出共用同一编号。
  late final String _feedbackId;
  late final DateTime _createdAt;
  FeedbackKind _kind = FeedbackKind.issue;
  bool _includeDiagnostics = true;
  bool _busy = false;

  /// 在线提交成功后禁用再次提交，避免同一编号重复创建 Issue。
  bool _submittedOnline = false;

  @override
  void initState() {
    super.initState();
    _feedbackId = generateFeedbackId();
    _createdAt = DateTime.now();
  }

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
        attachments: List<FeedbackAttachment>.unmodifiable(_attachments),
      ),
      diagnostics: diagnostics,
      feedbackId: _feedbackId,
      createdAt: _createdAt,
    );
  }

  Future<void> _addImages() async {
    if (_busy) {
      return;
    }
    final int remaining = FeedbackDraft.maxAttachments - _attachments.length;
    if (remaining <= 0) {
      _showMessage('最多添加 ${FeedbackDraft.maxAttachments} 张图片');
      return;
    }
    try {
      final List<FeedbackAttachment> picked = await ref
          .read(feedbackExportServiceProvider)
          .pickImages(maxCount: remaining);
      if (!mounted || picked.isEmpty) {
        return;
      }
      setState(() {
        _attachments.addAll(picked.take(remaining));
      });
      if (picked.length > remaining) {
        _showMessage('最多添加 ${FeedbackDraft.maxAttachments} 张图片，已忽略多余图片');
      }
    } on UnimplementedError {
      _showMessage('当前平台暂不支持选择图片');
    } on MissingPluginException {
      _showMessage('当前平台暂不支持选择图片');
    } on Object catch (error) {
      _showMessage('选择图片失败：$error');
    }
  }

  void _removeImage(int index) {
    setState(() => _attachments.removeAt(index));
  }

  Future<void> _copy() {
    return _runExport((FeedbackPackage package) async {
      await ref
          .read(feedbackExportServiceProvider)
          .copyText(package.toMarkdown());
      _showMessage('反馈文字已复制（不含图片）；完整图文请使用「发送反馈」或「导出反馈包」');
      return true;
    });
  }

  Future<void> _share() {
    return _runExport((FeedbackPackage package) async {
      final FeedbackExportService service = ref.read(
        feedbackExportServiceProvider,
      );
      final List<FeedbackAttachment> attachments = package.draft.attachments;
      final FeedbackShareResult result = await service.sharePackage(
        feedbackZipFileName(DateTime.now()),
        package.toMarkdown(),
        subject: '旺铺通意见反馈',
        shareText: attachments.isEmpty
            ? '旺铺通意见反馈包（详见 ZIP 内 feedback.md）'
            : '旺铺通意见反馈包（含 ${attachments.length} 张图片，详见 ZIP 内 feedback.md）',
        attachments: attachments,
      );
      if (result == FeedbackShareResult.unavailable) {
        await service.copyText(package.toMarkdown());
        _showMessage('系统分享不可用，已复制反馈文字（不含图片）到剪贴板');
      } else {
        _showMessage(
          attachments.isEmpty
              ? '已打开系统分享（ZIP 反馈包）'
              : '已打开系统分享（ZIP 反馈包含 ${attachments.length} 张图片）',
        );
      }
      return true;
    });
  }

  Future<void> _exportPackage() {
    return _runExport((FeedbackPackage package) async {
      final List<FeedbackAttachment> attachments = package.draft.attachments;
      final String? path = await ref
          .read(feedbackExportServiceProvider)
          .savePackage(
            feedbackZipFileName(DateTime.now()),
            package.toMarkdown(),
            attachments: attachments,
          );
      if (path == null) {
        return false;
      }
      _showMessage(
        attachments.isEmpty
            ? '反馈包 ZIP 已保存到 $path'
            : '反馈包 ZIP 已保存到 $path（含 ${attachments.length} 张图片）',
      );
      return true;
    });
  }

  Future<void> _runExport(
    Future<bool> Function(FeedbackPackage package) action,
  ) async {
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
      final FeedbackPackage package = _buildPackage(diagnostics);
      final bool succeeded = await action(package);
      if (succeeded) {
        await _recordHistory(package);
      }
    } on Object catch (error) {
      _showMessage('操作失败：$error');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _submitOnline() async {
    if (!_canSubmit || _submittedOnline) {
      return;
    }
    final FeedbackRelayClient client = ref.read(feedbackRelayClientProvider);
    if (!client.isAvailable) {
      _showMessage('反馈中继未配置，请使用「发送反馈」或「复制」提交');
      return;
    }
    setState(() => _busy = true);
    try {
      FeedbackDiagnostics? diagnostics;
      if (_includeDiagnostics) {
        try {
          diagnostics = await ref.read(feedbackDiagnosticsProvider.future);
        } on Object {
          _showMessage('诊断信息采集失败，未在线提交。如仍需反馈，请关闭「附带诊断信息」后重试。');
          return;
        }
      }
      final FeedbackPackage package = _buildPackage(diagnostics);
      try {
        final FeedbackRelayResult result = await client.submit(package);
        await _recordOnlineSuccess(package, result);
        if (!mounted) {
          return;
        }
        setState(() => _submittedOnline = true);
        _showMessage('已在线提交，Issue #${result.issueNumber}，可在「我的反馈」查看进度');
      } on FeedbackRelayException catch (error) {
        await _recordHistory(package);
        _showMessage('${error.message}。已保留本地记录，可使用「发送反馈」或「导出反馈包」提交');
      } on Object catch (error) {
        await _recordHistory(package);
        _showMessage('在线提交失败：$error。已保留本地记录，可使用「发送反馈」或「导出反馈包」提交');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _recordOnlineSuccess(
    FeedbackPackage package,
    FeedbackRelayResult result,
  ) async {
    try {
      final DateTime checkedAt = DateTime.now().toUtc();
      await ref
          .read(feedbackHistoryStoreProvider)
          .upsert(
            FeedbackHistoryEntry.fromPackage(package).copyWith(
              issueNumber: result.issueNumber,
              issueUrl: result.issueUrl,
              status: FeedbackIssueState.accepted,
              lastCheckedAt: checkedAt,
            ),
          );
    } on Object catch (error) {
      _showMessage('已在线提交，但写入本地历史失败：$error');
    }
  }

  Future<void> _recordHistory(FeedbackPackage package) async {
    try {
      final FeedbackHistoryStore store = ref.read(feedbackHistoryStoreProvider);
      final FeedbackHistoryEntry fresh = FeedbackHistoryEntry.fromPackage(
        package,
      );
      // 已在线提交过的记录保留 Issue 与状态，避免手动路径覆盖为未知状态。
      for (final FeedbackHistoryEntry entry in await store.load()) {
        if (entry.feedbackId == package.feedbackId &&
            entry.issueNumber != null) {
          return;
        }
      }
      await store.upsert(fresh);
    } on Object catch (error) {
      _showMessage('反馈已生成，但写入本地历史失败：$error');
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
    final FeedbackDiagnostics? previewDiagnostics = _includeDiagnostics
        ? asyncDiagnostics.asData?.value
        : null;
    final String packagePreview = _buildPackage(
      previewDiagnostics,
    ).toMarkdown();
    return Scaffold(
      appBar: AppBar(title: const Text('意见反馈')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: ListTile(
              key: const ValueKey<String>('feedback-id-card'),
              leading: const Icon(Icons.tag_outlined),
              title: const Text('本次反馈编号'),
              subtitle: SelectableText(
                _feedbackId,
                key: const ValueKey<String>('feedback-id'),
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              trailing: TextButton(
                key: const ValueKey<String>('feedback-history-open'),
                onPressed: () => context.push('/settings/feedback/history'),
                child: const Text('我的反馈'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('反馈类型', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(
                    key: const ValueKey<String>('feedback-kind'),
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final FeedbackKind kind in FeedbackKind.values)
                        ChoiceChip(
                          key: ValueKey<String>(
                            'feedback-kind-${kind.wireName}',
                          ),
                          label: Text(kind.label),
                          selected: _kind == kind,
                          onSelected: (bool selected) {
                            if (selected) {
                              setState(() => _kind = kind);
                            }
                          },
                        ),
                    ],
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
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '图片附件（最多 ${FeedbackDraft.maxAttachments} 张）',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Text(
                        '${_attachments.length}/${FeedbackDraft.maxAttachments}',
                        key: const ValueKey<String>(
                          'feedback-attachment-count',
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text('支持从相册或文件选择，随发送与导出的 ZIP 反馈包一并提供。'),
                  if (_attachments.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        for (
                          var index = 0;
                          index < _attachments.length;
                          index++
                        )
                          _AttachmentPreview(
                            key: ValueKey<String>('feedback-attachment-$index'),
                            attachment: _attachments[index],
                            onRemove: () => _removeImage(index),
                            removeKey: ValueKey<String>(
                              'feedback-remove-image-$index',
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const ValueKey<String>('feedback-add-image'),
                    onPressed:
                        _attachments.length >= FeedbackDraft.maxAttachments
                        ? null
                        : _addImages,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: const Text('添加图片'),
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
          const SizedBox(height: 12),
          Card(
            child: ExpansionTile(
              key: const ValueKey<String>('feedback-package-preview'),
              title: const Text('完整反馈包预览'),
              subtitle: const Text('包含反馈内容、诊断信息、最近日志与图片缩略图'),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (_attachments.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        for (
                          var index = 0;
                          index < _attachments.length;
                          index++
                        )
                          _PackageThumbnail(
                            key: ValueKey<String>(
                              'feedback-preview-thumbnail-$index',
                            ),
                            attachment: _attachments[index],
                          ),
                      ],
                    ),
                  ),
                if (_includeDiagnostics && asyncDiagnostics.isLoading)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('诊断信息采集中，预览将在采集完成后更新。'),
                  ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: SelectableText(
                    packagePreview,
                    key: const ValueKey<String>(
                      'feedback-package-preview-text',
                    ),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: <Widget>[
              if (ref.watch(feedbackRelayAvailableProvider))
                FilledButton.icon(
                  key: const ValueKey<String>('feedback-submit-online'),
                  onPressed: _canSubmit && !_submittedOnline
                      ? _submitOnline
                      : null,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: const Text('在线提交'),
                ),
              FilledButton.icon(
                key: const ValueKey<String>('feedback-share'),
                onPressed: _canSubmit ? _share : null,
                icon: const Icon(Icons.send_outlined),
                label: const Text('发送反馈'),
              ),
              OutlinedButton.icon(
                key: const ValueKey<String>('feedback-copy'),
                onPressed: _canSubmit ? _copy : null,
                icon: const Icon(Icons.copy_all_outlined),
                label: const Text('复制文字（不含图片）'),
              ),
              if (ref.watch(feedbackExportServiceProvider).canSavePackage)
                OutlinedButton.icon(
                  key: const ValueKey<String>('feedback-save'),
                  onPressed: _canSubmit ? _exportPackage : null,
                  icon: const Icon(Icons.ios_share_outlined),
                  label: const Text('导出反馈包'),
                ),
            ],
          ),
          if (!ref.watch(feedbackExportServiceProvider).canSavePackage)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '当前平台请使用「发送反馈」或「复制」；导出反馈包仅桌面端支持。',
                key: const ValueKey<String>('feedback-save-unavailable'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 8),
          if (ref.watch(feedbackRelayAvailableProvider))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '在线提交仅发送公开版内容，不含联系方式；图片会上传为公开 GitHub 附件，请先脱敏。',
                key: const ValueKey<String>('feedback-online-privacy'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          Text(
            '发送、复制或导出成功后，可到「我的反馈」查看处理进度。',
            key: const ValueKey<String>('feedback-history-hint'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _AttachmentPreview extends StatelessWidget {
  const _AttachmentPreview({
    super.key,
    required this.attachment,
    required this.onRemove,
    required this.removeKey,
  });

  final FeedbackAttachment attachment;
  final VoidCallback onRemove;
  final Key removeKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 132,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: 56,
            child: Image.file(
              File(attachment.path),
              fit: BoxFit.cover,
              errorBuilder:
                  (
                    BuildContext context,
                    Object error,
                    StackTrace? stackTrace,
                  ) => const Icon(Icons.image_outlined, size: 32),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            attachment.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          IconButton(
            key: removeKey,
            tooltip: '删除图片',
            icon: const Icon(Icons.delete_outline, size: 18),
            visualDensity: VisualDensity.compact,
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

class _PackageThumbnail extends StatelessWidget {
  const _PackageThumbnail({super.key, required this.attachment});

  final FeedbackAttachment attachment;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 88,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.file(
              File(attachment.path),
              width: 88,
              height: 88,
              fit: BoxFit.cover,
              errorBuilder:
                  (
                    BuildContext context,
                    Object error,
                    StackTrace? stackTrace,
                  ) => Container(
                    width: 88,
                    height: 88,
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    child: const Icon(Icons.image_outlined, size: 32),
                  ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            attachment.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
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
