import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/hub/hub_sync_providers.dart';
import '../services/peer/peer_sync_providers.dart';

/// 在应用启动时挂载店主机与对等后台同步。
///
/// 店主机档与同店多机档下后台常驻运行同步服务端/周期同步，不依赖用户
/// 是否打开设置页；其他拓扑下控制器自行保持停用，不产生网络监听。
class HubSyncBootstrap extends ConsumerWidget {
  const HubSyncBootstrap({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(hubSyncControllerProvider);
    ref.watch(peerSyncControllerProvider);
    return child;
  }
}
