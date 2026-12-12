// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_info.dart';
import '../../app/device/device_info.dart';
import '../../app/logging/app_logger.dart';
import '../checkout/data/checkout_repository_provider.dart';

/// 设置页：展示设备信息入口、诊断日志摘要与应用信息。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DeviceInfo device = ref.watch(deviceInfoProvider);
    final AppLogger logger = ref.watch(appLoggerProvider);
    final AppLogEntry? latest = logger.latestEntry;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: ListTile(
              leading: const Icon(Icons.devices_outlined),
              title: const Text('设备信息'),
              subtitle: Text(
                '${device.platformLabel} · 应用版本 ${device.appVersion}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/settings/device'),
            ),
          ),
          Card(
            child: ListTile(
              key: const ValueKey<String>('settings-shifts'),
              leading: const Icon(Icons.schedule_outlined),
              title: const Text('班次管理'),
              subtitle: const Text('开班、关班与历史班次'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/settings/shifts'),
            ),
          ),
          Card(
            child: ListTile(
              key: const ValueKey<String>('settings-pairing'),
              leading: const Icon(Icons.qr_code_2_outlined),
              title: const Text('设备配对'),
              subtitle: const Text('二维码配对、局域网发现与手动 IP'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/settings/pairing'),
            ),
          ),
          Card(
            child: ListTile(
              key: const ValueKey<String>('settings-sync'),
              leading: const Icon(Icons.sync_outlined),
              title: const Text('同步状态'),
              subtitle: const Text('各设备链路状态、最后同步时间与数据新鲜度'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/settings/sync'),
            ),
          ),
          Card(
            child: ListTile(
              key: const ValueKey<String>('settings-hub'),
              leading: const Icon(Icons.dns_outlined),
              title: const Text('店主机角色'),
              subtitle: const Text('店主机模式、终端发现与连接'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/settings/hub'),
            ),
          ),
          Card(
            child: ListTile(
              key: const ValueKey<String>('settings-backup'),
              leading: const Icon(Icons.backup_outlined),
              title: const Text('备份与恢复'),
              subtitle: const Text('导出、导入与换机恢复'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/settings/backup'),
            ),
          ),
          Card(
            child: ListTile(
              key: const ValueKey<String>('settings-change-pin'),
              leading: const Icon(Icons.password_outlined),
              title: const Text('修改管理授权码'),
              subtitle: const Text('用于改价、退货、盘点等敏感操作'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showDialog<void>(
                context: context,
                builder: (BuildContext context) =>
                    const _ChangeManagerPinDialog(),
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.bug_report_outlined),
              title: const Text('诊断日志'),
              subtitle: Text(
                '共 ${logger.entries.length} 条记录，错误 ${logger.errorCount} 次'
                '${latest == null ? '' : '\n最近：${latest.formattedMessage}'}',
              ),
              isThreeLine: latest != null,
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('关于'),
              subtitle: Text(
                '${AppInfo.name} · ${AppInfo.description}\n版本 ${AppInfo.version}',
              ),
              isThreeLine: true,
            ),
          ),
        ],
      ),
    );
  }
}

/// 修改管理授权码对话框。
class _ChangeManagerPinDialog extends ConsumerStatefulWidget {
  const _ChangeManagerPinDialog();

  @override
  ConsumerState<_ChangeManagerPinDialog> createState() =>
      _ChangeManagerPinDialogState();
}

class _ChangeManagerPinDialogState
    extends ConsumerState<_ChangeManagerPinDialog> {
  final TextEditingController _oldController = TextEditingController();
  final TextEditingController _newController = TextEditingController();
  final TextEditingController _confirmController = TextEditingController();
  String? _errorText;
  bool _saving = false;

  @override
  void dispose() {
    _oldController.dispose();
    _newController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final String oldPin = _oldController.text.trim();
    final String newPin = _newController.text.trim();
    final String confirm = _confirmController.text.trim();
    if (newPin.isEmpty) {
      setState(() => _errorText = '新授权码不能为空');
      return;
    }
    if (newPin != confirm) {
      setState(() => _errorText = '两次输入的新授权码不一致');
      return;
    }
    setState(() {
      _saving = true;
      _errorText = null;
    });
    try {
      final repository = await ref.read(checkoutRepositoryProvider.future);
      if (!repository.verifyManagerPin(oldPin)) {
        setState(() {
          _saving = false;
          _errorText = '旧授权码不正确';
        });
        return;
      }
      repository.setManagerPin(newPin);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('管理授权码已更新')));
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _saving = false;
        _errorText = '修改失败：$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('修改管理授权码'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const ValueKey<String>('change-pin-old'),
            controller: _oldController,
            decoration: const InputDecoration(
              labelText: '旧授权码',
              border: OutlineInputBorder(),
            ),
            obscureText: true,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey<String>('change-pin-new'),
            controller: _newController,
            decoration: const InputDecoration(
              labelText: '新授权码',
              border: OutlineInputBorder(),
            ),
            obscureText: true,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey<String>('change-pin-confirm'),
            controller: _confirmController,
            decoration: const InputDecoration(
              labelText: '确认新授权码',
              border: OutlineInputBorder(),
            ),
            obscureText: true,
          ),
          if (_errorText != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              _errorText!,
              key: const ValueKey<String>('change-pin-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('change-pin-submit'),
          onPressed: _saving ? null : _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}
