// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_info.dart';
import '../../app/device/device_info.dart';
import '../../app/logging/app_logger.dart';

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
