// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import 'application/store_role_controller.dart';

/// 店主机角色与配置页。
///
/// 支持切换店铺拓扑（单机档/同店多机档/店主机档）、将本机设为店主机、
/// 终端发现并连接店主机，以及角色配置的持久化。
class HubRolePage extends ConsumerWidget {
  const HubRolePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<StoreRoleState> asyncState = ref.watch(
      storeRoleControllerProvider,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('主收银机角色')),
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
                Text('店铺配置加载失败：$error', textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(
                  key: const ValueKey<String>('hub-role-retry'),
                  onPressed: () => ref.invalidate(storeRoleControllerProvider),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
        data: (StoreRoleState state) => _HubRoleBody(state: state),
      ),
    );
  }
}

class _HubRoleBody extends ConsumerWidget {
  const _HubRoleBody({required this.state});

  final StoreRoleState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final StoreConfig config = state.config;
    return Column(
      children: <Widget>[
        if (state.busy) const LinearProgressIndicator(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              _StatusCard(config: config),
              const SizedBox(height: 12),
              _TopologyCard(state: state),
              if (config.isHubMode) ...<Widget>[
                const SizedBox(height: 12),
                _RoleCard(state: state),
                if (config.isHubTerminal) ...<Widget>[
                  const SizedBox(height: 12),
                  if (config.hub != null) ...<Widget>[
                    _ConnectedHubCard(hub: config.hub!),
                    const SizedBox(height: 12),
                  ],
                  _DiscoveryCard(state: state),
                ],
                if (config.isStoreHost) ...<Widget>[
                  const SizedBox(height: 12),
                  const _HostBroadcastCard(),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.config});

  final StoreConfig config;

  @override
  Widget build(BuildContext context) {
    final String roleLabel = config.isStoreHost ? '主收银机' : '收银机';
    return Card(
      key: const ValueKey<String>('hub-role-status'),
      child: ListTile(
        leading: Icon(
          config.isStoreHost
              ? Icons.dns_outlined
              : Icons.phone_android_outlined,
        ),
        title: Text('当前角色：$roleLabel'),
        subtitle: Text(
          '多机使用方式：${_topologyLabel(config.topology)}\n'
          '店铺：${config.storeId} · 设备：${_shortDeviceId(config.deviceId)}',
        ),
        isThreeLine: true,
      ),
    );
  }
}

class _TopologyCard extends ConsumerWidget {
  const _TopologyCard({required this.state});

  final StoreRoleState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool multiDeviceAllowed = state.multiDeviceAllowed;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('多机使用方式', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '一台收银机单独用，还是多台收银机一起用。\n'
              '单机档仅本地使用；同店多机档设备两两同步；主收银机档由一台常开设备作为同步中枢。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (!multiDeviceAllowed) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                '当前店铺为 local-store 占位身份，不能使用多机使用方式；请先在设置页“店铺身份”中创建店铺或加入店铺。',
                key: const ValueKey<String>('hub-multi-device-blocked'),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 12),
            SegmentedButton<StoreTopology>(
              key: const ValueKey<String>('hub-topology-selector'),
              segments: <ButtonSegment<StoreTopology>>[
                const ButtonSegment<StoreTopology>(
                  value: StoreTopology.standalone,
                  label: Text('单机档'),
                ),
                ButtonSegment<StoreTopology>(
                  value: StoreTopology.peer,
                  label: const Text('同店多机档'),
                  enabled: multiDeviceAllowed,
                ),
                ButtonSegment<StoreTopology>(
                  value: StoreTopology.hub,
                  label: const Text('主收银机档'),
                  enabled: multiDeviceAllowed,
                ),
              ],
              selected: <StoreTopology>{state.config.topology},
              showSelectedIcon: false,
              onSelectionChanged: state.busy
                  ? null
                  : (Set<StoreTopology> selection) {
                      ref
                          .read(storeRoleControllerProvider.notifier)
                          .setTopology(selection.first);
                    },
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleCard extends ConsumerWidget {
  const _RoleCard({required this.state});

  final StoreRoleState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool multiDeviceAllowed = state.multiDeviceAllowed;
    return Card(
      key: const ValueKey<String>('hub-role-card'),
      child: SwitchListTile(
        key: const ValueKey<String>('hub-store-host-switch'),
        secondary: const Icon(Icons.settings_ethernet_outlined),
        title: const Text('本机作为主收银机'),
        subtitle: Text(
          !multiDeviceAllowed
              ? '当前店铺为 local-store 占位身份，不能启用多机使用方式；请先创建或加入店铺'
              : state.config.isStoreHost
              ? '本机将作为店内同步中枢，向收银机广播主收银机身份。主收银机是店里那台保存全店数据、给其他收银机同步数据的设备。'
              : '关闭时本机作为收银机，只与主收银机同步。收银机是和主收银机连在一起使用的收银设备。',
        ),
        value: state.config.isStoreHost,
        onChanged: state.busy || !multiDeviceAllowed
            ? null
            : (bool value) async {
                final StoreRoleController controller = ref.read(
                  storeRoleControllerProvider.notifier,
                );
                try {
                  if (value) {
                    await controller.becomeStoreHost();
                  } else {
                    await controller.becomeTerminal();
                  }
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(value ? '本机已设为主收银机' : '本机已切换为收银机'),
                      ),
                    );
                  }
                } catch (error) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text('操作失败：$error')));
                  }
                }
              },
      ),
    );
  }
}

class _HostBroadcastCard extends StatelessWidget {
  const _HostBroadcastCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey<String>('hub-host-broadcast'),
      child: ListTile(
        leading: const Icon(Icons.wifi_tethering),
        title: const Text('本机正在广播主收银机身份'),
        subtitle: const Text('店内收银机可在“主收银机角色”页发现并连接本机'),
      ),
    );
  }
}

class _ConnectedHubCard extends ConsumerWidget {
  const _ConnectedHubCard({required this.hub});

  final StoreHubEndpoint hub;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String title = hub.displayName ?? hub.deviceId ?? hub.addresses.first;
    return Card(
      key: const ValueKey<String>('hub-connected'),
      child: ListTile(
        leading: const Icon(Icons.dns_outlined),
        title: Text('已连接主收银机：$title'),
        subtitle: Text(hub.addresses.join('、')),
        trailing: TextButton(
          key: const ValueKey<String>('hub-disconnect'),
          onPressed: () =>
              ref.read(storeRoleControllerProvider.notifier).disconnectHub(),
          child: const Text('断开'),
        ),
      ),
    );
  }
}

class _DiscoveryCard extends ConsumerWidget {
  const _DiscoveryCard({required this.state});

  final StoreRoleState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<DiscoveredPeer> hosts = state.discoveredHosts;
    return Card(
      key: const ValueKey<String>('hub-discovery-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '发现主收银机',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  key: const ValueKey<String>('hub-refresh-discovery'),
                  tooltip: '重新搜索',
                  icon: const Icon(Icons.refresh),
                  onPressed: state.busy
                      ? null
                      : () => ref
                            .read(storeRoleControllerProvider.notifier)
                            .refreshDiscovery(),
                ),
              ],
            ),
            if (hosts.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '暂未发现主收银机，请确认主收银机已开启并处于同一局域网',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else
              for (final DiscoveredPeer host in hosts)
                ListTile(
                  key: ValueKey<String>('hub-host-${host.deviceId}'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.dns_outlined),
                  title: Text(host.displayName),
                  subtitle: Text(
                    host.addresses.isEmpty ? '未广播地址' : host.addresses.join('、'),
                  ),
                  trailing: FilledButton(
                    key: ValueKey<String>('hub-connect-${host.deviceId}'),
                    onPressed: state.busy || host.addresses.isEmpty
                        ? null
                        : () async {
                            try {
                              await ref
                                  .read(storeRoleControllerProvider.notifier)
                                  .connectToStoreHost(host);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      '已连接主收银机：${host.displayName}',
                                    ),
                                  ),
                                );
                              }
                            } catch (error) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('连接失败：$error')),
                                );
                              }
                            }
                          },
                    child: const Text('连接'),
                  ),
                ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey<String>('hub-manual-add'),
              icon: const Icon(Icons.keyboard_outlined),
              label: const Text('手动添加地址'),
              onPressed: state.busy
                  ? null
                  : () => showDialog<void>(
                      context: context,
                      builder: (BuildContext context) =>
                          const _ManualHubDialog(),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ManualHubDialog extends ConsumerStatefulWidget {
  const _ManualHubDialog();

  @override
  ConsumerState<_ManualHubDialog> createState() => _ManualHubDialogState();
}

class _ManualHubDialogState extends ConsumerState<_ManualHubDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final String raw = _controller.text.trim();
    if (raw.isEmpty) {
      setState(() => _errorText = '地址不能为空');
      return;
    }
    setState(() {
      _busy = true;
      _errorText = null;
    });
    try {
      final StoreHubEndpoint endpoint = await ref
          .read(storeRoleControllerProvider.notifier)
          .connectToManualAddress(raw);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已连接主收银机：${endpoint.addresses.first}')),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _errorText = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('手动添加主收银机地址'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const ValueKey<String>('hub-manual-address'),
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '主收银机地址',
              hintText: '192.168.1.20:8765',
              errorText: _errorText,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('hub-manual-submit'),
          onPressed: _busy ? null : _submit,
          child: const Text('连接'),
        ),
      ],
    );
  }
}

String _topologyLabel(StoreTopology topology) {
  return switch (topology) {
    StoreTopology.standalone => '单机档',
    StoreTopology.peer => '同店多机档',
    StoreTopology.hub => '主收银机档',
    StoreTopology.cloudRelay => '云中继档（预留）',
  };
}

String _shortDeviceId(String deviceId) =>
    deviceId.length <= 8 ? deviceId : deviceId.substring(0, 8);
