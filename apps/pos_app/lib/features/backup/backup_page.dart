import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';

import 'application/backup_controller.dart';
import 'backup_passphrase_dialog.dart';
import 'backup_path_dialog.dart';
import 'data/backup_service.dart';

/// 备份与恢复页：全量/时间范围导出、文件分享、备份导入与批次报告。
class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});

  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  static const String _timeoutErrorMessage = '系统文件对话框等待超时，请点击「重试」重新操作，或点击「返回」。';

  DateTime? _rangeFrom;
  DateTime? _rangeTo;
  String? _errorText;
  VoidCallback? _retryAction;

  bool get _isWindows => defaultTargetPlatform == TargetPlatform.windows;

  void _resetError() {
    if (_errorText == null && _retryAction == null) {
      return;
    }
    setState(() {
      _errorText = null;
      _retryAction = null;
    });
  }

  String _errorMessageFor(Object error, String prefix) {
    final String text = error.toString();
    if (text.contains('已取消等待系统文件对话框')) {
      return '已取消等待系统文件对话框';
    }
    if (text.contains('对话框等待超时')) {
      return _timeoutErrorMessage;
    }
    return '$prefix$error';
  }

  String _suggestedBackupName({
    DateTime? from,
    DateTime? to,
    required bool encrypted,
  }) {
    final DateTime now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    final String stamp =
        '${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    final String suffix = encrypted ? '.wptbak' : '.json';
    return from == null && to == null
        ? 'wang_pu_tong_backup_$stamp$suffix'
        : 'wang_pu_tong_backup_${stamp}_range$suffix';
  }

  Future<void> _export({
    DateTime? from,
    DateTime? to,
    String? passphrase,
  }) async {
    _resetError();
    try {
      String? savePath;
      if (_isWindows) {
        savePath = await showBackupSavePathDialog(
          context,
          suggestedName: _suggestedBackupName(
            from: from,
            to: to,
            encrypted: passphrase != null && passphrase.isNotEmpty,
          ),
        );
        if (savePath == null || savePath.isEmpty) {
          return;
        }
      }
      await ref
          .read(backupControllerProvider.notifier)
          .export(
            from: from,
            to: to,
            passphrase: passphrase,
            savePath: savePath,
          );
    } catch (error) {
      if (mounted) {
        final bool timedOut = error.toString().contains('对话框等待超时');
        setState(() {
          _errorText = _errorMessageFor(error, '导出失败：');
          _retryAction = timedOut
              ? () => _export(from: from, to: to, passphrase: passphrase)
              : null;
        });
      }
    }
  }

  Future<void> _import() async {
    _resetError();
    String? filePath;
    try {
      if (_isWindows) {
        filePath = await showBackupImportPathDialog(context);
        if (filePath == null || filePath.isEmpty) {
          return;
        }
      }
      await ref
          .read(backupControllerProvider.notifier)
          .importBackup(filePath: filePath);
    } on BackupException catch (error) {
      if (error.message.contains('已加密') && mounted) {
        final String? passphrase = await showBackupPassphraseDialog(
          context,
          title: '输入备份密码',
          message: error.message,
        );
        if (passphrase == null || passphrase.isEmpty) {
          return;
        }
        try {
          await ref
              .read(backupControllerProvider.notifier)
              .importBackup(passphrase: passphrase, filePath: filePath);
        } on BackupException catch (retryError) {
          if (mounted) {
            setState(() => _errorText = retryError.message);
          }
        } catch (retryError) {
          if (mounted) {
            final bool timedOut = retryError.toString().contains('对话框等待超时');
            setState(() {
              _errorText = _errorMessageFor(retryError, '导入失败：');
              _retryAction = timedOut ? _import : null;
            });
          }
        }
        return;
      }
      // 时间范围包等导入端硬性拒绝：直接显示具体原因。
      if (mounted) {
        setState(() => _errorText = error.message);
      }
    } catch (error) {
      if (mounted) {
        final bool timedOut = error.toString().contains('对话框等待超时');
        setState(() {
          _errorText = _errorMessageFor(error, '导入失败：');
          _retryAction = timedOut ? _import : null;
        });
      }
    }
  }

  Future<void> _pickRange() async {
    final DateTimeRange? range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (range != null) {
      setState(() {
        _rangeFrom = range.start;
        _rangeTo = range.end;
      });
    }
  }

  Widget _pickerWaitingBlock() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: <Widget>[
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              '正在等待系统文件对话框，请在系统窗口中选择或取消；'
              '若窗口未出现，可点击右侧取消。',
              key: ValueKey<String>('backup-picker-waiting'),
              style: TextStyle(fontSize: 12),
            ),
          ),
          TextButton(
            key: const ValueKey<String>('backup-picker-cancel'),
            onPressed: () => ref
                .read(backupControllerProvider.notifier)
                .cancelWaitingForPicker(),
            child: const Text('取消等待'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<BackupState> async = ref.watch(backupControllerProvider);
    final AsyncValue<List<ImportBatchRecord>> batches = ref.watch(
      importBatchesProvider,
    );
    final BackupState state = async.value ?? const BackupState();
    return Scaffold(
      appBar: AppBar(title: const Text('备份与恢复')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('导出备份', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text(
                    '按时间范围导出仅用于审计与人工核对，不得作为恢复包导入。',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  if (state.waitingForExportPicker) _pickerWaitingBlock(),
                  Row(
                    children: <Widget>[
                      FilledButton.icon(
                        key: const ValueKey<String>('backup-export-all'),
                        onPressed: state.busy
                            ? null
                            : () async {
                                final String? passphrase =
                                    await showBackupPassphraseDialog(
                                      context,
                                      title: '设置备份密码',
                                      message: '全量备份将使用该密码加密，导入时需要输入同一密码。',
                                    );
                                if (passphrase == null || passphrase.isEmpty) {
                                  return;
                                }
                                await _export(passphrase: passphrase);
                              },
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('全量导出'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        key: const ValueKey<String>('backup-export-range'),
                        onPressed: state.busy
                            ? null
                            : () async {
                                await _pickRange();
                                final DateTime? from = _rangeFrom;
                                final DateTime? to = _rangeTo;
                                if (from != null && to != null) {
                                  await _export(
                                    from: from,
                                    to: to.add(const Duration(days: 1)),
                                  );
                                }
                              },
                        icon: const Icon(Icons.date_range_outlined),
                        label: const Text('按时间范围导出'),
                      ),
                    ],
                  ),
                  if (state.lastExport != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Text(
                      '已导出 ${state.lastExport!.eventCount} 条事件\n'
                      '文件：${state.lastExport!.filePath}',
                      key: const ValueKey<String>('backup-export-result'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const ValueKey<String>('backup-share'),
                      onPressed: () => ref
                          .read(backupControllerProvider.notifier)
                          .share(state.lastExport!.filePath),
                      icon: const Icon(Icons.share_outlined),
                      label: const Text('分享文件'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('导入备份', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text(
                    '按时间范围导出的文件仅用于审计与人工核对，'
                    '导入端会直接拒绝，不能作为恢复包导入。',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  if (state.waitingForImportPicker) _pickerWaitingBlock(),
                  FilledButton.icon(
                    key: const ValueKey<String>('backup-import'),
                    onPressed: state.busy ? null : _import,
                    icon: const Icon(Icons.upload_file_outlined),
                    label: const Text('选择备份文件导入'),
                  ),
                  if (state.lastImport != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Text(
                      '总事件 ${state.lastImport!.totalEvents} · '
                      '导入 ${state.lastImport!.importedEvents} · '
                      '重复 ${state.lastImport!.duplicateEvents} · '
                      '冲突 ${state.lastImport!.conflictEvents} · '
                      '拒绝 ${state.lastImport!.rejectedEvents}',
                      key: const ValueKey<String>('backup-import-report'),
                    ),
                    Text(
                      '内容哈希：${state.lastImport!.contentHash}',
                      key: const ValueKey<String>('backup-import-hash'),
                    ),
                    for (final ImportConflict conflict
                        in state.lastImport!.conflicts)
                      Text(
                        '冲突：${conflict.existingSource} '
                        '(${conflict.incomingEventId})',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    for (final ImportRejection rejection
                        in state.lastImport!.rejections)
                      Text(
                        '拒绝：${rejection.reason.wireName} '
                        '${rejection.message}',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          Card(
            child: ListTile(
              key: const ValueKey<String>('backup-host-recovery-entry'),
              leading: const Icon(Icons.settings_backup_restore_outlined),
              title: const Text('店主机备份与换机恢复'),
              subtitle: const Text('店主机全量备份、换机恢复与终端接管'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/settings/backup/host-recovery'),
            ),
          ),
          if (_errorText != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    _errorText!,
                    key: const ValueKey<String>('backup-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  if (_retryAction != null)
                    Row(
                      children: <Widget>[
                        TextButton(
                          key: const ValueKey<String>('backup-error-retry'),
                          onPressed: () {
                            final VoidCallback retry = _retryAction!;
                            _resetError();
                            retry();
                          },
                          child: const Text('重试'),
                        ),
                        TextButton(
                          key: const ValueKey<String>('backup-error-return'),
                          onPressed: _resetError,
                          child: const Text('返回'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Text('最近导入批次', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          batches.when(
            loading: () => const SizedBox.shrink(),
            error: (Object error, StackTrace stackTrace) =>
                Text('批次加载失败：$error'),
            data: (List<ImportBatchRecord> records) {
              if (records.isEmpty) {
                return const Text('暂无导入批次');
              }
              return Column(
                children: <Widget>[
                  for (final ImportBatchRecord record in records)
                    Card(
                      child: ListTile(
                        key: ValueKey<String>('backup-batch-${record.batchId}'),
                        title: Text(record.batchId),
                        isThreeLine: true,
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              '${record.source} · ${record.eventCount} 条'
                              '（重复 ${record.duplicateCount}）',
                            ),
                            Text(
                              '内容哈希：${record.contentHash ?? '—'}',
                              key: ValueKey<String>(
                                'backup-batch-hash-${record.batchId}',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
