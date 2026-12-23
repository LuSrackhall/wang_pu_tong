// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ledger_core/ledger_core.dart';

import '../../app/app_info.dart';
import '../../app/device/device_info.dart';
import '../../app/logging/app_logger.dart';
import '../checkout/data/checkout_repository_provider.dart';
import '../store_identity/application/store_identity_controller.dart';
import '../store_identity/data/store_identity_service.dart';
import 'application/staff_role_controller.dart';
import 'domain/staff_role.dart';

/// 设置页：展示设备信息入口、诊断日志摘要与应用信息。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<DeviceInfo> asyncDevice = ref.watch(deviceInfoProvider);
    final AppLogger logger = ref.watch(appLoggerProvider);
    final AppLogEntry? latest = logger.latestEntry;
    final StaffRole staffRole =
        ref.watch(staffRoleProvider).value ?? StaffRole.owner;
    final bool isOwner = staffRole.isOwner;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const _StaffRoleCard(),
          if (!isOwner) const _ClerkModeBanner(),
          Card(
            child: ListTile(
              leading: const Icon(Icons.devices_outlined),
              title: const Text('设备信息'),
              subtitle: Text(
                asyncDevice.when(
                  data: (DeviceInfo device) =>
                      '${device.platformLabel} · 应用版本 ${device.appVersion}',
                  loading: () => '正在读取设备信息…',
                  error: (Object error, StackTrace stackTrace) => '设备信息暂不可用',
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/settings/device'),
            ),
          ),
          if (isOwner) ...<Widget>[
            const _StoreIdentityCard(),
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
                title: const Text('主收银机角色'),
                subtitle: const Text('主收银机模式、收银机发现与连接'),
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
                key: const ValueKey<String>('settings-update'),
                leading: const Icon(Icons.system_update_alt_outlined),
                title: const Text('应用更新'),
                subtitle: const Text('Edge/Stable 渠道与 Windows 安装包更新'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/settings/update'),
              ),
            ),
            Card(
              child: ListTile(
                key: const ValueKey<String>('settings-hardware'),
                leading: const Icon(Icons.print_outlined),
                title: const Text('Windows 外设'),
                subtitle: const Text('扫码枪、小票打印机、钱箱与客显'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/settings/hardware'),
              ),
            ),
            Card(
              child: ListTile(
                key: const ValueKey<String>('settings-cost-accounting'),
                leading: const Icon(Icons.calculate_outlined),
                title: const Text('成本核算（可选）'),
                subtitle: const Text('可选模块，默认关闭；只读汇总进货单实付总额'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/settings/cost-accounting'),
              ),
            ),
            Card(
              child: ListTile(
                key: const ValueKey<String>('settings-change-pin'),
                leading: const Icon(Icons.password_outlined),
                title: const Text('修改管理授权码'),
                subtitle: const Text('用于改价、退货、盘点等敏感操作（请先设置）'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (BuildContext context) =>
                      const _ChangeManagerPinDialog(),
                ),
              ),
            ),
          ],
          Card(
            child: ListTile(
              key: const ValueKey<String>('settings-feedback'),
              leading: const Icon(Icons.feedback_outlined),
              title: const Text('意见反馈'),
              subtitle: const Text('问题、建议、使用咨询与诊断信息导出，可在应用内查看处理进度'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/settings/feedback'),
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

/// 员工角色卡片：展示当前员工角色并支持在老板/店员之间切换。
class _StaffRoleCard extends ConsumerWidget {
  const _StaffRoleCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final StaffRole role =
        ref.watch(staffRoleProvider).value ?? StaffRole.owner;
    return Card(
      key: const ValueKey<String>('settings-staff-role'),
      child: ListTile(
        leading: const Icon(Icons.badge_outlined),
        title: const Text('员工角色'),
        subtitle: Text('当前：${role.label}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showDialog<void>(
          context: context,
          builder: (BuildContext context) => const _StaffRoleDialog(),
        ),
      ),
    );
  }
}

/// 店员模式提示条：老板专属报表与设置已对店员隐藏。
class _ClerkModeBanner extends StatelessWidget {
  const _ClerkModeBanner();

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey<String>('settings-clerk-banner'),
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: const Padding(
        padding: EdgeInsets.all(12),
        child: Row(
          children: <Widget>[
            Icon(Icons.info_outline),
            SizedBox(width: 8),
            Expanded(child: Text('当前员工角色：店员。老板专属报表与设置已隐藏，改价、退货、盘点等敏感操作不可用。')),
          ],
        ),
      ),
    );
  }
}

class _StaffRoleDialog extends ConsumerWidget {
  const _StaffRoleDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final StaffRole current =
        ref.watch(staffRoleProvider).value ?? StaffRole.owner;
    return AlertDialog(
      title: const Text('员工角色'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Text(
            '老板：可查看报表与全部设置，可发起改价、退货、盘点等敏感操作。\n'
            '店员：不可查看老板专属报表与设置，不能发起敏感操作。',
          ),
          const SizedBox(height: 12),
          for (final StaffRole role in StaffRole.values)
            ListTile(
              key: ValueKey<String>('staff-role-option-${role.wireName}'),
              leading: Icon(
                current == role
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text(role.label),
              onTap: () async {
                await ref.read(staffRoleProvider.notifier).setRole(role);
                if (context.mounted) {
                  Navigator.of(context).pop();
                }
              },
            ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }
}

/// 店铺身份卡片：展示可复制的店铺 ID，并提供建店/入店入口。
class _StoreIdentityCard extends ConsumerWidget {
  const _StoreIdentityCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<StoreIdentity> asyncIdentity = ref.watch(
      storeIdentityControllerProvider,
    );
    return Card(
      key: const ValueKey<String>('settings-store-identity'),
      child: asyncIdentity.when(
        loading: () => const ListTile(
          leading: Icon(Icons.storefront_outlined),
          title: Text('店铺身份'),
          subtitle: Text('正在加载店铺 ID…'),
        ),
        error: (Object error, StackTrace stackTrace) => ListTile(
          leading: const Icon(Icons.storefront_outlined),
          title: const Text('店铺身份'),
          subtitle: Text('加载失败：$error'),
          trailing: IconButton(
            key: const ValueKey<String>('store-identity-retry'),
            tooltip: '重试',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(storeIdentityControllerProvider),
          ),
        ),
        data: (StoreIdentity identity) =>
            _StoreIdentityBody(identity: identity),
      ),
    );
  }
}

class _StoreIdentityBody extends ConsumerWidget {
  const _StoreIdentityBody({required this.identity});

  final StoreIdentity identity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.storefront_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '店铺身份',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '店铺 ID：${identity.storeId}',
                      key: const ValueKey<String>('store-identity-value'),
                    ),
                    Text(
                      _sourceLabel(identity.source),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey<String>('store-identity-copy'),
                tooltip: '复制店铺 ID',
                icon: const Icon(Icons.copy_all_outlined),
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: identity.storeId),
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(const SnackBar(content: Text('店铺 ID 已复制')));
                  }
                },
              ),
            ],
          ),
          if (!identity.isMultiDeviceAllowed) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              identity.isLegacyLocal
                  ? '当前店铺数据为历史 local-store 数据，不能使用多机配对/同步；请先导出备份并创建店铺。'
                  : '尚未建立真实店铺身份，请先创建店铺或加入主收银机店铺。',
              key: const ValueKey<String>('store-identity-legacy-warning'),
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 12,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              OutlinedButton.icon(
                key: const ValueKey<String>('store-identity-create'),
                icon: const Icon(Icons.add_business_outlined),
                label: const Text('创建店铺'),
                onPressed: () => _createStore(context, ref),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                key: const ValueKey<String>('store-identity-join'),
                icon: const Icon(Icons.login_outlined),
                label: const Text('加入店铺'),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (BuildContext context) => const _JoinStoreDialog(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _createStore(BuildContext context, WidgetRef ref) async {
    try {
      final StoreIdentity created = await ref
          .read(storeIdentityControllerProvider.notifier)
          .createStore();
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('已创建店铺 ${created.storeId}')));
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('创建店铺失败：$error')));
      }
    }
  }
}

String _sourceLabel(StoreIdentitySource source) {
  return switch (source) {
    StoreIdentitySource.created => '本机创建',
    StoreIdentitySource.joined => '已加入店铺',
    StoreIdentitySource.legacyLocal => '历史 local-store 店铺数据',
  };
}

/// 加入店铺对话框：接受配对邀请码或裸店铺 ID。
class _JoinStoreDialog extends ConsumerStatefulWidget {
  const _JoinStoreDialog();

  @override
  ConsumerState<_JoinStoreDialog> createState() => _JoinStoreDialogState();
}

class _JoinStoreDialogState extends ConsumerState<_JoinStoreDialog> {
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
      setState(() => _errorText = '请输入主收银机邀请码或店铺 ID');
      return;
    }
    setState(() {
      _busy = true;
      _errorText = null;
    });
    try {
      final StoreIdentity joined = await ref
          .read(storeIdentityControllerProvider.notifier)
          .joinStore(raw);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已加入店铺 ${joined.storeId}')));
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _errorText = error is PairingException ? error.message : '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('加入店铺'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const ValueKey<String>('store-identity-join-input'),
            controller: _controller,
            autofocus: true,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: '主收银机邀请码 / 店铺 ID',
              hintText: '粘贴配对邀请码，或直接输入店铺 ID',
              errorText: _errorText,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '仅店铺数据为空时允许加入店铺；已有业务数据时请先导出备份。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('store-identity-join-submit'),
          onPressed: _busy ? null : _submit,
          child: const Text('加入'),
        ),
      ],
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
      if (repository.isManagerPinConfigured &&
          !repository.verifyManagerPin(oldPin)) {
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
          Text(
            '尚未设置过管理授权码时，旧授权码可留空，直接设置新授权码即可。',
            key: const ValueKey<String>('change-pin-default-hint'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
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
