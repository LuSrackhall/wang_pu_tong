import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/scanner/barcode_scan_session.dart';
import '../../features/settings/application/staff_role_controller.dart';
import '../../features/settings/domain/staff_role.dart';
import '../../features/updates/application/update_busy_gate.dart';
import '../../features/updates/application/update_download_controller.dart';
import '../../features/updates/application/update_notice_controller.dart';

/// 应用外层导航壳：窄屏使用底部导航，宽屏使用侧边导航。
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const List<NavigationDestination> _destinations =
      <NavigationDestination>[
        NavigationDestination(
          key: ValueKey<String>('nav-checkout'),
          icon: Icon(Icons.point_of_sale_outlined),
          selectedIcon: Icon(Icons.point_of_sale),
          label: '收银',
        ),
        NavigationDestination(
          key: ValueKey<String>('nav-products'),
          icon: Icon(Icons.inventory_2_outlined),
          selectedIcon: Icon(Icons.inventory_2),
          label: '商品',
        ),
        NavigationDestination(
          key: ValueKey<String>('nav-inventory'),
          icon: Icon(Icons.warehouse_outlined),
          selectedIcon: Icon(Icons.warehouse),
          label: '库存',
        ),
        NavigationDestination(
          key: ValueKey<String>('nav-reports'),
          icon: Icon(Icons.bar_chart_outlined),
          selectedIcon: Icon(Icons.bar_chart),
          label: '报表',
        ),
        NavigationDestination(
          key: ValueKey<String>('nav-settings'),
          icon: Icon(Icons.settings_outlined),
          selectedIcon: Icon(Icons.settings),
          label: '设置',
        ),
      ];

  // NavigationRailDestination 不是 Widget、没有 key 参数；把与底部导航一致的
  // nav-* key 挂到图标上，宽屏布局下测试也能按 key 定位（Windows 桌面走这一支）。
  static const List<NavigationRailDestination> _railDestinations =
      <NavigationRailDestination>[
        NavigationRailDestination(
          icon: KeyedSubtree(
            key: ValueKey<String>('nav-checkout'),
            child: Icon(Icons.point_of_sale_outlined),
          ),
          selectedIcon: KeyedSubtree(
            key: ValueKey<String>('nav-checkout'),
            child: Icon(Icons.point_of_sale),
          ),
          label: Text('收银'),
        ),
        NavigationRailDestination(
          icon: KeyedSubtree(
            key: ValueKey<String>('nav-products'),
            child: Icon(Icons.inventory_2_outlined),
          ),
          selectedIcon: KeyedSubtree(
            key: ValueKey<String>('nav-products'),
            child: Icon(Icons.inventory_2),
          ),
          label: Text('商品'),
        ),
        NavigationRailDestination(
          icon: KeyedSubtree(
            key: ValueKey<String>('nav-inventory'),
            child: Icon(Icons.warehouse_outlined),
          ),
          selectedIcon: KeyedSubtree(
            key: ValueKey<String>('nav-inventory'),
            child: Icon(Icons.warehouse),
          ),
          label: Text('库存'),
        ),
        NavigationRailDestination(
          icon: KeyedSubtree(
            key: ValueKey<String>('nav-reports'),
            child: Icon(Icons.bar_chart_outlined),
          ),
          selectedIcon: KeyedSubtree(
            key: ValueKey<String>('nav-reports'),
            child: Icon(Icons.bar_chart),
          ),
          label: Text('报表'),
        ),
        NavigationRailDestination(
          icon: KeyedSubtree(
            key: ValueKey<String>('nav-settings'),
            child: Icon(Icons.settings_outlined),
          ),
          selectedIcon: KeyedSubtree(
            key: ValueKey<String>('nav-settings'),
            child: Icon(Icons.settings),
          ),
          label: Text('设置'),
        ),
      ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool isWide = MediaQuery.sizeOf(context).width >= 840;
    final StaffRole staffRole =
        ref.watch(staffRoleProvider).value ?? StaffRole.owner;
    final List<int> visibleBranchIndexes = staffRole.isClerk
        ? const <int>[0, 1, 2, 4]
        : const <int>[0, 1, 2, 3, 4];
    final int selectedVisibleIndex = visibleBranchIndexes.indexOf(
      navigationShell.currentIndex,
    );

    final Widget content;
    if (isWide) {
      content = Scaffold(
        body: Row(
          children: <Widget>[
            NavigationRail(
              selectedIndex: selectedVisibleIndex < 0
                  ? 0
                  : selectedVisibleIndex,
              onDestinationSelected: (int index) =>
                  _onDestinationSelected(visibleBranchIndexes[index]),
              labelType: NavigationRailLabelType.all,
              minWidth: 88,
              destinations: <NavigationRailDestination>[
                for (final int branchIndex in visibleBranchIndexes)
                  _railDestinations[branchIndex],
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: navigationShell),
          ],
        ),
      );
    } else {
      content = Scaffold(
        body: navigationShell,
        bottomNavigationBar: NavigationBar(
          selectedIndex: selectedVisibleIndex < 0 ? 0 : selectedVisibleIndex,
          onDestinationSelected: (int index) =>
              _onDestinationSelected(visibleBranchIndexes[index]),
          destinations: <Widget>[
            for (final int branchIndex in visibleBranchIndexes)
              _destinations[branchIndex],
          ],
        ),
      );
    }

    final Widget contentWithNotice;
    final bool showNotice =
        ref.watch(updateFeatureIsAndroidProvider) &&
        ref.watch(updateIdleEnvironmentProvider).isIdleNow;
    if (showNotice && ref.watch(updateNoticeControllerProvider) != null) {
      contentWithNotice = Column(
        children: <Widget>[
          SafeArea(
            bottom: false,
            child: _buildUpdateNoticeBanner(context, ref),
          ),
          Expanded(child: content),
        ],
      );
    } else {
      contentWithNotice = content;
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f1): () =>
            _onDestinationSelected(0),
        const SingleActivator(LogicalKeyboardKey.f2): () =>
            _onDestinationSelected(1),
        const SingleActivator(LogicalKeyboardKey.f3): () =>
            _onDestinationSelected(2),
        const SingleActivator(LogicalKeyboardKey.f4): () {
          if (staffRole.isOwner) {
            _onDestinationSelected(3);
          }
        },
        const SingleActivator(LogicalKeyboardKey.f5): () =>
            _onDestinationSelected(4),
      },
      child: Focus(autofocus: true, child: contentWithNotice),
    );
  }

  Widget _buildUpdateNoticeBanner(BuildContext context, WidgetRef ref) {
    final UpdateNoticeState? notice = ref.watch(updateNoticeControllerProvider);
    if (notice == null) {
      return const SizedBox.shrink();
    }
    final UpdateNoticeController controller = ref.read(
      updateNoticeControllerProvider.notifier,
    );
    return MaterialBanner(
      key: const ValueKey<String>('update-notice-banner'),
      content: _buildNoticeContent(context, ref, notice.tag),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('update-notice-view'),
          onPressed: () {
            controller.dismissBanner();
            context.go('/settings/update');
          },
          child: const Text('查看'),
        ),
        TextButton(
          key: const ValueKey<String>('update-notice-later'),
          onPressed: () => unawaited(controller.snooze()),
          child: const Text('稍后'),
        ),
        TextButton(
          key: const ValueKey<String>('update-notice-dismiss'),
          onPressed: () => unawaited(controller.ignore()),
          child: const Text('忽略'),
        ),
      ],
    );
  }

  Widget _buildNoticeContent(
    BuildContext context,
    WidgetRef ref,
    String tag,
  ) {
    final UpdateDownloadState download = ref.watch(
      updateDownloadControllerProvider,
    );
    if (download.status == UpdateDownloadStatus.downloading) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text('发现新版本 $tag，正在下载 ${(download.progress * 100).round()}%'),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            key: const ValueKey<String>('update-notice-download-progress'),
            value: download.progress,
          ),
        ],
      );
    }
    if (download.status == UpdateDownloadStatus.ready) {
      return Text('发现新版本 $tag，安装包已就绪（校验通过）');
    }
    if (download.status == UpdateDownloadStatus.failed) {
      return Text('发现新版本 $tag，下载/校验失败：${download.errorMessage ?? ''}');
    }
    return Text('发现新版本 $tag');
  }

  void _onDestinationSelected(int index) {
    unawaited(BarcodeScanSession.instance.suspendActive());
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }
}
