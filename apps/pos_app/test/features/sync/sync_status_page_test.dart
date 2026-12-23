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
      verifyPeerIdentity: false,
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
    expect(
      find.byKey(const ValueKey<String>('sync-local-state')),
      findsOneWidget,
    );
    expect(find.text('本机：可用（离线优先）'), findsOneWidget);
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
      find.text('本地店铺数据已保存全部收银事件，断网也能正常使用；配对设备后可回到本页手动同步。'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('sync-goto-pairing')),
      findsOneWidget,
    );
  });

  testWidgets('不完整同步显示缺口与拒绝详情', (WidgetTester tester) async {
    final MemoryChannelPair incompletePair = MemoryChannelPair();
    engine = SyncEngine(
      ledger: client,
      verifyPeerIdentity: false,
      connector: (SyncPeerAddress address) async => incompletePair.client,
    );
    final Future<void> serverFuture = _fakeIncompleteServer(
      incompletePair.server,
      remoteVector: const <String, int>{'server-device': 5},
    );
    await pumpPage(
      tester,
      devices: <PairedDevice>[testPairedDevice(deviceId: 'peer-1')],
    );

    await tester.tap(find.byKey(const ValueKey<String>('sync-now-peer-1')));
    await tester.pumpAndSettle();
    await serverFuture;

    expect(
      find.byKey(const ValueKey<String>('sync-gaps-peer-1')),
      findsOneWidget,
    );
    expect(find.textContaining('缺口事件：5 条'), findsOneWidget);
  });

  testWidgets('同步全部按结果汇总成功/不完整/失败台数', (WidgetTester tester) async {
    final MemoryChannelPair successPair = MemoryChannelPair();
    engine = SyncEngine(
      ledger: client,
      verifyPeerIdentity: false,
      connector: (SyncPeerAddress address) async {
        if (address.host == '192.168.1.21') {
          return successPair.client;
        }
        throw Exception('offline');
      },
    );
    final Future<SyncServerOutcome> serverFuture = SyncServerSession(
      ledger: server,
      timeout: const Duration(seconds: 5),
      snapshotPolicy: SyncSnapshotPolicy.disabled,
    ).serve(successPair.server);
    await pumpPage(
      tester,
      devices: <PairedDevice>[
        testPairedDevice(
          deviceId: 'peer-1',
          displayName: '收银副机',
          addresses: const <String>['192.168.1.21:8765'],
        ),
        testPairedDevice(
          deviceId: 'peer-2',
          displayName: '仓库平板',
          addresses: const <String>['192.168.1.22:8765'],
        ),
      ],
    );

    await tester.tap(find.byKey(const ValueKey<String>('sync-all')));
    await tester.pumpAndSettle();
    await serverFuture;

    expect(find.text('同步结束：成功 1 台 / 不完整 0 台 / 失败 1 台'), findsOneWidget);
  });

  testWidgets('同步状态页展示本端账本的同步差异清单', (WidgetTester tester) async {
    client.appendBatch(<LedgerEvent>[
      for (final int seq in <int>[1, 3])
        LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'peer-1',
          seq: seq,
          type: 'store.settings_updated',
          payload: <String, Object?>{
            'key': 'sync.test',
            'value': <String, Object?>{'index': seq},
            'operator_id': 'test',
          },
          now: DateTime.utc(2026, 1, 1),
        ),
    ]);
    await pumpPage(
      tester,
      devices: <PairedDevice>[testPairedDevice(deviceId: 'peer-1')],
    );

    expect(
      find.byKey(const ValueKey<String>('sync-gap-list-peer-1')),
      findsOneWidget,
    );
    expect(find.textContaining('seq 2–2（1 条）'), findsOneWidget);
  });
}

Future<void> _fakeIncompleteServer(
  SyncMessageChannel channel, {
  required Map<String, int> remoteVector,
}) async {
  final helloMessage = await channel.receive(
    timeout: const Duration(seconds: 5),
  );
  final SyncHello hello = SyncHello.fromJson(helloMessage);
  await channel.send(
    SyncHello(
      sessionId: hello.sessionId,
      storeId: 'store-1',
      deviceId: 'server-device',
      vector: remoteVector,
      contiguousVector: remoteVector,
    ).toJson(),
  );
  await channel.send(<String, Object?>{
    'type': SyncMessageType.eventsDone,
    'session_id': hello.sessionId,
    'batch_count': 0,
    'event_count': 0,
  });
  while (true) {
    final Map<String, Object?> message = await channel.receive(
      timeout: const Duration(seconds: 5),
    );
    if (message['type'] == SyncMessageType.pushDone) {
      break;
    }
  }
  await channel.send(
    SyncAck(
      sessionId: hello.sessionId,
      vector: const <String, int>{},
      accepted: 0,
      duplicates: 0,
      rejected: const <SyncRejectedEvent>[],
    ).toJson(),
  );
}
