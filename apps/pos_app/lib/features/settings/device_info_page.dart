// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_info.dart';
import '../../app/device/device_info.dart';

/// 设备信息页：展示应用版本与运行环境，便于现场排查问题。
class DeviceInfoPage extends ConsumerWidget {
  const DeviceInfoPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<DeviceInfo> asyncInfo = ref.watch(deviceInfoProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('设备信息')),
      body: asyncInfo.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) => Center(
          child: Text('设备信息暂不可用：$error'),
        ),
        data: (DeviceInfo info) => ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            Card(
              child: Column(
                children: <Widget>[
                  ListTile(
                    leading: const Icon(Icons.apps_outlined),
                    title: const Text('应用名称'),
                    trailing: Text(AppInfo.name),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.tag_outlined),
                    title: const Text('应用版本'),
                    trailing: Text(info.appVersion),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.phone_android_outlined),
                    title: const Text('运行平台'),
                    trailing: Text(info.platformLabel),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.system_update_alt_outlined),
                    title: const Text('系统版本'),
                    subtitle: Text(info.osVersion),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.memory_outlined),
                    title: const Text('处理器数量'),
                    trailing: Text('${info.processorCount}'),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.terminal_outlined),
                    title: const Text('Dart 版本'),
                    subtitle: Text(info.dartVersion),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
