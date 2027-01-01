// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_info.dart';
import 'application/update_controller.dart';
import 'application/update_download_controller.dart';
import 'application/update_busy_gate.dart';
import 'application/update_download_controller.dart';
import 'application/update_service.dart';
import 'domain/release_info.dart';
import 'domain/update_channel.dart';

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
        data: (UpdateViewState state) => _UpdateBody(state: state),      ),
    );
  }
}

class _UpdateBody extends ConsumerWidget {
  const _UpdateBody({required this.state});

  final UpdateViewState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final UpdateController controller = ref.read(
      updateControllerProvider.notifier,
    );
    final UpdateCheckResult? result = state.result;
    final bool isAndroid = ref.watch(updateFeatureIsAndroidProvider);
    final UpdateDownloadState download = isAndroid
        ? ref.watch(updateDownloadControllerProvider)
        : const UpdateDownloadState();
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
              _VersionCard(
                state: state,
                currentVersion: ref.watch(updateServiceProvider).currentVersion,
              ),
              const SizedBox(height: 12),
              _ChannelCard(state: state, controller: controller),
              const SizedBox(height: 12),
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
              if (isAndroid && download.status != UpdateDownloadStatus.idle) ...<Widget>[
                const SizedBox(height: 12),
                _AndroidDownloadCard(download: download),
              ],
              if (state.message != null) ...<Widget>[
                const SizedBox(height: 12),
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      state.message!,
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
        title = '正在下载 ${download.assetName ?? '安装包'} '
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
