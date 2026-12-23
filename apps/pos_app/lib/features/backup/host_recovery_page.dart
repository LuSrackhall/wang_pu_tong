// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import 'application/host_recovery_controller.dart';
import 'backup_passphrase_dialog.dart';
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

  Future<void> _export({String? passphrase}) async {
    setState(() => _errorText = null);
    try {
      await ref
          .read(hostRecoveryControllerProvider.notifier)
          .exportHostBackup(passphrase: passphrase);
    } catch (error) {
      if (mounted) {
        final String text = error.toString();
        setState(
          () => _errorText = text.contains('已取消等待系统文件对话框')
              ? '已取消等待系统文件对话框'
              : text.contains('对话框等待超时')
              ? '系统文件对话框等待超时，请在系统窗口中取消后重试'
              : '备份导出失败：$error',
        );
      }
    }
  }

  Future<void> _restore() async {
    setState(() => _errorText = null);
    try {
      await ref.read(hostRecoveryControllerProvider.notifier).restoreFromFile();
    } on HostRecoveryException catch (error) {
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
              .read(hostRecoveryControllerProvider.notifier)
              .restoreFromFile(passphrase: passphrase);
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
      if (mounted) {
        final String text = error.toString();
        setState(
          () => _errorText = text.contains('已取消等待系统文件对话框')
              ? '已取消等待系统文件对话框'
              : text.contains('对话框等待超时')
              ? '系统文件对话框等待超时，请在系统窗口中取消后重试'
              : '换机恢复失败：$error',
        );
      }
    }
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
        ? '当前账本为空，符合换机恢复条件。'
        : state.ledgerEmpty == false
        ? '当前账本非空，不符合换机恢复条件。'
        : '正在检查当前账本状态…';
    final String? restoreDisabledReason = async.hasError
        ? '无法读取当前账本状态：${async.error}'
        : state.ledgerEmpty == false
        ? '当前账本非空，不符合换机恢复条件：'
              '换机恢复只能在空账本的新设备上执行。'
        : null;
    final String? exportDisabledReason = asyncConfig.hasError
        ? '无法读取店铺配置：${asyncConfig.error}'
        : asyncConfig.isLoading && !asyncConfig.hasValue
        ? '正在读取店铺配置…'
        : isStoreHost
        ? null
        : '仅店主机可以导出换机备份；请先在「店主机角色」页将本机设为店主机。';
    return Scaffold(
      appBar: AppBar(title: const Text('店主机备份与换机恢复')),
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
                    '1. 在原店主机上导出全量备份文件并保存到U盘或安全位置。\n'
                    '2. 在新店主机上选择该备份文件恢复。\n'
                    '3. 恢复校验通过后，新店主机接管店铺身份并开始广播；'
                    '店内终端在「店主机角色」页重新发现并连接即可。',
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
                  Text('店主机备份', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text('全量导出本机账本（含所有终端已同步事件）与校验信息。'),
                  const SizedBox(height: 12),
                  if (state.waitingForSystemPicker)
                    Padding(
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
                              key: ValueKey<String>(
                                'host-recovery-picker-waiting',
                              ),
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                          TextButton(
                            key: const ValueKey<String>(
                              'host-recovery-picker-cancel',
                            ),
                            onPressed: () => ref
                                .read(hostRecoveryControllerProvider.notifier)
                                .cancelWaitingForPicker(),
                            child: const Text('取消等待'),
                          ),
                        ],
                      ),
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
                                  message: '店主机全量备份将使用该密码加密，恢复时需要输入同一密码。',
                                );
                            if (passphrase == null || passphrase.isEmpty) {
                              return;
                            }
                            await _export(passphrase: passphrase);
                          },
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('导出店主机全量备份'),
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
                      '已导出 ${state.lastExport!.eventCount} 条事件\n'
                      '文件：${state.lastExport!.filePath}',
                      key: const ValueKey<String>(
                        'host-recovery-export-result',
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const ValueKey<String>('host-recovery-share'),
                      onPressed: () => ref
                          .read(hostRecoveryControllerProvider.notifier)
                          .share(state.lastExport!.filePath),
                      icon: const Icon(Icons.share_outlined),
                      label: const Text('分享备份文件'),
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
                    '换机恢复只能在空账本的新设备上执行。请在新店主机（空账本）上'
                    '选择全量备份文件；按时间范围导出的文件仅用于审计，'
                    '不能作为换机恢复包。'
                    '恢复过程会先校验文件完整性，再导入事件并逐条核对账本内容。',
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
                ? '备份类型：全量备份'
                : '备份类型：范围导出（${_rangeLabel(report)}）',
            key: const ValueKey<String>('host-recovery-report-type'),
          ),
          Text('备份事件 ${report.backupEvents} · 恢复后账本 ${report.ledgerEvents}'),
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
                ? '本机已切换为店主机并开始广播，店内终端可重新发现并连接。'
                : '备份校验通过；请在「店主机角色」页将本机设为店主机。',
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
