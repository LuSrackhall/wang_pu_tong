// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'application/pairing_controller.dart';

/// 设备配对页：本机身份、配对二维码、已配对设备与局域网发现。
class PairingPage extends ConsumerWidget {
  const PairingPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<PairingState> asyncState = ref.watch(
      pairingControllerProvider,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('设备配对'),
        actions: <Widget>[
          IconButton(
            key: const ValueKey<String>('pairing-refresh-invite'),
            tooltip: '刷新配对码',
            onPressed: () =>
                ref.read(pairingControllerProvider.notifier).refreshInvite(),
            icon: const Icon(Icons.refresh),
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
                Text('配对信息加载失败：$error', textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(
                  key: const ValueKey<String>('pairing-retry'),
                  onPressed: () => ref.invalidate(pairingControllerProvider),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
        data: (PairingState state) => _PairingBody(state: state),
      ),
    );
  }
}

class _PairingBody extends ConsumerWidget {
  const _PairingBody({required this.state});

  final PairingState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _IdentityCard(state: state),
        const SizedBox(height: 12),
        _InviteCard(state: state),
        const SizedBox(height: 12),
        _ActionsRow(state: state),
        const SizedBox(height: 12),
        _PairedDevicesCard(state: state),
        const SizedBox(height: 12),
        _DiscoveryCard(state: state),
      ],
    );
  }
}

class _IdentityCard extends ConsumerWidget {
  const _IdentityCard({required this.state});

  final PairingState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      key: const ValueKey<String>('pairing-identity'),
      child: ListTile(
        leading: const Icon(Icons.phone_android_outlined),
        title: Text(state.identity.displayName),
        subtitle: Text(
          '设备 ID：${state.identity.shortDeviceId}\n'
          '店铺：${state.invite.storeId}',
        ),
        isThreeLine: true,
        trailing: IconButton(
          key: const ValueKey<String>('pairing-rename'),
          tooltip: '修改设备名称',
          icon: const Icon(Icons.edit_outlined),
          onPressed: () async {
            final String? name = await showDialog<String>(
              context: context,
              builder: (BuildContext context) =>
                  _RenameDeviceDialog(initialName: state.identity.displayName),
            );
            if (name == null || !context.mounted) {
              return;
            }
            try {
              await ref
                  .read(pairingControllerProvider.notifier)
                  .renameDevice(name);
            } catch (error) {
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('修改失败：$error')));
              }
            }
          },
        ),
      ),
    );
  }
}

class _InviteCard extends ConsumerWidget {
  const _InviteCard({required this.state});

  final PairingState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String encoded = state.invite.encode();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: <Widget>[
            Text('我的配对二维码', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '让对方使用“扫码配对”扫描此二维码',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: QrImageView(
                key: const ValueKey<String>('pairing-qr'),
                data: encoded,
                version: QrVersions.auto,
                size: 200,
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '有效期至 ${_formatDateTime(state.invite.expiresAt)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            TextButton.icon(
              key: const ValueKey<String>('pairing-copy-code'),
              icon: const Icon(Icons.copy_outlined),
              label: const Text('复制配对码'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: encoded));
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('配对码已复制')));
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionsRow extends StatelessWidget {
  const _ActionsRow({required this.state});

  final PairingState state;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: FilledButton.icon(
            key: const ValueKey<String>('pairing-scan'),
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('扫码配对'),
            onPressed: () => context.push('/settings/pairing/scan'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            key: const ValueKey<String>('pairing-enter-code'),
            icon: const Icon(Icons.keyboard_outlined),
            label: const Text('输入配对码'),
            onPressed: () async {
              final PairedDevice? device = await showDialog<PairedDevice>(
                context: context,
                builder: (BuildContext context) => const _PairCodeDialog(),
              );
              if (device != null && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已与 ${device.displayName} 配对')),
                );
              }
            },
          ),
        ),
      ],
    );
  }
}

class _PairedDevicesCard extends ConsumerWidget {
  const _PairedDevicesCard({required this.state});

  final PairingState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      child: Column(
        children: <Widget>[
          ListTile(
            leading: const Icon(Icons.devices_outlined),
            title: const Text('已配对设备'),
            subtitle: Text('共 ${state.pairedDevices.length} 台'),
          ),
          if (state.pairedDevices.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Text('尚未配对任何设备'),
            )
          else
            for (final PairedDevice device in state.pairedDevices) ...<Widget>[
              const Divider(height: 1),
              ListTile(
                key: ValueKey<String>('pairing-device-${device.deviceId}'),
                leading: const Icon(Icons.phone_iphone),
                title: Text(device.displayName),
                subtitle: Text(_deviceSubtitle(device, state)),
                isThreeLine: true,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    IconButton(
                      key: ValueKey<String>(
                        'pairing-address-${device.deviceId}',
                      ),
                      tooltip: '手动 IP',
                      icon: const Icon(Icons.lan_outlined),
                      onPressed: () async {
                        final String? address = await showDialog<String>(
                          context: context,
                          builder: (BuildContext context) =>
                              const _ManualAddressDialog(),
                        );
                        if (address == null || !context.mounted) {
                          return;
                        }
                        try {
                          await ref
                              .read(pairingControllerProvider.notifier)
                              .setManualAddress(device.deviceId, address);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已保存手动地址')),
                            );
                          }
                        } catch (error) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('地址无效：$error')),
                            );
                          }
                        }
                      },
                    ),
                    IconButton(
                      key: ValueKey<String>(
                        'pairing-unpair-${device.deviceId}',
                      ),
                      tooltip: '解除配对',
                      icon: const Icon(Icons.link_off),
                      onPressed: () async {
                        final bool confirmed =
                            await showDialog<bool>(
                              context: context,
                              builder: (BuildContext context) =>
                                  _UnpairDialog(deviceName: device.displayName),
                            ) ??
                            false;
                        if (confirmed) {
                          await ref
                              .read(pairingControllerProvider.notifier)
                              .unpair(device.deviceId);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }
}

class _DiscoveryCard extends StatelessWidget {
  const _DiscoveryCard({required this.state});

  final PairingState state;

  @override
  Widget build(BuildContext context) {
    final Set<String> pairedIds = <String>{
      for (final PairedDevice device in state.pairedDevices) device.deviceId,
    };
    return Card(
      child: Column(
        children: <Widget>[
          ListTile(
            leading: const Icon(Icons.wifi_tethering),
            title: const Text('局域网发现'),
            subtitle: const Text('同一店铺的设备会自动出现在这里'),
          ),
          if (state.discoveredPeers.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Text('暂未发现其他设备，请确认两台设备在同一局域网'),
            )
          else
            for (final DiscoveredPeer peer
                in state.discoveredPeers) ...<Widget>[
              const Divider(height: 1),
              ListTile(
                key: ValueKey<String>('pairing-discovered-${peer.deviceId}'),
                leading: const Icon(Icons.sensors),
                title: Text(peer.displayName),
                subtitle: Text(
                  '设备 ID：${_shortId(peer.deviceId)} · '
                  '${_sourceLabel(peer.source)} · '
                  '${_formatDateTime(peer.lastSeenAt)}',
                ),
                trailing: Chip(
                  label: Text(
                    pairedIds.contains(peer.deviceId) ? '已配对' : '未配对',
                  ),
                ),
              ),
            ],
        ],
      ),
    );
  }
}

class _RenameDeviceDialog extends StatefulWidget {
  const _RenameDeviceDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameDeviceDialog> createState() => _RenameDeviceDialogState();
}

class _RenameDeviceDialogState extends State<_RenameDeviceDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String value = _controller.text.trim();
    if (value.isEmpty) {
      setState(() => _errorText = '设备名称不能为空');
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('修改设备名称'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const ValueKey<String>('pairing-rename-input'),
            controller: _controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '设备名称',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (String value) => _submit(),
          ),
          if (_errorText != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              _errorText!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('pairing-rename-submit'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _PairCodeDialog extends ConsumerStatefulWidget {
  const _PairCodeDialog();

  @override
  ConsumerState<_PairCodeDialog> createState() => _PairCodeDialogState();
}

class _PairCodeDialogState extends ConsumerState<_PairCodeDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;
  bool _submitting = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final String code = _controller.text.trim();
    if (code.isEmpty) {
      setState(() => _errorText = '请粘贴对方的配对码');
      return;
    }
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      final PairedDevice device = await ref
          .read(pairingControllerProvider.notifier)
          .pairWithCode(code);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(device);
    } on PairingException catch (error) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _errorText = error.message;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _errorText = '配对失败：$error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('输入配对码'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const ValueKey<String>('pairing-code-input'),
            controller: _controller,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              hintText: '粘贴对方“复制配对码”得到的文本',
              border: OutlineInputBorder(),
            ),
          ),
          if (_errorText != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              _errorText!,
              key: const ValueKey<String>('pairing-code-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('pairing-code-submit'),
          onPressed: _submitting ? null : _submit,
          child: const Text('配对'),
        ),
      ],
    );
  }
}

class _ManualAddressDialog extends StatefulWidget {
  const _ManualAddressDialog();

  @override
  State<_ManualAddressDialog> createState() => _ManualAddressDialogState();
}

class _ManualAddressDialogState extends State<_ManualAddressDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String value = _controller.text.trim();
    if (value.isEmpty) {
      setState(() => _errorText = '请输入 IP 地址');
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('手动 IP 兜底'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const ValueKey<String>('pairing-address-input'),
            controller: _controller,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: '如 192.168.1.20:8765',
              labelText: '主机:端口',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (String value) => _submit(),
          ),
          if (_errorText != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              _errorText!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('pairing-address-submit'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _UnpairDialog extends StatelessWidget {
  const _UnpairDialog({required this.deviceName});

  final String deviceName;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('解除配对'),
      content: Text('确定要解除与“$deviceName”的配对吗？解除后需要重新扫码配对。'),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('pairing-unpair-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('解除'),
        ),
      ],
    );
  }
}

String _deviceSubtitle(PairedDevice device, PairingState state) {
  final DateTime? lastSeen = state.lastSeenFor(device.deviceId);
  final String addressText = device.addresses.isEmpty
      ? '地址：待发现'
      : '地址：${device.addresses.join('、')}';
  final String seenText = lastSeen == null
      ? '尚未在局域网发现'
      : '最近发现：${_formatDateTime(lastSeen)}';
  return '设备 ID：${_shortId(device.deviceId)}\n$addressText · $seenText';
}

String _shortId(String id) => id.length <= 8 ? id : id.substring(0, 8);

String _sourceLabel(PeerDiscoverySource source) {
  return switch (source) {
    PeerDiscoverySource.mdns => 'mDNS',
    PeerDiscoverySource.beacon => '局域网信标',
    PeerDiscoverySource.manual => '手动地址',
  };
}

String _formatDateTime(DateTime value) {
  final DateTime local = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}
