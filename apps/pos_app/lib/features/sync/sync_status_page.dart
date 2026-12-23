// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/services/sync/sync_service.dart';

import 'application/sync_status_controller.dart';

/// 同步状态页：按设备独立展示链路状态、最后同步时间与数据新鲜度。
class SyncStatusPage extends ConsumerWidget {
  const SyncStatusPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<SyncStatusState> asyncState = ref.watch(
      syncStatusControllerProvider,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('同步状态'),
        actions: <Widget>[
          IconButton(
            key: const ValueKey<String>('sync-all'),
            tooltip: '同步全部设备',
            onPressed: (asyncState.value?.peers.isNotEmpty ?? false)
                ? () => _syncAll(context, ref)
                : null,
            icon: const Icon(Icons.sync),
          ),
        ],
      ),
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
                Text('同步状态加载失败：$error', textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(
                  key: const ValueKey<String>('sync-retry'),
                  onPressed: () => ref.invalidate(syncStatusControllerProvider),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
        data: (SyncStatusState state) => _SyncStatusBody(state: state),
      ),
    );
  }

  Future<void> _syncAll(BuildContext context, WidgetRef ref) async {
    final SyncAllSummary summary = await ref
        .read(syncStatusControllerProvider.notifier)
        .syncAll();
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '同步结束：成功 ${summary.success} 台 / '
          '不完整 ${summary.incomplete} 台 / 失败 ${summary.failed} 台',
        ),
      ),
    );
  }
}

class _SyncStatusBody extends ConsumerWidget {
  const _SyncStatusBody({required this.state});

  final SyncStatusState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        const Card(
          key: ValueKey<String>('sync-local-state'),
          child: ListTile(
            leading: Icon(Icons.offline_bolt_outlined),
            title: Text('本机：可用（离线优先）'),
            subtitle: Text(
              '断网也能正常收银，所有事件先写入本机店铺数据，不会丢失。'
              '网络恢复后，同店多机档后台会自动重试同步，'
              '也可在本页点「同步全部设备」手动确认。',
            ),
            isThreeLine: true,
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.sync),
            title: const Text('多机同步'),
            subtitle: Text(
              '每台对端独立显示链路状态与数据新鲜度，不显示全局在线状态。'
              '最近 ${_formatDuration(state.freshFor)} 内成功同步视为数据新鲜。',
            ),
            isThreeLine: true,
          ),
        ),
        if (state.peers.isEmpty)
          const _EmptyState()
        else
          for (final SyncPeerView peer in state.peers)
            _PeerStatusCard(peer: peer, now: state.now),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: <Widget>[
            const Icon(Icons.devices_other_outlined, size: 40),
            const SizedBox(height: 8),
            const Text('尚未配对设备'),
            const Text('请先在“设备配对”中添加同店设备，再查看同步状态。'),
            const SizedBox(height: 4),
            const Text('本地店铺数据已保存全部收银事件，断网也能正常使用；配对设备后可回到本页手动同步。'),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey<String>('sync-goto-pairing'),
              icon: const Icon(Icons.qr_code_2_outlined),
              label: const Text('前往设备配对'),
              onPressed: () => context.push('/settings/pairing'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PeerStatusCard extends ConsumerWidget {
  const _PeerStatusCard({required this.peer, required this.now});

  final SyncPeerView peer;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final bool isSyncing = ref.watch(
      syncStatusControllerProvider.select(
        (AsyncValue<SyncStatusState> value) =>
            value.value?.isSyncing(peer.device.deviceId) ?? false,
      ),
    );
    return Card(
      key: ValueKey<String>('sync-peer-${peer.device.deviceId}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                CircleAvatar(
                  backgroundColor: theme.colorScheme.secondaryContainer,
                  child: Icon(
                    Icons.phone_iphone,
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        peer.device.displayName,
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        '设备 ID：${_shortDeviceId(peer.device.deviceId)}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                _StateChip(
                  key: ValueKey<String>('sync-state-${peer.device.deviceId}'),
                  state: peer.linkState,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '最后同步：${formatSyncAge(peer.sinceLastSuccess)}',
              key: ValueKey<String>(
                'sync-last-success-${peer.device.deviceId}',
              ),
            ),
            if (peer.lastAttemptAt != null) ...<Widget>[
              const SizedBox(height: 2),
              Text(
                '最近尝试：${formatSyncAge(now.difference(peer.lastAttemptAt!))}',
                key: ValueKey<String>(
                  'sync-last-attempt-${peer.device.deviceId}',
                ),
              ),
            ],
            const SizedBox(height: 2),
            Text(
              '数据新鲜度：${syncFreshnessLabel(peer)}',
              key: ValueKey<String>('sync-freshness-${peer.device.deviceId}'),
            ),
            if (peer.consecutiveFailures > 0) ...<Widget>[
              const SizedBox(height: 2),
              Text('连续失败：${peer.consecutiveFailures} 次'),
            ],
            if (peer.lastError != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                '最近错误：${peer.lastError}',
                key: ValueKey<String>('sync-error-${peer.device.deviceId}'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            if (peer.missingPeerEvents > 0) ...<Widget>[
              const SizedBox(height: 2),
              Text(
                '缺口事件：${peer.missingPeerEvents} 条',
                key: ValueKey<String>('sync-gaps-${peer.device.deviceId}'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            if (peer.syncGaps.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                '同步差异清单：',
                key: ValueKey<String>('sync-gap-list-${peer.device.deviceId}'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
              for (final SyncSeqGap gap in peer.syncGaps)
                Text(
                  'seq ${gap.startSeq}–${gap.endSeq}（${gap.length} 条）',
                  key: ValueKey<String>(
                    'sync-gap-${peer.device.deviceId}-'
                    '${gap.startSeq}-${gap.endSeq}',
                  ),
                ),
            ],
            if (peer.rejected.isNotEmpty) ...<Widget>[
              const SizedBox(height: 2),
              Text(
                '拒绝事件：${peer.rejected.length} 条 · '
                '${peer.rejected.first.code}: ${peer.rejected.first.message}',
                key: ValueKey<String>('sync-rejected-${peer.device.deviceId}'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                key: ValueKey<String>('sync-now-${peer.device.deviceId}'),
                onPressed: isSyncing
                    ? null
                    : () => _syncPeer(context, ref, peer.device.deviceId),
                icon: isSyncing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync),
                label: Text(isSyncing ? '同步中…' : '立即同步'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _syncPeer(
    BuildContext context,
    WidgetRef ref,
    String deviceId,
  ) async {
    final SyncResult? result = await ref
        .read(syncStatusControllerProvider.notifier)
        .syncPeer(deviceId);
    if (!context.mounted) {
      return;
    }
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    if (result == null) {
      messenger.showSnackBar(const SnackBar(content: Text('同步未完成，请查看设备状态')));
    } else {
      messenger.showSnackBar(
        SnackBar(
          content: Text('同步完成：接收 ${result.received} 条，发送 ${result.sent} 条'),
        ),
      );
    }
  }
}

class _StateChip extends StatelessWidget {
  const _StateChip({super.key, required this.state});

  final SyncLinkState state;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color color = switch (state) {
      SyncLinkState.fresh => const Color(0xFF2E7D32),
      SyncLinkState.stale => const Color(0xFFEF6C00),
      SyncLinkState.unreachable => theme.colorScheme.error,
      SyncLinkState.unknown => theme.colorScheme.outline,
    };
    return Chip(
      label: Text(syncLinkStateLabel(state)),
      labelStyle: TextStyle(color: color, fontWeight: FontWeight.w600),
      backgroundColor: color.withValues(alpha: 0.10),
      side: BorderSide(color: color.withValues(alpha: 0.35)),
      visualDensity: VisualDensity.compact,
    );
  }
}

/// 链路状态中文标签。
String syncLinkStateLabel(SyncLinkState state) {
  return switch (state) {
    SyncLinkState.fresh => '数据新鲜',
    SyncLinkState.stale => '数据已过期',
    SyncLinkState.unreachable => '连接失败',
    SyncLinkState.unknown => '未同步',
  };
}

/// 数据新鲜度描述。
String syncFreshnessLabel(SyncPeerView peer) {
  final String age = formatSyncAge(peer.sinceLastSuccess);
  return switch (peer.linkState) {
    SyncLinkState.fresh => '数据新鲜（$age完成同步）',
    SyncLinkState.stale => '数据已过期（上次成功：$age）',
    SyncLinkState.unreachable =>
      peer.lastSuccessAt == null ? '无数据（从未成功同步）' : '数据停留在上次成功时（$age）',
    SyncLinkState.unknown => '尚未同步',
  };
}

/// 把时长格式化为「刚刚 / N 分钟前 / N 小时前 / N 天前」。
String formatSyncAge(Duration? age) {
  if (age == null) {
    return '从未同步';
  }
  if (age.isNegative || age.inSeconds < 60) {
    return '刚刚';
  }
  if (age.inMinutes < 60) {
    return '${age.inMinutes} 分钟前';
  }
  if (age.inHours < 24) {
    return '${age.inHours} 小时前';
  }
  return '${age.inDays} 天前';
}

String _shortDeviceId(String deviceId) {
  if (deviceId.length <= 12) {
    return deviceId;
  }
  return '${deviceId.substring(0, 8)}…${deviceId.substring(deviceId.length - 4)}';
}

String _formatDuration(Duration duration) {
  if (duration.inSeconds < 60) {
    return '${duration.inSeconds} 秒';
  }
  if (duration.inMinutes < 60) {
    return '${duration.inMinutes} 分钟';
  }
  if (duration.inHours < 24) {
    return '${duration.inHours} 小时';
  }
  return '${duration.inDays} 天';
}
