import 'dart:async';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'application/feedback_draft_providers.dart';
import 'application/feedback_history_controller.dart';
import 'application/feedback_relay_providers.dart';
import 'data/feedback_diagnostics_collector.dart';
import 'data/feedback_draft_store.dart';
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
  List<FeedbackDraftAttachment> _draftAttachments = <FeedbackDraftAttachment>[];

  /// 本次反馈的编号；加载或切换草稿时会更新，预览与导出共用同一编号。
  late String _feedbackId;
  late DateTime _createdAt;
  FeedbackKind _kind = FeedbackKind.issue;
  bool _includeDiagnostics = true;
  bool _busy = false;

  /// 在线提交成功后禁用再次提交，避免同一编号重复创建 Issue。
  bool _submittedOnline = false;

  bool _loadingDraft = true;
  Timer? _autoSaveTimer;
  int _generation = 0;
  bool _disposed = false;
  Directory? _draftDir;
  bool _pendingMissingAttachmentHint = false;
  late final FeedbackDraftStore _draftStore;

  List<FeedbackAttachment> get _attachments => _runtimeAttachments();

  @override
  void initState() {
    super.initState();
    _draftStore = ref.read(feedbackDraftStoreProvider);
    _feedbackId = generateFeedbackId();
    _createdAt = DateTime.now().toUtc();
    unawaited(_restoreOrCreateDraft());
  }

  @override
  void dispose() {
    _disposed = true;
    _autoSaveTimer?.cancel();
    final FeedbackDraftRecord? finalRecord = _loadingDraft
        ? null
        : _buildDraftRecord();
    _descriptionController.dispose();
    _contactController.dispose();
    if (finalRecord != null) {
      unawaited(_upsertQuietly(_draftStore, finalRecord));
    }
    super.dispose();
  }

  // fire-and-forget 落盘失败不能向 zone 抛未捕获异步错误（否则会打挂测试/触发全局上报）。
  static Future<void> _upsertQuietly(
    FeedbackDraftStore store,
    FeedbackDraftRecord record,
  ) async {
    try {
      await store.upsert(record);
    } on Object {
      // 忽略末次自动落盘失败：草稿主路径（手动保存/切换/选图）仍显式处理错误。
    }
  }

  bool get _canSubmit =>
      !_loadingDraft && !_busy && _descriptionController.text.trim().isNotEmpty;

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

  List<FeedbackAttachment> _runtimeAttachments() {
    final Directory? dir = _draftDir;
    if (dir == null) {
      return <FeedbackAttachment>[
        for (final FeedbackDraftAttachment attachment in _draftAttachments)
          FeedbackAttachment(
            path: '',
            name: attachment.name,
            mimeType: attachment.mimeType,
          ),
      ];
    }
    return <FeedbackAttachment>[
      for (final FeedbackDraftAttachment attachment in _draftAttachments)
        FeedbackAttachment(
          path:
              '${dir.path}${Platform.pathSeparator}${attachment.cachedFileName}',
          name: attachment.name,
          mimeType: attachment.mimeType,
        ),
    ];
  }

  FeedbackDraftRecord _buildDraftRecord({DateTime? updatedAt}) {
    final String contact = _contactController.text.trim();
    return FeedbackDraftRecord(
      feedbackId: _feedbackId,
      kind: _kind,
      description: _descriptionController.text,
      contact: contact.isEmpty ? null : contact,
      includeDiagnostics: _includeDiagnostics,
      createdAt: _createdAt,
      updatedAt: updatedAt ?? DateTime.now().toUtc(),
      attachments: List<FeedbackDraftAttachment>.unmodifiable(
        _draftAttachments,
      ),
    );
  }

  Future<void> _restoreOrCreateDraft() async {
    final FeedbackDraftStore store = _draftStore;
    try {
      final FeedbackDraftRecord? active = await store.active();
      if (!mounted) {
        return;
      }
      if (active != null) {
        await _applyLoadedRecord(store, active);
      } else {
        await _createBlankDraft(store);
      }
    } on Object {
      if (!mounted) {
        return;
      }
    } finally {
      if (mounted) {
        setState(() => _loadingDraft = false);
        if (_pendingMissingAttachmentHint) {
          _pendingMissingAttachmentHint = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _showMessage('部分草稿图片缓存已不存在，已移除');
            }
          });
        }
      }
    }
  }

  Future<void> _applyLoadedRecord(
    FeedbackDraftStore store,
    FeedbackDraftRecord record,
  ) async {
    _feedbackId = record.feedbackId;
    _createdAt = record.createdAt;
    _kind = record.kind;
    _includeDiagnostics = record.includeDiagnostics;
    _descriptionController.text = record.description;
    _contactController.text = record.contact ?? '';
    _draftAttachments = List<FeedbackDraftAttachment>.of(record.attachments);
    _draftDir = await store.getDraftAttachmentDirectory(record.feedbackId);
    _submittedOnline = false;
    await store.setActive(record.feedbackId);
    if (store is FileFeedbackDraftStore &&
        store.lastLoadDroppedMissingAttachments) {
      _pendingMissingAttachmentHint = true;
    }
  }

  Future<void> _createBlankDraft(FeedbackDraftStore store) async {
    _feedbackId = generateFeedbackId();
    _createdAt = DateTime.now().toUtc();
    _descriptionController.clear();
    _contactController.clear();
    _kind = FeedbackKind.issue;
    _includeDiagnostics = true;
    _draftAttachments = <FeedbackDraftAttachment>[];
    _submittedOnline = false;
    _draftDir = await store.getDraftAttachmentDirectory(_feedbackId);
    await store.upsert(_buildDraftRecord());
  }

  void _markDirty() {
    if (_loadingDraft || _disposed) {
      return;
    }
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(milliseconds: 500), () {
      final int generation = _generation;
      final String feedbackId = _feedbackId;
      unawaited(() async {
        try {
          await _saveDraftForGeneration(generation, feedbackId);
        } on Object {
          // 定时自动保存失败不向外抛未捕获异步错误，后续编辑会重试。
        }
      }());
    });
  }

  Future<void> _saveDraftForGeneration(
    int generation,
    String feedbackId,
  ) async {
    if (!mounted ||
        _loadingDraft ||
        _disposed ||
        generation != _generation ||
        feedbackId != _feedbackId) {
      return;
    }
    final FeedbackDraftRecord record = _buildDraftRecord();
    final FeedbackDraftStore store = _draftStore;
    await store.upsert(record);
  }

  Future<void> _saveCurrentDraftNow() async {
    _autoSaveTimer?.cancel();
    if (_loadingDraft || _disposed) {
      return;
    }
    final FeedbackDraftStore store = _draftStore;
    final FeedbackDraftRecord record = _buildDraftRecord();
    await store.upsert(record);
  }

  Future<void> _runDraftSwitch(
    Future<void> Function(FeedbackDraftStore store) applyNew,
  ) async {
    await _saveCurrentDraftNow();
    if (!mounted) {
      return;
    }
    setState(() {
      _generation++;
      _loadingDraft = true;
    });
    _autoSaveTimer?.cancel();
    await applyNew(_draftStore);
    if (mounted) {
      setState(() => _loadingDraft = false);
    }
  }

  Future<void> _openDraftBox() async {
    await _saveCurrentDraftNow();
    if (!mounted) {
      return;
    }
    final FeedbackDraftStore store = _draftStore;
    final List<FeedbackDraftRecord> initialDrafts = await store.list();
    final String? initialActiveId = await store.activeId();
    if (!mounted) {
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (BuildContext sheetContext) {
        List<FeedbackDraftRecord> items = initialDrafts;
        String? activeId = initialActiveId;
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setSheetState) {
            Future<void> onResume(FeedbackDraftRecord item) async {
              Navigator.of(sheetContext).pop();
              if (item.feedbackId == _feedbackId) {
                return;
              }
              _autoSaveTimer?.cancel();
              await _runDraftSwitch((FeedbackDraftStore store) async {
                final FeedbackDraftRecord? fresh = await store.load(
                  item.feedbackId,
                );
                if (fresh != null) {
                  await _applyLoadedRecord(store, fresh);
                } else {
                  await _createBlankDraft(store);
                }
              });
            }

            Future<void> onDelete(FeedbackDraftRecord item) async {
              final NavigatorState sheetNavigator = Navigator.of(sheetContext);
              final bool? confirmed = await showDialog<bool>(
                context: sheetContext,
                builder: (BuildContext dialogContext) => AlertDialog(
                  title: const Text('删除草稿'),
                  content: const Text('确认删除这条本地草稿及其缓存图片？删除后不可恢复。'),
                  actions: <Widget>[
                    TextButton(
                      key: ValueKey<String>(
                        'feedback-draft-delete-cancel-${item.feedbackId}',
                      ),
                      onPressed: () => Navigator.of(dialogContext).pop(false),
                      child: const Text('取消'),
                    ),
                    TextButton(
                      key: ValueKey<String>(
                        'feedback-draft-delete-confirm-${item.feedbackId}',
                      ),
                      onPressed: () => Navigator.of(dialogContext).pop(true),
                      child: const Text('删除'),
                    ),
                  ],
                ),
              );
              if (confirmed != true) {
                return;
              }
              final FeedbackDraftStore store = _draftStore;
              await store.delete(item.feedbackId);
              if (!mounted) {
                return;
              }
              if (item.feedbackId == _feedbackId) {
                sheetNavigator.pop();
                setState(() {
                  _loadingDraft = true;
                  _generation++;
                });
                _autoSaveTimer?.cancel();
                await _createBlankDraft(store);
                if (mounted) {
                  setState(() => _loadingDraft = false);
                }
                return;
              }
              items = await store.list();
              activeId = await store.activeId();
              if (mounted && sheetContext.mounted) {
                setSheetState(() {});
              }
            }

            Future<void> onHold() async {
              Navigator.of(sheetContext).pop();
              await _runDraftSwitch(_createBlankDraft);
            }

            Future<void> onNew() async {
              Navigator.of(sheetContext).pop();
              await _runDraftSwitch(_createBlankDraft);
            }

            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.75,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        '草稿箱',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Flexible(
                        child: ListView(
                          shrinkWrap: true,
                          key: const ValueKey<String>('feedback-draft-list'),
                          children: <Widget>[
                            if (items.isEmpty)
                              const ListTile(title: Text('暂无草稿')),
                            for (final FeedbackDraftRecord item in items)
                              ListTile(
                                key: ValueKey<String>(
                                  'feedback-draft-item-${item.feedbackId}',
                                ),
                                title: Text(
                                  '${_draftSummary(item)}'
                                  '${item.feedbackId == activeId ? '（编辑中）' : ''}',
                                ),
                                subtitle: Text(
                                  '${item.feedbackId} · 附件 '
                                  '${item.attachments.length} 张 · '
                                  '${_formatDraftTime(item.updatedAt)}',
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    TextButton(
                                      key: ValueKey<String>(
                                        'feedback-draft-resume-${item.feedbackId}',
                                      ),
                                      onPressed: () => onResume(item),
                                      child: const Text('继续编辑'),
                                    ),
                                    IconButton(
                                      key: ValueKey<String>(
                                        'feedback-draft-delete-${item.feedbackId}',
                                      ),
                                      tooltip: '删除草稿',
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: () => onDelete(item),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          children: <Widget>[
                            OutlinedButton(
                              key: const ValueKey<String>(
                                'feedback-draft-hold',
                              ),
                              onPressed: onHold,
                              child: const Text('挂起当前草稿'),
                            ),
                            FilledButton(
                              key: const ValueKey<String>('feedback-draft-new'),
                              onPressed: onNew,
                              child: const Text('新建草稿'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _addImages() async {
    if (_busy || _loadingDraft) {
      return;
    }
    final int remaining =
        FeedbackDraft.maxAttachments - _draftAttachments.length;
    if (remaining <= 0) {
      _showMessage('最多添加 ${FeedbackDraft.maxAttachments} 张图片');
      return;
    }
    final FeedbackDraftStore store = _draftStore;
    final String targetFeedbackId = _feedbackId;
    try {
      final List<FeedbackAttachment> picked = await ref
          .read(feedbackExportServiceProvider)
          .pickImages(maxCount: remaining);
      if (!mounted || picked.isEmpty) {
        return;
      }
      if (targetFeedbackId != _feedbackId) {
        return;
      }
      for (final FeedbackAttachment item in picked.take(remaining)) {
        try {
          final CachedFeedbackAttachment cached = await store.cacheAttachment(
            targetFeedbackId,
            item,
          );
          if (!mounted || targetFeedbackId != _feedbackId) {
            return;
          }
          setState(() {
            _draftAttachments = <FeedbackDraftAttachment>[
              ..._draftAttachments,
              cached.meta,
            ];
          });
        } on FeedbackDraftCacheException catch (error) {
          _showMessage(error.userMessage);
        } on Object {
          _showMessage('图片缓存失败，请重试');
        }
      }
      if (mounted && targetFeedbackId == _feedbackId) {
        _markDirty();
        await _saveCurrentDraftNow();
      }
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

  Future<void> _removeImage(int index) async {
    final FeedbackDraftAttachment removed = _draftAttachments[index];
    setState(() {
      _draftAttachments = <FeedbackDraftAttachment>[..._draftAttachments]
        ..removeAt(index);
    });
    await _draftStore.removeAttachment(_feedbackId, removed.cachedFileName);
    if (mounted) {
      await _saveCurrentDraftNow();
    }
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
        _showMessage(
          service.canSavePackage
              ? '系统分享不可用，请使用「导出反馈包」保存 ZIP 后发送'
              : '系统分享不可用，请检查系统分享服务后重试',
        );
        return false;
      }
      _showMessage(
        attachments.isEmpty
            ? '已打开系统分享（ZIP 反馈包）'
            : '已打开系统分享（ZIP 反馈包含 ${attachments.length} 张图片）',
      );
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
        if (!mounted) {
          return;
        }
        await _handleAfterSubmit(package);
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
      _showMessage('反馈中继未配置，请使用「发送反馈」或「导出反馈包」提交');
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
        await _handleAfterSubmit(package);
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

  Future<void> _handleAfterSubmit(FeedbackPackage package) async {
    final bool? keep = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          key: const ValueKey<String>('feedback-keep-draft-dialog'),
          title: const Text('提交成功'),
          content: const Text('本次反馈已完成。是否将本次内容继续保留为本地草稿？（默认不保留）'),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('feedback-keep-draft-no'),
              autofocus: true,
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('不保留（默认）'),
            ),
            FilledButton(
              key: const ValueKey<String>('feedback-keep-draft-yes'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('保留为草稿'),
            ),
          ],
        );
      },
    );
    if (!mounted) {
      return;
    }
    final FeedbackDraftStore store = _draftStore;
    if (keep == true) {
      final FeedbackDraftRecord? existing = await store.load(
        package.feedbackId,
      );
      if (!mounted) {
        return;
      }
      final String contact = _contactController.text.trim();
      final FeedbackDraftRecord keptRecord =
          existing?.copyWith(
            description: _descriptionController.text,
            contact: contact.isEmpty ? null : contact,
            kind: _kind,
            includeDiagnostics: _includeDiagnostics,
            updatedAt: DateTime.now().toUtc(),
          ) ??
          _buildDraftRecord();
      await store.upsert(keptRecord);
      if (!mounted) {
        return;
      }
      setState(() {
        _loadingDraft = true;
        _generation++;
        _autoSaveTimer?.cancel();
      });
      await _createBlankDraft(store);
      if (mounted) {
        setState(() => _loadingDraft = false);
      }
      return;
    }
    setState(() {
      _loadingDraft = true;
      _generation++;
      _autoSaveTimer?.cancel();
    });
    await store.delete(package.feedbackId);
    if (!mounted) {
      return;
    }
    await _createBlankDraft(store);
    if (mounted) {
      setState(() => _loadingDraft = false);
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
      body: _loadingDraft
          ? const Center(
              child: CircularProgressIndicator(
                key: ValueKey<String>('feedback-draft-loading'),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                Card(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      ListTile(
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
                          onPressed: () =>
                              context.push('/settings/feedback/history'),
                          child: const Text('我的反馈'),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            key: const ValueKey<String>('feedback-drafts-open'),
                            onPressed: _loadingDraft ? null : _openDraftBox,
                            icon: const Icon(Icons.drafts_outlined),
                            label: const Text('草稿箱'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '反馈类型',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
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
                                    _markDirty();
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
                          onChanged: (_) {
                            setState(() {});
                            _markDirty();
                          },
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
                          onChanged: (_) {
                            setState(() {});
                            _markDirty();
                          },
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
                                  key: ValueKey<String>(
                                    'feedback-attachment-$index',
                                  ),
                                  attachment: _attachments[index],
                                  onRemove: () =>
                                      unawaited(_removeImage(index)),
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
                              _attachments.length >=
                                  FeedbackDraft.maxAttachments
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
                        key: const ValueKey<String>(
                          'feedback-diagnostics-toggle',
                        ),
                        title: const Text('附带诊断信息'),
                        subtitle: const Text('包含应用版本、设备信息与同步状态，不含账目明细'),
                        value: _includeDiagnostics,
                        onChanged: (bool value) async {
                          if (!value) {
                            final bool? confirmed = await showDialog<bool>(
                              context: context,
                              builder: (BuildContext dialogContext) =>
                                  AlertDialog(
                                    title: const Text('关闭诊断信息'),
                                    content: const Text(
                                      '关闭后将不带诊断信息，可能影响问题定位。仍要关闭？',
                                    ),
                                    actions: <Widget>[
                                      TextButton(
                                        onPressed: () => Navigator.of(
                                          dialogContext,
                                        ).pop(false),
                                        child: const Text('取消'),
                                      ),
                                      TextButton(
                                        onPressed: () => Navigator.of(
                                          dialogContext,
                                        ).pop(true),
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
                          _markDirty();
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
                      '当前平台请使用「发送反馈」；导出反馈包仅桌面端支持。',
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
                  '发送或导出成功后，可到「我的反馈」查看处理进度。',
                  key: const ValueKey<String>('feedback-history-hint'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Card(
                  key: const ValueKey<String>('feedback-draft-storage-hint'),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '草稿仅保存在本机应用数据目录，不写入销售记录，不进入备份与同步；最多 20 条、单图 10 MB、总缓存 50 MB、30 天未编辑自动清理。',
                    ),
                  ),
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

String _draftSummary(FeedbackDraftRecord item) {
  final String description = item.description.trim();
  if (description.isEmpty) {
    return '（空草稿）';
  }
  if (description.length > 40) {
    return '${description.substring(0, 40)}…';
  }
  return description;
}

String _formatDraftTime(DateTime time) {
  final DateTime local = time.toLocal();
  final String month = local.month.toString().padLeft(2, '0');
  final String day = local.day.toString().padLeft(2, '0');
  final String hour = local.hour.toString().padLeft(2, '0');
  final String minute = local.minute.toString().padLeft(2, '0');
  return '$month-$day $hour:$minute';
}
