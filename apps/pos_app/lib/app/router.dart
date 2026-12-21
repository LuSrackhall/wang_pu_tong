// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/backup/backup_page.dart';
import '../features/backup/host_recovery_page.dart';
import '../features/checkout/checkout_page.dart';
import '../features/feedback/feedback_history_page.dart';
import '../features/feedback/feedback_page.dart';
import '../features/feedback/feedback_recovery_page.dart';
import '../features/inventory/inventory_page.dart';
import '../features/pairing/pairing_page.dart';
import '../features/pairing/pairing_scan_page.dart';
import '../features/products/products_page.dart';
import '../features/reports/reports_page.dart';
import '../features/settings/device_info_page.dart';
import '../features/settings/cost_accounting_page.dart';
import '../features/settings/hardware_page.dart';
import '../features/settings/hub_role_page.dart';
import '../features/settings/settings_page.dart';
import '../features/shifts/shift_page.dart';
import '../features/sync/sync_status_page.dart';
import '../features/updates/update_page.dart';
import 'shell/app_shell.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final GoRouter router = createAppRouter();
  ref.onDispose(router.dispose);
  return router;
});

/// 创建应用路由；测试中可独立创建，避免共享状态。
GoRouter createAppRouter({String initialLocation = '/'}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: <RouteBase>[
      StatefulShellRoute.indexedStack(
        builder:
            (
              BuildContext context,
              GoRouterState state,
              StatefulNavigationShell navigationShell,
            ) => AppShell(navigationShell: navigationShell),
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/',
                name: 'checkout',
                builder: (BuildContext context, GoRouterState state) =>
                    const CheckoutPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/products',
                name: 'products',
                builder: (BuildContext context, GoRouterState state) =>
                    const ProductsPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/inventory',
                name: 'inventory',
                builder: (BuildContext context, GoRouterState state) =>
                    const InventoryPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/reports',
                name: 'reports',
                builder: (BuildContext context, GoRouterState state) =>
                    const ReportsPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/settings',
                name: 'settings',
                builder: (BuildContext context, GoRouterState state) =>
                    const SettingsPage(),
                routes: <RouteBase>[
                  GoRoute(
                    path: 'device',
                    name: 'deviceInfo',
                    builder: (BuildContext context, GoRouterState state) =>
                        const DeviceInfoPage(),
                  ),
                  GoRoute(
                    path: 'shifts',
                    name: 'shifts',
                    builder: (BuildContext context, GoRouterState state) =>
                        const ShiftPage(),
                  ),
                  GoRoute(
                    path: 'backup',
                    name: 'backup',
                    builder: (BuildContext context, GoRouterState state) =>
                        const BackupPage(),
                    routes: <RouteBase>[
                      GoRoute(
                        path: 'host-recovery',
                        name: 'hostRecovery',
                        builder: (BuildContext context, GoRouterState state) =>
                            const HostRecoveryPage(),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'pairing',
                    name: 'pairing',
                    builder: (BuildContext context, GoRouterState state) =>
                        const PairingPage(),
                    routes: <RouteBase>[
                      GoRoute(
                        path: 'scan',
                        name: 'pairingScan',
                        builder: (BuildContext context, GoRouterState state) =>
                            const PairingScanPage(),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'sync',
                    name: 'syncStatus',
                    builder: (BuildContext context, GoRouterState state) =>
                        const SyncStatusPage(),
                  ),
                  GoRoute(
                    path: 'hub',
                    name: 'hubRole',
                    builder: (BuildContext context, GoRouterState state) =>
                        const HubRolePage(),
                  ),
                  GoRoute(
                    path: 'update',
                    name: 'appUpdate',
                    builder: (BuildContext context, GoRouterState state) =>
                        const UpdatePage(),
                  ),
                  GoRoute(
                    path: 'hardware',
                    name: 'hardware',
                    builder: (BuildContext context, GoRouterState state) =>
                        const HardwarePage(),
                  ),
                  GoRoute(
                    path: 'cost-accounting',
                    name: 'costAccounting',
                    builder: (BuildContext context, GoRouterState state) =>
                        const CostAccountingPage(),
                  ),
                  GoRoute(
                    path: 'feedback',
                    name: 'feedback',
                    builder: (BuildContext context, GoRouterState state) =>
                        const FeedbackPage(),
                    routes: <RouteBase>[
                      GoRoute(
                        path: 'history',
                        name: 'feedbackHistory',
                        builder: (BuildContext context, GoRouterState state) =>
                            const FeedbackHistoryPage(),
                      ),
                      GoRoute(
                        path: 'recovery',
                        name: 'feedbackRecovery',
                        builder: (BuildContext context, GoRouterState state) =>
                            const FeedbackRecoveryPage(),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
