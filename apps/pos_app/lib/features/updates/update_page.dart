import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_info.dart';
import 'application/update_backup_guard.dart';
import 'application/update_busy_gate.dart';
import 'application/update_controller.dart';
import 'application/update_download_controller.dart';
import 'application/update_install_controller.dart';
import 'application/update_service.dart';
import 'domain/release_info.dart';
import 'domain/update_channel.dart';

bool _looksLikeSignatureConflict(String? message) {
  if (message == null) {
    return false;
  }
  return message.contains('signature_conflict') ||
      message.contains('INSTALL_FAILED_UPDATE_INCOMPATIBLE') ||
      message.contains('当前安装包与设备签名不一致') ||
      message.contains('签名证书指纹不一致') ||
      message.toLowerCase().contains('signatures do not match');
}

/// 应用更新页：切换 edge/stable 渠道、检查并安装 Windows 更新。
class UpdatePage extends ConsumerWidget {
  const UpdatePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<UpdateViewState> asyncState = ref.watch(
      updateControllerProvider,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('应用更新')),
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
                Text('更新信息加载失败：$error', textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(
                  key: const ValueKey<String>('update-retry'),
                  onPressed: () => ref.invalidate(updateControllerProvider),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
        data: (UpdateViewState state) => _UpdateBody(state: state),
      ),
    );
  }
}

class _UpdateBody extends ConsumerStatefulWidget {
  const _UpdateBody({required this.state});

  final UpdateViewState state;

  @override
  ConsumerState<_UpdateBody> createState() => _UpdateBodyState();
}

class _UpdateBodyState extends ConsumerState<_UpdateBody>
    with WidgetsBindingObserver {
  int _lastNoticeSeq = 0;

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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        ref.read(updateFeatureIsAndroidProvider)) {
      unawaited(
        ref.read(updateInstallerControllerProvider.notifier).onAppResumed(),
      );
    }
  }

  Future<void> _backupForSignatureConflict() async {
    try {
      final UpdateBackupResult result = await ref
          .read(updateBackupGuardProvider)
          .ensureBackup();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          key: const ValueKey<String>(
            'update-signature-conflict-backup-result',
          ),
          content: Text('备份完成：${result.filePath}'),
        ),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          key: const ValueKey<String>(
            'update-signature-conflict-backup-result',
          ),
          content: Text('备份失败：$error'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final UpdateViewState state = widget.state;
    final UpdateController controller = ref.read(
      updateControllerProvider.notifier,
    );
    final UpdateCheckResult? result = state.result;
    final bool isAndroid = ref.watch(updateFeatureIsAndroidProvider);
    final UpdateDownloadState download = isAndroid
        ? ref.watch(updateDownloadControllerProvider)
        : const UpdateDownloadState();
    final UpdateInstallState installState = isAndroid
        ? (ref.watch(updateInstallerControllerProvider).value ??
              const UpdateInstallState())
        : const UpdateInstallState();
    if (isAndroid) {
      ref.listen<AsyncValue<UpdateInstallState>>(
        updateInstallerControllerProvider,
        (
          AsyncValue<UpdateInstallState>? previous,
          AsyncValue<UpdateInstallState> next,
        ) {
          final UpdateInstallNotice? notice = next.value?.notice;
          if (notice != null && notice.seq != _lastNoticeSeq) {
            _lastNoticeSeq = notice.seq;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                key: const ValueKey<String>('update-install-result'),
                content: Text(notice.text),
              ),
            );
          }
        },
      );
    }
    final Map<String, dynamic>? lastInstallResult =
        installState.lastInstallResult ?? state.settings.lastInstallResult;
    final bool signatureConflict =
        installState.signatureConflict ||
        lastInstallResult?['signatureConflict'] == true ||
        _looksLikeSignatureConflict(download.errorMessage) ||
        _looksLikeSignatureConflict(state.message) ||
        _looksLikeSignatureConflict(installState.message);
    return Column(
      children: <Widget>[
        if (state.busy)
          LinearProgressIndicator(
            key: const ValueKey<String>('update-progress'),
            value: state.progress,
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              if (lastInstallResult != null) ...<Widget>[
                _LastInstallResultCard(result: lastInstallResult),
                const SizedBox(height: 12),
              ],
              if (isAndroid && signatureConflict) ...<Widget>[
                _UpdateSignatureConflictHint(
                  onBackup: () => unawaited(_backupForSignatureConflict()),
                ),
                const SizedBox(height: 12),
              ],
              _VersionCard(
                state: state,
                currentVersion: ref.watch(updateServiceProvider).currentVersion,
              ),
              const SizedBox(height: 12),
              _ChannelCard(state: state, controller: controller),
              const SizedBox(height: 12),
              if (isAndroid) ...<Widget>[
                const _AndroidBoundaryNotice(),
                const SizedBox(height: 12),
              ],
              Card(
                key: const ValueKey<String>('update-check-card'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '检查更新',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      if (result == null)
                        const Text('选择渠道后点击下方按钮检查最新版本。')
                      else
                        _CheckResultView(state: state, controller: controller),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        key: const ValueKey<String>('update-check-button'),
                        onPressed: state.busy
                            ? null
                            : () => controller.refresh(),
                        icon: const Icon(Icons.refresh),
                        label: const Text('检查更新'),
                      ),
                    ],
                  ),
                ),
              ),
              if (isAndroid && installState.guideVisible) ...<Widget>[
                const SizedBox(height: 12),
                _UpdatePermissionGuide(
                  onOpenSettings: () {
                    unawaited(
                      ref
                          .read(updateInstallerControllerProvider.notifier)
                          .openPermissionSettings(),
                    );
                  },
                ),
              ],
              if (isAndroid &&
                  download.status != UpdateDownloadStatus.idle) ...<Widget>[
                const SizedBox(height: 12),
                _AndroidDownloadCard(download: download),
              ],
              if (state.message != null ||
                  installState.message != null) ...<Widget>[
                const SizedBox(height: 12),
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      state.message ?? installState.message!,
                      key: const ValueKey<String>('update-message'),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _LastInstallResultCard extends StatelessWidget {
  const _LastInstallResultCard({required this.result});

  final Map<String, dynamic> result;

  String get _text {
    final String status = result['status'] as String? ?? '';
    final String message = result['message'] as String? ?? '';
    switch (status) {
      case 'success':
        return '最近一次安装结果：安装成功';
      case 'failure':
        return '最近一次安装结果：安装失败：${message.isEmpty ? '未知原因' : message}';
      case 'canceled':
        return '最近一次安装结果：已取消安装';
      default:
        return '最近一次安装结果：$status';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey<String>('update-last-install-result'),
      child: Padding(padding: const EdgeInsets.all(16), child: Text(_text)),
    );
  }
}

class _UpdateSignatureConflictHint extends StatelessWidget {
  const _UpdateSignatureConflictHint({required this.onBackup});

  final VoidCallback onBackup;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey<String>('update-signature-conflict-hint'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '签名不一致的旧 debug 包：请备份后卸载重装，不支持直接覆盖安装',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            TextButton(
              key: const ValueKey<String>('update-signature-conflict-backup'),
              onPressed: onBackup,
              child: const Text('立即备份'),
            ),
          ],
        ),
      ),
    );
  }
}

class _UpdatePermissionGuide extends StatelessWidget {
  const _UpdatePermissionGuide({required this.onOpenSettings});

  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey<String>('update-permission-guide'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('允许安装未知应用', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text('首次安装需要「允许安装未知应用」授权：Android 系统会弹一次安装确认，普通应用无法完全静默安装。'),
            const SizedBox(height: 8),
            TextButton(
              key: const ValueKey<String>('update-permission-open-settings'),
              onPressed: onOpenSettings,
              child: const Text('去授权'),
            ),
          ],
        ),
      ),
    );
  }
}

class _AndroidBoundaryNotice extends StatelessWidget {
  const _AndroidBoundaryNotice();

  @override
  Widget build(BuildContext context) {
    return const Card(
      key: ValueKey<String>('update-platform-boundary'),
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Text(
          '平台说明：Android 系统会弹一次安装确认，普通应用无法完全静默安装。本应用不提供 Device Owner 等企业托管方案。',
          key: ValueKey<String>('update-boundary-copy'),
        ),
      ),
    );
  }
}

class _VersionCard extends StatelessWidget {
  const _VersionCard({required this.state, required this.currentVersion});

  final UpdateViewState state;
  final String currentVersion;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey<String>('update-version-card'),
      child: ListTile(
        leading: const Icon(Icons.info_outline),
        title: const Text('当前版本'),
        subtitle: Text(
          '${AppInfo.name} $currentVersion\n'
          '更新渠道：${state.settings.channel.label}',
        ),
        isThreeLine: true,
      ),
    );
  }
}

class _ChannelCard extends StatelessWidget {
  const _ChannelCard({required this.state, required this.controller});

  final UpdateViewState state;
  final UpdateController controller;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey<String>('update-channel-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('更新渠道', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              state.settings.channel.description,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            SegmentedButton<UpdateChannel>(
              key: const ValueKey<String>('update-channel-selector'),
              segments: <ButtonSegment<UpdateChannel>>[
                for (final UpdateChannel channel in UpdateChannel.values)
                  ButtonSegment<UpdateChannel>(
                    value: channel,
                    label: Text(channel.label),
                  ),
              ],
              selected: <UpdateChannel>{state.settings.channel},
              onSelectionChanged: state.busy
                  ? null
                  : (Set<UpdateChannel> selection) {
                      if (selection.isNotEmpty) {
                        controller.setChannel(selection.first);
                      }
                    },
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckResultView extends StatelessWidget {
  const _CheckResultView({required this.state, required this.controller});

  final UpdateViewState state;
  final UpdateController controller;

  @override
  Widget build(BuildContext context) {
    final UpdateCheckResult result = state.result!;
    final ReleaseInfo? latest = result.latest;
    if (latest == null) {
      return Text('未找到 ${result.channel.label} 渠道的发布版本。');
    }
    final String releasedAt =
        '${latest.publishedAt.toLocal().year}-'
        '${latest.publishedAt.toLocal().month.toString().padLeft(2, '0')}-'
        '${latest.publishedAt.toLocal().day.toString().padLeft(2, '0')}';
    if (!result.updateAvailable) {
      return Text(
        '已是最新版本（${latest.tagName}，发布于 $releasedAt）。',
        key: const ValueKey<String>('update-latest'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '发现新版本：${latest.tagName}',
          key: const ValueKey<String>('update-available'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        Text('发布于 $releasedAt'),
        if (latest.body.trim().isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            child: SingleChildScrollView(
              child: Text(
                latest.body.trim(),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey<String>('update-install-button'),
          onPressed: state.busy ? null : () => controller.installLatest(),
          icon: const Icon(Icons.system_update_alt),
          label: const Text('下载并安装'),
        ),
      ],
    );
  }
}

class _AndroidDownloadCard extends StatelessWidget {
  const _AndroidDownloadCard({required this.download});

  final UpdateDownloadState download;

  @override
  Widget build(BuildContext context) {
    final String title;
    switch (download.status) {
      case UpdateDownloadStatus.downloading:
        title =
            '正在下载 ${download.assetName ?? '安装包'} '
            '${(download.progress * 100).round()}%';
      case UpdateDownloadStatus.verifying:
        title = '正在校验安装包（SHA-256）';
      case UpdateDownloadStatus.ready:
        title = '安装包已就绪：SHA-256 与签名证书指纹校验通过';
      case UpdateDownloadStatus.failed:
        title = '下载/校验失败：${download.errorMessage ?? '未知错误'}';
      case UpdateDownloadStatus.idle:
        title = '';
    }
    return Card(
      key: const ValueKey<String>('update-android-download-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              title,
              key: const ValueKey<String>('update-android-download-status'),
            ),
            if (download.status == UpdateDownloadStatus.downloading ||
                download.status == UpdateDownloadStatus.verifying)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(
                  key: const ValueKey<String>(
                    'update-android-download-progress',
                  ),
                  value: download.progress,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
