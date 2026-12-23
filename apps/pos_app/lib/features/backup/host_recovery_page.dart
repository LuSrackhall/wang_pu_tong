// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import 'application/backup_controller.dart';
import 'application/host_recovery_controller.dart';
import 'backup_passphrase_dialog.dart';
import 'data/backup_file_service.dart';
import 'data/host_recovery_service.dart';

/// 店主机备份与换机恢复页。
///
/// 原店主机导出全量备份文件；新店主机选择备份文件恢复，校验通过后本机
/// 自动切换为店主机并开始广播，店内终端可重新发现并连接新店主机。
class HostRecoveryPage extends ConsumerStatefulWidget {
  const HostRecoveryPage({super.key});

  @override
  ConsumerState<HostRecoveryPage> createState() => _HostRecoveryPageState();
}

class _HostRecoveryPageState extends ConsumerState<HostRecoveryPage> {
  String? _errorText;
  String? _lastExportPassphrase;
  String? _lastRestorePassphrase;

  Future<void> _export({String? passphrase}) async {
    setState(() => _errorText = null);
    _lastExportPassphrase = passphrase;
    try {
      await ref
          .read(hostRecoveryControllerProvider.notifier)
          .exportHostBackup(passphrase: passphrase);
    } catch (error) {
      if (error is SystemFilePickerTimeout || error is BackupPickerCancelled) {
        return;
      }
      if (mounted) {
        setState(() => _errorText = '备份导出失败：$error');
      }
    }
  }

  Future<void> _restore({String? passphrase}) async {
    setState(() => _errorText = null);
    _lastRestorePassphrase = passphrase;
    try {
      await ref
          .read(hostRecoveryControllerProvider.notifier)
          .restoreFromFile(passphrase: passphrase);
    } on HostRecoveryException catch (error) {
      if (error.message.contains('已加密') && mounted) {
        final String? enteredPassphrase = await showBackupPassphraseDialog(
          context,
          title: '输入备份密码',
          message: error.message,
        );
        if (enteredPassphrase == null || enteredPassphrase.isEmpty) {
          return;
        }
        _lastRestorePassphrase = enteredPassphrase;
        try {
          await ref
              .read(hostRecoveryControllerProvider.notifier)
              .restoreFromFile(passphrase: enteredPassphrase);
        } on HostRecoveryException catch (retryError) {
          if (mounted) {
            setState(() => _errorText = retryError.message);
          }
        } catch (retryError) {
          if (mounted) {
            setState(() => _errorText = '换机恢复失败：$retryError');
          }
        }
        return;
      }
      if (mounted) {
        setState(() => _errorText = error.message);
      }
    } catch (error) {
      if (error is SystemFilePickerTimeout || error is BackupPickerCancelled) {
        return;
      }
      if (mounted) {
        setState(() => _errorText = '换机恢复失败：$error');
      }
    }
  }

  Future<void> _retryPickerRecover() async {
    final BackupPickerRecover? recover = ref
        .read(hostRecoveryControllerProvider)
        .value
        ?.pickerRecover;
    if (recover == null) {
      return;
    }
    switch (recover.operation) {
      case BackupPickerOperation.export:
        await _export(passphrase: _lastExportPassphrase);
      case BackupPickerOperation.import:
        await _restore(passphrase: _lastRestorePassphrase);
    }
  }

  void _dismissPickerRecover() {
    ref.read(hostRecoveryControllerProvider.notifier).dismissPickerRecover();
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<HostRecoveryState> async = ref.watch(
      hostRecoveryControllerProvider,
    );
    final AsyncValue<StoreConfig> asyncConfig = ref.watch(
      hostRecoveryStoreConfigProvider,
    );
    final HostRecoveryState state = async.value ?? const HostRecoveryState();
    final bool isStoreHost = asyncConfig.value?.isStoreHost ?? false;
    final String ledgerStateText = state.ledgerEmpty == true
        ? '当前店铺数据为空，符合换机恢复条件。'
        : state.ledgerEmpty == false
        ? '当前店铺数据非空，不符合换机恢复条件。'
        : '正在检查当前店铺数据状态…';
    final String? restoreDisabledReason = async.hasError
        ? '无法读取当前店铺数据状态：${async.error}'
        : state.ledgerEmpty == false
        ? '当前店铺数据非空，不符合换机恢复条件：'
              '换机恢复只能在店铺数据为空的新设备上执行。'
        : null;
    final String? exportDisabledReason = asyncConfig.hasError
        ? '无法读取店铺配置：${asyncConfig.error}'
        : asyncConfig.isLoading && !asyncConfig.hasValue
        ? '正在读取店铺配置…'
        : isStoreHost
        ? null
        : '仅主收银机可以导出换机备份；请先在「主收银机角色」页将本机设为主收银机。';
    return Scaffold(
      appBar: AppBar(title: const Text('换机到新设备')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('换机流程', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text(
                    '1. 在原主收银机上导出换机备份文件并保存到U盘或安全位置。\n'
                    '2. 在新主收银机上选择该备份文件恢复。\n'
                    '3. 恢复校验通过后，新主收银机接管店铺身份并开始广播；'
                    '店内收银机在「主收银机角色」页重新发现并连接即可。',
                    style: TextStyle(fontSize: 12),
                  ),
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
                  Text('换机备份', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text(
                    '完整备份本机店铺数据（含所有收银机已同步的记录）并做数据校验。店铺数据是店里所有商品、销售、库存记录的总称；数据校验是核对备份和恢复的数据是否一致。',
                  ),
                  const SizedBox(height: 12),
                  if (state.waitingForSystemPicker ==
                      BackupPickerOperation.export)
                    const _HostRecoveryPickerWaiting(
                      operation: BackupPickerOperation.export,
                    ),
                  if (state.pickerRecover?.operation ==
                      BackupPickerOperation.export)
                    _HostRecoveryPickerRecoverNotice(
                      recover: state.pickerRecover!,
                      onRetry: _retryPickerRecover,
                      onBack: _dismissPickerRecover,
                    ),
                  FilledButton.icon(
                    key: const ValueKey<String>('host-recovery-export'),
                    onPressed: state.busy || !isStoreHost
                        ? null
                        : () async {
                            final String? passphrase =
                                await showBackupPassphraseDialog(
                                  context,
                                  title: '设置备份密码',
                                  message: '换机备份将使用该密码加密，恢复时需要输入同一密码。',
                                  requireConfirmation: true,
                                );
                            if (passphrase == null || passphrase.isEmpty) {
                              return;
                            }
                            await _export(passphrase: passphrase);
                          },
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('导出换机备份'),
                  ),
                  if (exportDisabledReason != null) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(
                      exportDisabledReason,
                      key: const ValueKey<String>(
                        'host-recovery-export-disabled-reason',
                      ),
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  if (state.lastExport != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Text(
                      '${state.lastExport!.eventCount == 0 ? '已备份 0 条记录（新店暂无数据，属正常）' : '已备份 ${state.lastExport!.eventCount} 条记录'}\n'
                      '已保存在本机：${backupFileBaseName(state.lastExport!.filePath)}',
                      key: const ValueKey<String>(
                        'host-recovery-export-result',
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      '备份文件已生成，可分享或另存到系统可见位置',
                      key: ValueKey<String>('host-recovery-share-hint'),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      key: const ValueKey<String>('host-recovery-share'),
                      onPressed: () => ref
                          .read(hostRecoveryControllerProvider.notifier)
                          .share(state.lastExport!.filePath),
                      icon: const Icon(Icons.share_outlined),
                      label: const Text('分享/另存'),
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
                  Text('换机恢复', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text(
                    '换机恢复只能在店铺数据为空的新设备上执行。请在新主收银机（店铺数据为空）上'
                    '选择换机备份文件；审计导出（不可恢复）的文件仅用于审计，'
                    '不能作为换机恢复包。'
                    '恢复过程会先校验文件完整性，再导入记录并逐条核对店铺数据内容。',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    ledgerStateText,
                    key: const ValueKey<String>('host-recovery-ledger-state'),
                  ),
                  if (restoreDisabledReason != null) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      restoreDisabledReason,
                      key: const ValueKey<String>(
                        'host-recovery-restore-disabled-reason',
                      ),
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (state.waitingForSystemPicker ==
                      BackupPickerOperation.import)
                    const _HostRecoveryPickerWaiting(
                      operation: BackupPickerOperation.import,
                    ),
                  if (state.pickerRecover?.operation ==
                      BackupPickerOperation.import)
                    _HostRecoveryPickerRecoverNotice(
                      recover: state.pickerRecover!,
                      onRetry: _retryPickerRecover,
                      onBack: _dismissPickerRecover,
                    ),
                  FilledButton.icon(
                    key: const ValueKey<String>('host-recovery-restore'),
                    onPressed: state.busy || !state.restoreEligible
                        ? null
                        : _restore,
                    icon: const Icon(Icons.settings_backup_restore_outlined),
                    label: const Text('选择备份文件并恢复'),
                  ),
                  if (state.lastReport != null) ...<Widget>[
                    const SizedBox(height: 12),
                    _RecoveryReportCard(report: state.lastReport!),
                  ],
                ],
              ),
            ),
          ),
          if (_errorText != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _errorText!,
                key: const ValueKey<String>('host-recovery-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

class _RecoveryReportCard extends StatelessWidget {
  const _RecoveryReportCard({required this.report});

  final HostRecoveryReport report;

  String _rangeLabel(HostRecoveryReport report) {
    final DateTime? from = report.rangeFrom?.toLocal();
    final DateTime? to = report.rangeTo?.toLocal();
    return '${from ?? '不限'} 至 ${to ?? '不限'}';
  }

  @override
  Widget build(BuildContext context) {
    final String storeIdLabel = report.verification.storeIdVerified
        ? '一致'
        : '不一致';
    final String vectorLabel = report.verification.vectorVerified
        ? '完整'
        : '不完整';
    return Container(
      key: const ValueKey<String>('host-recovery-report'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '恢复报告：${report.storeId}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            report.isFullBackup
                ? '备份类型：换机备份'
                : '备份类型：范围导出（${_rangeLabel(report)}）',
            key: const ValueKey<String>('host-recovery-report-type'),
          ),
          Text('备份记录 ${report.backupEvents} · 恢复后店铺数据 ${report.ledgerEvents}'),
          Text(
            '校验：内容一致 ${report.matchedEvents}/${report.backupEvents} · '
            '店铺 ID $storeIdLabel · 版本向量 $vectorLabel',
          ),
          Text(
            '导入：新增 ${report.importedEvents} · '
            '重复 ${report.importReport.duplicateEvents} · '
            '冲突 ${report.importReport.conflictEvents} · '
            '拒绝 ${report.importReport.rejectedEvents}',
          ),
          const SizedBox(height: 4),
          Text(
            report.becameStoreHost
                ? '本机已切换为主收银机并开始广播，店内收银机可重新发现并连接。'
                : '备份校验通过；请在「主收银机角色」页将本机设为主收银机。',
            style: TextStyle(
              color: report.becameStoreHost
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.error,
            ),
          ),
        ],
      ),
    );
  }
}

class _HostRecoveryPickerWaiting extends StatelessWidget {
  const _HostRecoveryPickerWaiting({required this.operation});

  final BackupPickerOperation operation;

  @override
  Widget build(BuildContext context) {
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
          Expanded(
            child: Text(
              '正在等待系统文件对话框，请在系统窗口中选择或取消。',
              key: ValueKey<String>(switch (operation) {
                BackupPickerOperation.export =>
                  'host-recovery-picker-waiting-export',
                BackupPickerOperation.import =>
                  'host-recovery-picker-waiting-import',
              }),
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _HostRecoveryPickerRecoverNotice extends StatelessWidget {
  const _HostRecoveryPickerRecoverNotice({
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
      key: const ValueKey<String>('host-recovery-picker-recover'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(recover.message, style: const TextStyle(fontSize: 12)),
          Row(
            children: <Widget>[
              TextButton(
                key: const ValueKey<String>('host-recovery-picker-retry'),
                onPressed: onRetry,
                child: const Text('重试'),
              ),
              TextButton(
                key: const ValueKey<String>('host-recovery-picker-back'),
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
