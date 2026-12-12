import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import 'sync_test_support.dart';

void main() {
  group('SyncClient + SyncServerSession', () {
    test('1000 条事件从服务端同步到空客户端且耗时低于 5 秒', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      appendSettingsEvents(server, 1000);
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final pair = MemoryChannelPair();
      final serverSession = SyncServerSession(
        ledger: server,
        batchSize: 500,
        timeout: const Duration(seconds: 10),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      );

      final serverFuture = serverSession.serve(pair.server);
      final result = await SyncClient(
        ledger: client,
        batchSize: 500,
        timeout: const Duration(seconds: 10),
      ).sync(pair.client);
      final outcome = await serverFuture;

      expect(result.received, 1000);
      expect(result.sent, 0);
      expect(result.pullBatches, 2);
      expect(result.complete, isTrue);
      expect(client.eventCount, 1000);
      expect(client.currentVector(), server.currentVector());
      expect(result.duration, lessThan(const Duration(seconds: 5)));
      expect(outcome.failure, isNull);
      expect(outcome.sent, 1000);
    });

    test('双向同步合并事件集合，重复同步幂等', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      appendSettingsEvents(server, 40);
      appendSettingsEvents(client, 7, orderOffset: 1000);

      final first = await _runSync(server: server, client: client);
      expect(first.received, 40);
      expect(first.sent, 7);
      expect(first.complete, isTrue);
      expect(client.eventCount, 47);
      expect(server.eventCount, 47);
      expect(projectionFingerprint(client), projectionFingerprint(server));

      final second = await _runSync(server: server, client: client);
      expect(second.received, 0);
      expect(second.sent, 0);
      expect(client.eventCount, 47);
      expect(server.eventCount, 47);
      expect(projectionFingerprint(client), projectionFingerprint(server));
    });

    test('乱序批次与重复事件不破坏账目', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      appendSettingsEvents(server, 30);
      final pair = MemoryChannelPair();
      final serverSession = SyncServerSession(
        ledger: server,
        batchSize: 7,
        timeout: const Duration(seconds: 10),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      );

      final serverFuture = serverSession.serve(pair.server);
      final result = await SyncClient(
        ledger: client,
        batchSize: 7,
        timeout: const Duration(seconds: 10),
      ).sync(ReorderingReceiveChannel(pair.client));
      await serverFuture;

      expect(result.received, 30);
      expect(result.duplicateEvents, greaterThan(0));
      expect(client.eventCount, 30);
      expect(client.currentVector(), server.currentVector());
      expect(projectionFingerprint(client), projectionFingerprint(server));
    });

    test('传输中断后按版本向量断点续传', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      appendSettingsEvents(server, 300);

      final firstPair = MemoryChannelPair();
      final firstSession = SyncServerSession(
        ledger: server,
        batchSize: 100,
        timeout: const Duration(seconds: 5),
        snapshotPolicy: SyncSnapshotPolicy.disabled,
      );
      final firstServerFuture = firstSession.serve(firstPair.server);
      try {
        await SyncClient(
          ledger: client,
          batchSize: 100,
          timeout: const Duration(seconds: 5),
        ).sync(FailAfterReceiveChannel(firstPair.client, failAfter: 3));
        fail('first sync should fail');
      } on SyncException catch (error) {
        expect(error.code, SyncErrorCode.transportClosed);
      }
      await firstServerFuture;
      final receivedBeforeRetry = client.eventCount;
      expect(receivedBeforeRetry, greaterThan(0));
      expect(receivedBeforeRetry, lessThan(300));

      final result = await _runSync(
        server: server,
        client: client,
        batchSize: 100,
      );

      expect(result.received, 300 - receivedBeforeRetry);
      expect(client.eventCount, 300);
      expect(client.currentVector(), server.currentVector());
      expect(projectionFingerprint(client), projectionFingerprint(server));
    });

    test('新设备通过快照恢复投影，后续事件按版本向量补齐', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      appendSettingsEvents(server, 120);
      final policy = const SyncSnapshotPolicy(
        snapshotEventThreshold: 50,
        snapshotMaxAge: Duration(days: 3650),
      );

      final first = await _runSync(
        server: server,
        client: client,
        policy: policy,
      );
      expect(first.snapshotApplied, isTrue);
      expect(first.received, 0);
      expect(client.eventCount, 0);
      expect(projectionFingerprint(client), projectionFingerprint(server));

      appendSettingsEvents(server, 10, startSeq: 121, orderOffset: 120);
      final lateEvent = buildSettingsEvent(
        deviceId: 'late-device',
        seq: 1,
        order: -1000000,
      );
      server.appendBatch(<LedgerEvent>[lateEvent]);
      final second = await _runSync(
        server: server,
        client: client,
        policy: policy,
      );

      expect(second.snapshotApplied, isFalse);
      expect(second.received, 11);
      expect(client.eventCount, 11);
      expect(client.currentVector(), server.currentVector());
      expect(client.currentVector()['late-device'], 1);
      expect(
        client.events.map((event) => event.eventId),
        contains(lateEvent.eventId),
      );
      expect(projectionFingerprint(client), projectionFingerprint(server));
    });

    test('服务端拒绝其他店铺的事件并报告原因', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      client.appendBatch(<LedgerEvent>[
        buildSettingsEvent(
          storeId: 'other-store',
          deviceId: 'client-device',
          seq: 1,
          order: 1,
        ),
      ]);

      final result = await _runSync(server: server, client: client);

      expect(result.rejected, hasLength(1));
      expect(
        result.rejected.single.code,
        SyncErrorCode.foreignStoreEvent.wireName,
      );
      expect(result.complete, isFalse);
      expect(server.eventCount, 0);
    });

    test('协议版本不兼容时在交换事件前明确失败', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final pair = MemoryChannelPair();
      final serverSession = SyncServerSession(
        ledger: server,
        protocolVersion: 2,
        timeout: const Duration(seconds: 5),
      );

      final serverFuture = serverSession.serve(pair.server);
      try {
        await SyncClient(
          ledger: client,
          protocolVersion: 1,
          timeout: const Duration(seconds: 5),
        ).sync(pair.client);
        fail('sync should fail on protocol mismatch');
      } on SyncException catch (error) {
        expect(error.code, SyncErrorCode.incompatibleProtocolVersion);
        expect(error.message, contains('local 2'));
        expect(error.message, contains('remote 1'));
      }
      final outcome = await serverFuture;
      expect(outcome.failure?.code, SyncErrorCode.incompatibleProtocolVersion);
      expect(server.eventCount, 0);
    });

    test('店铺不一致时在交换事件前明确失败', () async {
      final server = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'server-device',
      );
      final client = MemorySyncLedger(
        storeId: 'store-2',
        deviceId: 'client-device',
      );
      final pair = MemoryChannelPair();
      final serverFuture = SyncServerSession(
        ledger: server,
        timeout: const Duration(seconds: 5),
      ).serve(pair.server);

      try {
        await SyncClient(
          ledger: client,
          timeout: const Duration(seconds: 5),
        ).sync(pair.client);
        fail('sync should fail on store mismatch');
      } on SyncException catch (error) {
        expect(error.code, SyncErrorCode.storeMismatch);
      }
      final outcome = await serverFuture;
      expect(outcome.failure?.code, SyncErrorCode.storeMismatch);
    });

    test('客户端逐条拒绝其他店铺事件并继续导入正常事件', () async {
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final normal = buildSettingsEvent(
        deviceId: 'remote-device',
        seq: 1,
        order: 1,
      );
      final foreign = buildSettingsEvent(
        storeId: 'other-store',
        deviceId: 'remote-device',
        seq: 2,
        order: 2,
      );

      final result = await _runFakeServer(
        client: client,
        rawEvents: <Map<String, Object?>>[foreign.toJson(), normal.toJson()],
      );

      expect(result.received, 1);
      expect(result.rejected, hasLength(1));
      expect(
        result.rejected.single.code,
        SyncErrorCode.foreignStoreEvent.wireName,
      );
      expect(result.complete, isFalse);
      expect(client.eventCount, 1);
      expect(client.events.single.eventId, normal.eventId);
    });

    test('客户端遇未知事件类型不阻塞整批', () async {
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final normal = buildSettingsEvent(
        deviceId: 'remote-device',
        seq: 1,
        order: 1,
      );
      final unknown = buildSettingsEvent(
        deviceId: 'remote-device',
        seq: 2,
        order: 2,
      ).toJson()..['type'] = 'unknown.event';

      final result = await _runFakeServer(
        client: client,
        rawEvents: <Map<String, Object?>>[unknown, normal.toJson()],
      );

      expect(result.received, 1);
      expect(result.rejected, hasLength(1));
      expect(
        result.rejected.single.code,
        SyncErrorCode.unsupportedEventType.wireName,
      );
      expect(result.complete, isFalse);
      expect(client.eventCount, 1);
    });

    test('客户端逐条拒绝 schema 版本过高事件', () async {
      final client = MemorySyncLedger(
        storeId: 'store-1',
        deviceId: 'client-device',
      );
      final normal = buildSettingsEvent(
        deviceId: 'remote-device',
        seq: 1,
        order: 1,
      );
      final highSchema = buildSettingsEvent(
        deviceId: 'remote-device',
        seq: 2,
        order: 2,
      ).toJson()..['schema_version'] = 99;

      final result = await _runFakeServer(
        client: client,
        rawEvents: <Map<String, Object?>>[highSchema, normal.toJson()],
      );

      expect(result.received, 1);
      expect(result.rejected, hasLength(1));
      expect(
        result.rejected.single.code,
        SyncErrorCode.unsupportedSchemaVersion.wireName,
      );
      expect(result.complete, isFalse);
    });
  });
}

Future<SyncResult> _runSync({
  required MemorySyncLedger server,
  required MemorySyncLedger client,
  int batchSize = 500,
  SyncSnapshotPolicy? policy,
}) async {
  final pair = MemoryChannelPair();
  final serverFuture = SyncServerSession(
    ledger: server,
    batchSize: batchSize,
    timeout: const Duration(seconds: 10),
    snapshotPolicy: policy ?? SyncSnapshotPolicy.disabled,
  ).serve(pair.server);
  final result = await SyncClient(
    ledger: client,
    batchSize: batchSize,
    timeout: const Duration(seconds: 10),
  ).sync(pair.client);
  await serverFuture;
  return result;
}

/// 手工应答的伪服务端：向客户端发送任意线路事件，验证客户端接收校验。
Future<SyncResult> _runFakeServer({
  required MemorySyncLedger client,
  required List<Map<String, Object?>> rawEvents,
}) async {
  final pair = MemoryChannelPair();
  final serverFuture = () async {
    final helloMessage = await pair.server.receive(
      timeout: const Duration(seconds: 5),
    );
    final hello = SyncHello.fromJson(helloMessage);
    await pair.server.send(
      SyncHello(
        sessionId: hello.sessionId,
        storeId: 'store-1',
        deviceId: 'fake-server',
        vector: const <String, int>{'remote-device': 99},
        contiguousVector: const <String, int>{'remote-device': 99},
      ).toJson(),
    );
    await pair.server.send(<String, Object?>{
      'type': SyncMessageType.events,
      'session_id': hello.sessionId,
      'batch_index': 0,
      'events': rawEvents,
      'has_more': false,
    });
    await pair.server.send(<String, Object?>{
      'type': SyncMessageType.eventsDone,
      'session_id': hello.sessionId,
      'batch_count': 1,
      'event_count': rawEvents.length,
    });
    while (true) {
      final message = await pair.server.receive(
        timeout: const Duration(seconds: 5),
      );
      if (message['type'] == SyncMessageType.pushDone) {
        break;
      }
    }
    await pair.server.send(
      SyncAck(
        sessionId: hello.sessionId,
        vector: const <String, int>{},
        accepted: 0,
        duplicates: 0,
        rejected: const <SyncRejectedEvent>[],
      ).toJson(),
    );
  }();
  final result = await SyncClient(
    ledger: client,
    timeout: const Duration(seconds: 5),
  ).sync(pair.client);
  await serverFuture;
  return result;
}
