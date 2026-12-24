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
import 'data/backup_file_service.dart';
import 'data/backup_service.dart';

/// 备份与恢复页：全量/时间范围导出、文件分享、备份导入与批次报告。
class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});

  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage>
    with WidgetsBindingObserver {
  static const String _timeoutErrorMessage = '系统文件对话框等待超时，请点击「重试」重新操作，或点击「返回」。';

  DateTime? _rangeFrom;
  DateTime? _rangeTo;
  String? _errorText;
  VoidCallback? _retryAction;
  bool _sawPausedWhileWaiting = false;

  bool get _isWindows => defaultTargetPlatform == TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    final BackupState? state = ref.read(backupControllerProvider).value;
    final bool waiting =
        state != null &&
        (state.waitingForExportPicker || state.waitingForImportPicker);
    if (lifecycleState == AppLifecycleState.paused ||
        lifecycleState == AppLifecycleState.hidden ||
        lifecycleState == AppLifecycleState.detached) {
      _sawPausedWhileWaiting = waiting;
      return;
    }
    if (lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (!waiting || !_sawPausedWhileWaiting) {
      _sawPausedWhileWaiting = false;
      return;
    }
    _sawPausedWhileWaiting = false;
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!mounted) {
        return;
      }
      final BackupState? current = ref.read(backupControllerProvider).value;
      if (current != null &&
          (current.waitingForExportPicker || current.waitingForImportPicker)) {
        ref.read(backupControllerProvider.notifier).cancelWaitingForPicker();
      }
    });
  }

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

  DateTime? _lastExportFrom;
  DateTime? _lastExportTo;
  String? _lastExportPassphrase;
  String? _lastImportPath;
  String? _lastImportPassphrase;

  Future<void> _export({
    DateTime? from,
    DateTime? to,
    String? passphrase,
  }) async {
    _resetError();
    _lastExportFrom = from;
    _lastExportTo = to;
    _lastExportPassphrase = passphrase;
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
      if (error is BackupPickerCancelled) {
        return;
      }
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

  Future<void> _import({String? path, String? passphrase}) async {
    _resetError();
    _lastImportPath = path;
    _lastImportPassphrase = passphrase;
    String? importPath = path;
    try {
      if (importPath == null && _isWindows) {
        importPath = await showBackupImportPathDialog(context);
        if (importPath == null || importPath.isEmpty) {
          return;
        }
      }
      await ref
          .read(backupControllerProvider.notifier)
          .importBackup(passphrase: passphrase, path: importPath);
    } on BackupException catch (error) {
      if (error.message.contains('已加密') && mounted) {
        final String? enteredPassphrase = await showBackupPassphraseDialog(
          context,
          title: '输入备份密码',
          message: error.message,
        );
        if (enteredPassphrase == null || enteredPassphrase.isEmpty) {
          return;
        }
        _lastImportPassphrase = enteredPassphrase;
        try {
          await ref
              .read(backupControllerProvider.notifier)
              .importBackup(passphrase: enteredPassphrase, path: importPath);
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
      if (error is BackupPickerCancelled) {
        return;
      }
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

  Future<void> _retryPickerRecover() async {
    final BackupPickerRecover? recover = ref
        .read(backupControllerProvider)
        .value
        ?.pickerRecover;
    if (recover == null) {
      return;
    }
    switch (recover.operation) {
      case BackupPickerOperation.export:
        await _export(
          from: _lastExportFrom,
          to: _lastExportTo,
          passphrase: _lastExportPassphrase,
        );
      case BackupPickerOperation.import:
        await _import(path: _lastImportPath, passphrase: _lastImportPassphrase);
    }
  }

  void _dismissPickerRecover() {
    ref.read(backupControllerProvider.notifier).dismissPickerRecover();
  }

  void _cancelWaitingForPicker() {
    ref.read(backupControllerProvider.notifier).cancelWaitingForPicker();
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<BackupState> async = ref.watch(backupControllerProvider);
    final AsyncValue<List<ImportBatchRecord>> batches = ref.watch(
      importBatchesProvider,
    );
    final AsyncValue<List<RecentBackupFile>> recentBackups = ref.watch(
      recentBackupsProvider,
    );
    final BackupState state = async.value ?? const BackupState();
    return Scaffold(
      appBar: AppBar(title: const Text('备份与恢复')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(
              '同一台设备：备份本机数据 / 从备份恢复。换到新设备：换机到新设备。',
              key: ValueKey<String>('backup-scenario-guide'),
            ),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '备份本机数据',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '审计导出（不可恢复）仅用于审计与人工核对，不得作为恢复包导入。',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  if (state.waitingForExportPicker)
                    _BackupPickerWaiting(
                      operation: BackupPickerOperation.export,
                      onCancel: _cancelWaitingForPicker,
                    ),
                  if (state.pickerRecover?.operation ==
                      BackupPickerOperation.export)
                    _BackupPickerRecoverNotice(
                      recover: state.pickerRecover!,
                      onRetry: _retryPickerRecover,
                      onBack: _dismissPickerRecover,
                    ),
                  FilledButton.icon(
                    key: const ValueKey<String>('backup-export-all'),
                    onPressed: state.busy
                        ? null
                        : () async {
                            final String? passphrase =
                                await showBackupPassphraseDialog(
                                  context,
                                  title: '设置备份密码',
                                  message: '备份本机数据将使用该密码加密，导入时需要输入同一密码。',
                                  requireConfirmation: true,
                                );
                            if (passphrase == null || passphrase.isEmpty) {
                              return;
                            }
                            await _export(passphrase: passphrase);
                          },
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('备份本机数据'),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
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
                    child: const Text('审计导出（不可恢复）'),
                  ),
                  if (state.lastExport != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Text(
                      '${state.lastExport!.eventCount == 0 ? '已备份 0 条记录（新店暂无数据，属正常）' : '已备份 ${state.lastExport!.eventCount} 条记录'}\n'
                      '已保存在本机：${backupFileBaseName(state.lastExport!.filePath)}',
                      key: const ValueKey<String>('backup-export-result'),
                    ),
                    if (state.lastExport!.from == null &&
                        state.lastExport!.to == null) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        '本次备份：商品 ${state.lastExport!.productCount} 个 · '
                        '订单 ${state.lastExport!.orderCount} 笔 · '
                        '班次 ${state.lastExport!.shiftCount} 个',
                        key: const ValueKey<String>('backup-export-counts'),
                      ),
                    ],
                    const SizedBox(height: 4),
                    const Text(
                      '备份成功',
                      key: ValueKey<String>('backup-success-hint'),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      '备份文件已生成，可分享或另存到系统可见位置',
                      key: ValueKey<String>('backup-share-hint'),
                    ),
                    if (state.lastExport!.from == null &&
                        state.lastExport!.to == null) ...<Widget>[
                      const SizedBox(height: 8),
                      Text(
                        '备份文件保存在本机应用数据目录'
                        '（${backupFileBaseName(state.lastExport!.filePath)}）。'
                        '请点下方「分享/另存」发送到外部存储（U 盘/网盘等）；'
                        '恢复时用「从备份恢复」选择该文件。',
                        key: const ValueKey<String>(
                          'backup-export-location-guidance',
                        ),
                      ),
                      if (state.lastExport!.eventCount == 0) ...<Widget>[
                        const SizedBox(height: 8),
                        const Text(
                          '当前还没有可备份的数据。'
                          '请先去「商品」页建商品，'
                          '或去「收银」页开单后再回来备份。',
                          key: ValueKey<String>('backup-export-empty-guidance'),
                        ),
                      ],
                      const SizedBox(height: 8),
                      const Text(
                        '请先「分享/另存」到外部存储，才能用于恢复',
                        key: ValueKey<String>('backup-export-share-hint'),
                      ),
                    ],
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      key: const ValueKey<String>('backup-share'),
                      onPressed: () => ref
                          .read(backupControllerProvider.notifier)
                          .share(state.lastExport!.filePath),
                      icon: const Icon(Icons.share_outlined),
                      label: const Text('分享/另存'),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      children: <Widget>[
                        TextButton(
                          key: const ValueKey<String>(
                            'backup-next-step-products',
                          ),
                          onPressed: () => context.go('/products'),
                          child: const Text('去建商品'),
                        ),
                        TextButton(
                          key: const ValueKey<String>(
                            'backup-next-step-checkout',
                          ),
                          onPressed: () => context.go('/'),
                          child: const Text('去开单'),
                        ),
                      ],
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
                  Text('从备份恢复', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text(
                    '审计导出（不可恢复）的文件仅用于审计与人工核对，'
                    '导入端会直接拒绝，不能作为恢复包导入。',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  if (state.waitingForImportPicker)
                    _BackupPickerWaiting(
                      operation: BackupPickerOperation.import,
                      onCancel: _cancelWaitingForPicker,
                    ),
                  if (state.pickerRecover?.operation ==
                      BackupPickerOperation.import)
                    _BackupPickerRecoverNotice(
                      recover: state.pickerRecover!,
                      onRetry: _retryPickerRecover,
                      onBack: _dismissPickerRecover,
                    ),
                  FilledButton.icon(
                    key: const ValueKey<String>('backup-import'),
                    onPressed: state.busy ? null : _import,
                    icon: const Icon(Icons.upload_file_outlined),
                    label: const Text('从备份恢复'),
                  ),
                  const SizedBox(height: 12),
                  recentBackups.when(
                    loading: () => const SizedBox.shrink(),
                    error: (Object error, StackTrace stackTrace) =>
                        const SizedBox.shrink(),
                    data: (List<RecentBackupFile> files) => Column(
                      key: const ValueKey<String>('backup-recent-list'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '最近备份',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        if (files.isEmpty)
                          const Text(
                            '暂无最近备份',
                            key: ValueKey<String>('backup-recent-empty'),
                          )
                        else
                          for (int index = 0; index < files.length; index++)
                            ListTile(
                              key: ValueKey<String>(
                                'backup-recent-item-$index',
                              ),
                              contentPadding: EdgeInsets.zero,
                              title: Text(files[index].fileName),
                              subtitle: Text(
                                _formatBackupTime(files[index].modifiedAt),
                              ),
                              onTap: () => _import(path: files[index].path),
                            ),
                      ],
                    ),
                  ),
                  if (state.lastImport != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Text(
                      '总记录 ${state.lastImport!.totalEvents} · '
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
              title: const Text('换机到新设备'),
              subtitle: const Text('换一台新设备时，把原主收银机的数据迁到新设备'),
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
                return const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('还没有导入过备份'),
                    SizedBox(height: 4),
                    Text('下一步：先点上方「备份本机数据」做第一次备份。'),
                  ],
                );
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

class _BackupPickerWaiting extends StatelessWidget {
  const _BackupPickerWaiting({required this.operation, required this.onCancel});

  final BackupPickerOperation operation;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey<String>('backup-picker-waiting'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: <Widget>[
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '正在等待系统文件对话框，请在系统窗口中选择或取消；'
              '若窗口未出现，可点击右侧取消。',
              key: ValueKey<String>(switch (operation) {
                BackupPickerOperation.export => 'backup-picker-waiting-export',
                BackupPickerOperation.import => 'backup-picker-waiting-import',
              }),
              style: const TextStyle(fontSize: 12),
            ),
          ),
          TextButton(
            key: const ValueKey<String>('backup-picker-cancel'),
            onPressed: onCancel,
            child: const Text('取消等待'),
          ),
        ],
      ),
    );
  }
}

class _BackupPickerRecoverNotice extends StatelessWidget {
  const _BackupPickerRecoverNotice({
    required this.recover,
    required this.onRetry,
    required this.onBack,
  });

  final BackupPickerRecover recover;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey<String>('backup-picker-recover'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(recover.message, style: const TextStyle(fontSize: 12)),
          Row(
            children: <Widget>[
              TextButton(
                key: const ValueKey<String>('backup-picker-retry'),
                onPressed: onRetry,
                child: const Text('重试'),
              ),
              TextButton(
                key: const ValueKey<String>('backup-picker-back'),
                onPressed: onBack,
                child: const Text('返回'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _formatBackupTime(DateTime time) {
  final DateTime local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
