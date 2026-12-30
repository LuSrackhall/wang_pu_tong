import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import 'sync_test_support.dart';

void main() {
  group('SyncHello', () {
    test('JSON 往返保留协议版本、向量与 HLC 水位', () {
      final hello = SyncHello(
        sessionId: 'session-1',
        storeId: 'store-1',
        deviceId: 'device-a',
        protocolVersion: syncProtocolVersion,
        vector: <String, int>{'device-a': 3},
        hlcWatermark: Hlc(physical: 100, logical: 2, deviceId: 'device-a'),
      );

      final decoded = SyncHello.fromJson(hello.toJson());

      expect(decoded.sessionId, 'session-1');
      expect(decoded.storeId, 'store-1');
      expect(decoded.deviceId, 'device-a');
      expect(decoded.protocolVersion, syncProtocolVersion);
      expect(decoded.vector, <String, int>{'device-a': 3});
      expect(decoded.hlcWatermark, hello.hlcWatermark);
    });

    test('协议版本不一致时抛出明确错误', () {
      final hello = SyncHello(
        sessionId: 'session-1',
        storeId: 'store-1',
        deviceId: 'device-a',
        protocolVersion: 2,
        vector: const <String, int>{},
      );

      expect(
        () => hello.ensureCompatible(localProtocolVersion: 1),
        throwsA(
          isA<SyncException>()
              .having(
                (error) => error.code,
                'code',
                SyncErrorCode.incompatibleProtocolVersion,
              )
              .having((error) => error.message, 'message', contains('2'))
              .having((error) => error.message, 'message', contains('1')),
        ),
      );
    });

    test('缺少 protocol_version 视为 malformed message', () {
      final json = <String, Object?>{
        'type': SyncMessageType.hello,
        'session_id': 'session-1',
        'store_id': 'store-1',
        'device_id': 'device-a',
        'vector': <String, Object?>{},
      };

      expect(
        () => SyncHello.fromJson(json),
        throwsA(
          isA<SyncException>().having(
            (error) => error.code,
            'code',
            SyncErrorCode.malformedMessage,
          ),
        ),
      );
    });

    test('JSON 往返保留连续水位与缺口', () {
      final hello = SyncHello(
        sessionId: 'session-1',
        storeId: 'store-1',
        deviceId: 'device-a',
        vector: <String, int>{'device-a': 200},
        contiguousVector: <String, int>{'device-a': 99},
        gaps: <SyncSeqGap>[
          const SyncSeqGap(deviceId: 'device-a', startSeq: 100, endSeq: 199),
        ],
      );

      final decoded = SyncHello.fromJson(hello.toJson());

      expect(decoded.vector, <String, int>{'device-a': 200});
      expect(decoded.contiguousVector, <String, int>{'device-a': 99});
      expect(decoded.gaps, hello.gaps);
    });
  });

  group('SyncBatch', () {
    test('未知事件类型映射为 unsupported_event_type', () {
      final event = buildSettingsEvent(deviceId: 'device-a', seq: 1, order: 1);
      final json = event.toJson()..['type'] = 'unknown.event';
      final message = <String, Object?>{
        'type': SyncMessageType.events,
        'session_id': 'session-1',
        'batch_index': 0,
        'events': <Object?>[json],
        'has_more': false,
      };

      expect(
        () => SyncBatch.fromJson(message),
        throwsA(
          isA<SyncException>().having(
            (error) => error.code,
            'code',
            SyncErrorCode.unsupportedEventType,
          ),
        ),
      );
    });

    test('超出支持范围的 schema 版本映射为 unsupported_schema_version', () {
      final event = buildSettingsEvent(deviceId: 'device-a', seq: 1, order: 1);
      final json = event.toJson()..['schema_version'] = 99;
      final message = <String, Object?>{
        'type': SyncMessageType.events,
        'session_id': 'session-1',
        'batch_index': 0,
        'events': <Object?>[json],
        'has_more': false,
      };

      expect(
        () => SyncBatch.fromJson(message),
        throwsA(
          isA<SyncException>().having(
            (error) => error.code,
            'code',
            SyncErrorCode.unsupportedSchemaVersion,
          ),
        ),
      );
    });
  });

  group('SyncSnapshotMessage', () {
    test('内容哈希不匹配时拒绝安装快照', () {
      final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'device-a');
      appendSettingsEvents(ledger, 3);
      final snapshot = ledger.projection.snapshot();
      final json = SyncSnapshotMessage(
        sessionId: 'session-1',
        snapshot: snapshot,
      ).toJson();
      json['content_hash'] = 'bad-hash';

      expect(
        () => SyncSnapshotMessage.fromJson(json),
        throwsA(
          isA<SyncException>().having(
            (error) => error.code,
            'code',
            SyncErrorCode.snapshotHashMismatch,
          ),
        ),
      );
    });

    test('不支持的快照 schema 版本被明确拒绝', () {
      final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'device-a');
      appendSettingsEvents(ledger, 1);
      final json = SyncSnapshotMessage(
        sessionId: 'session-1',
        snapshot: ledger.projection.snapshot(),
      ).toJson();
      final snapshotJson = Map<String, Object?>.from(json['snapshot']! as Map);
      snapshotJson['schema_version'] = 99;
      json['snapshot'] = snapshotJson;

      expect(
        () => SyncSnapshotMessage.fromJson(json),
        throwsA(
          isA<SyncException>().having(
            (error) => error.code,
            'code',
            SyncErrorCode.snapshotSchemaUnsupported,
          ),
        ),
      );
    });

    test('schema_version 9 的快照同样被拒绝', () {
      final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'device-a');
      appendSettingsEvents(ledger, 1);
      final json = SyncSnapshotMessage(
        sessionId: 'session-1',
        snapshot: ledger.projection.snapshot(),
      ).toJson();
      final snapshotJson = Map<String, Object?>.from(json['snapshot']! as Map);
      snapshotJson['schema_version'] = 9;
      json['snapshot'] = snapshotJson;

      expect(
        () => SyncSnapshotMessage.fromJson(json),
        throwsA(
          isA<SyncException>().having(
            (error) => error.code,
            'code',
            SyncErrorCode.snapshotSchemaUnsupported,
          ),
        ),
      );
    });

    test('schema_version 10 的快照同样被拒绝', () {
      final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'device-a');
      appendSettingsEvents(ledger, 1);
      final json = SyncSnapshotMessage(
        sessionId: 'session-1',
        snapshot: ledger.projection.snapshot(),
      ).toJson();
      final snapshotJson = Map<String, Object?>.from(json['snapshot']! as Map);
      snapshotJson['schema_version'] = 10;
      json['snapshot'] = snapshotJson;

      expect(
        () => SyncSnapshotMessage.fromJson(json),
        throwsA(
          isA<SyncException>().having(
            (error) => error.code,
            'code',
            SyncErrorCode.snapshotSchemaUnsupported,
          ),
        ),
      );
    });

    test('schema_version 11（旧版本）的快照同样被拒绝', () {
      final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'device-a');
      appendSettingsEvents(ledger, 1);
      final json = SyncSnapshotMessage(
        sessionId: 'session-1',
        snapshot: ledger.projection.snapshot(),
      ).toJson();
      final snapshotJson = Map<String, Object?>.from(json['snapshot']! as Map);
      snapshotJson['schema_version'] = 11;
      json['snapshot'] = snapshotJson;

      expect(
        () => SyncSnapshotMessage.fromJson(json),
        throwsA(
          isA<SyncException>().having(
            (error) => error.code,
            'code',
            SyncErrorCode.snapshotSchemaUnsupported,
          ),
        ),
      );
    });

    test('schema_version 12（当前版本）的快照可正常解析', () {
      final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'device-a');
      appendSettingsEvents(ledger, 1);
      final json = SyncSnapshotMessage(
        sessionId: 'session-1',
        snapshot: ledger.projection.snapshot(),
      ).toJson();
      final snapshotJson = json['snapshot']! as Map;
      expect(
        snapshotJson['schema_version'],
        LedgerProjectionSnapshot.currentSchemaVersion,
      );
      expect(LedgerProjectionSnapshot.currentSchemaVersion, 12);
      expect(() => SyncSnapshotMessage.fromJson(json), returnsNormally);
    });
  });

  group('SyncSnapshotPolicy', () {
    test('空对端默认触发快照', () {
      final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'device-a');
      appendSettingsEvents(ledger, 2);

      expect(
        const SyncSnapshotPolicy().shouldSendSnapshot(
          ledger: ledger,
          peerVector: const <String, int>{},
          peerWatermark: null,
        ),
        isTrue,
      );
    });

    test('落后事件数超过阈值触发快照', () {
      final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'device-a');
      appendSettingsEvents(ledger, 10);

      expect(
        const SyncSnapshotPolicy(
          snapshotEventThreshold: 3,
          snapshotOnEmptyPeer: false,
        ).shouldSendSnapshot(
          ledger: ledger,
          peerVector: const <String, int>{'device-a': 5},
          peerWatermark: null,
        ),
        isTrue,
      );
    });

    test('禁用策略不发送快照', () {
      final ledger = MemorySyncLedger(storeId: 'store-1', deviceId: 'device-a');
      appendSettingsEvents(ledger, 10);

      expect(
        SyncSnapshotPolicy.disabled.shouldSendSnapshot(
          ledger: ledger,
          peerVector: const <String, int>{},
          peerWatermark: null,
        ),
        isFalse,
      );
    });
  });

  group('旧端解码器注入 seam', () {
    test(
      'validateIncomingEvents 以 decodeEvent 拒绝 stock.unit.deleted 为 unsupportedEventType',
      () {
        final created = buildStockUnitCreatedEvent(
          deviceId: 'device-a',
          seq: 1,
          order: 1,
          stockUnitId: 'su-1',
        );
        final deleted = buildStockUnitDeletedEvent(
          deviceId: 'device-a',
          seq: 2,
          order: 2,
          stockUnitId: 'su-1',
        );

        final result = validateIncomingEvents(
          <Map<String, Object?>>[created.toJson(), deleted.toJson()],
          storeId: 'store-1',
          decodeEvent: decodeAsLegacyPeer,
        );

        expect(result.accepted.map((event) => event.eventId), <String>[
          created.eventId,
        ]);
        expect(result.rejected, hasLength(1));
        expect(result.rejected.single.eventId, deleted.eventId);
        expect(
          result.rejected.single.code,
          SyncErrorCode.unsupportedEventType.wireName,
        );

        final projection = LedgerProjection.rebuild(result.accepted);
        expect(projection.stockUnits.stockUnit('su-1'), isNotNull);
        expect(projection.stockUnits.isDeleted('su-1'), isFalse);
        expect(projection.stockUnits.deletedStockUnits, isEmpty);
      },
    );

    test(
      'decodeSyncEvents 以 decodeEvent 抛 SyncException unsupportedEventType',
      () {
        final created = buildStockUnitCreatedEvent(
          deviceId: 'device-a',
          seq: 1,
          order: 1,
          stockUnitId: 'su-1',
        );
        final deleted = buildStockUnitDeletedEvent(
          deviceId: 'device-a',
          seq: 2,
          order: 2,
          stockUnitId: 'su-1',
        );

        expect(
          () => decodeSyncEvents(<Map<String, Object?>>[
            created.toJson(),
            deleted.toJson(),
          ], decodeEvent: decodeAsLegacyPeer),
          throwsA(
            isA<SyncException>().having(
              (error) => error.code,
              'code',
              SyncErrorCode.unsupportedEventType,
            ),
          ),
        );
      },
    );

    test('默认 decodeEvent 行为不变：stock.unit.deleted 正常解码', () {
      final created = buildStockUnitCreatedEvent(
        deviceId: 'device-a',
        seq: 1,
        order: 1,
        stockUnitId: 'su-1',
      );
      final deleted = buildStockUnitDeletedEvent(
        deviceId: 'device-a',
        seq: 2,
        order: 2,
        stockUnitId: 'su-1',
      );

      final result = validateIncomingEvents(<Map<String, Object?>>[
        created.toJson(),
        deleted.toJson(),
      ], storeId: 'store-1');

      expect(result.accepted, hasLength(2));
      expect(result.rejected, isEmpty);
    });
  });
}

LedgerEvent decodeAsLegacyPeer(Map<String, Object?> raw) {
  if (raw['type'] == 'stock.unit.deleted') {
    throw UnknownEventTypeException('stock.unit.deleted');
  }
  return LedgerEvent.fromJson(raw);
}
