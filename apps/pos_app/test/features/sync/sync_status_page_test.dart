// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/sync/application/sync_status_controller.dart';
import 'package:pos_app/features/sync/data/sync_engine.dart';
import 'package:pos_app/features/sync/sync_status_page.dart';

import 'sync_test_support.dart';

void main() {
  late MemorySyncLedger server;
  late MemorySyncLedger client;
  late MemoryChannelPair pair;
  late SyncEngine engine;
  var failConnections = false;

  setUp(() {
    server = MemorySyncLedger(storeId: 'store-1', deviceId: 'server-device');
    client = MemorySyncLedger(storeId: 'store-1', deviceId: 'client-device');
    appendTestEvents(server, 2);
    pair = MemoryChannelPair();
    failConnections = false;
    engine = SyncEngine(
      ledger: client,
      connector: (SyncPeerAddress address) async {
        if (failConnections) {
          throw Exception('offline');
        }
        return pair.client;
      },
    );
  });

  Future<void> pumpPage(
    WidgetTester tester, {
    required List<PairedDevice> devices,
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncEngineProvider.overrideWith((Ref ref) async => engine),
          syncPairedDevicesProvider.overrideWith((Ref ref) async => devices),
        ],
        child: const MaterialApp(home: SyncStatusPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('按设备独立展示状态且不显示全局在线状态', (WidgetTester tester) async {
    await pumpPage(
      tester,
      devices: <PairedDevice>[
        testPairedDevice(deviceId: 'peer-1', displayName: '收银副机'),
        testPairedDevice(deviceId: 'peer-2', displayName: '仓库平板'),
      ],
    );

    expect(find.text('同步状态'), findsOneWidget);
    expect(find.text('收银副机'), findsOneWidget);
    expect(find.text('仓库平板'), findsOneWidget);
    expect(find.text('未同步'), findsNWidgets(2));
    expect(find.text('最后同步：从未同步'), findsNWidgets(2));
    expect(find.text('不显示全局在线状态'), findsNothing);
    expect(find.textContaining('不显示全局在线状态'), findsOneWidget);
  });

  testWidgets('手动同步单台设备后仅该设备变为新鲜', (WidgetTester tester) async {
    final Future<SyncServerOutcome> serverFuture = SyncServerSession(
      ledger: server,
      timeout: const Duration(seconds: 5),
      snapshotPolicy: SyncSnapshotPolicy.disabled,
    ).serve(pair.server);
    await pumpPage(
      tester,
      devices: <PairedDevice>[
        testPairedDevice(deviceId: 'peer-1', displayName: '收银副机'),
        testPairedDevice(deviceId: 'peer-2', displayName: '仓库平板'),
      ],
    );

    await tester.tap(find.byKey(const ValueKey<String>('sync-now-peer-1')));
    await tester.pumpAndSettle();
    await serverFuture;

    expect(find.text('同步完成：接收 2 条，发送 0 条'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('sync-state-peer-1')),
        matching: find.text('数据新鲜'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('sync-state-peer-2')),
        matching: find.text('未同步'),
      ),
      findsOneWidget,
    );
    expect(find.text('最后同步：刚刚'), findsOneWidget);
    expect(find.text('最后同步：从未同步'), findsOneWidget);
  });

  testWidgets('同步失败后显示连接失败与错误信息', (WidgetTester tester) async {
    failConnections = true;
    await pumpPage(
      tester,
      devices: <PairedDevice>[testPairedDevice(deviceId: 'peer-1')],
    );

    await tester.tap(find.byKey(const ValueKey<String>('sync-now-peer-1')));
    await tester.pumpAndSettle();

    expect(find.text('同步未完成，请查看设备状态'), findsOneWidget);
    expect(find.text('连接失败'), findsOneWidget);
    expect(find.text('连续失败：1 次'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('sync-error-peer-1')),
      findsOneWidget,
    );
  });

  testWidgets('未配对设备时展示空状态', (WidgetTester tester) async {
    await pumpPage(tester, devices: const <PairedDevice>[]);

    expect(find.text('尚未配对设备'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('sync-goto-pairing')),
      findsOneWidget,
    );
  });
}
