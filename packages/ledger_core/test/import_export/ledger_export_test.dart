import 'dart:convert';

import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import 'import_export_support.dart';

void main() {
  group('账本导出', () {
    test('全量导出生成 manifest、版本向量与 SHA-256 内容哈希', () {
      final events = buildDemoEvents();
      final exportedAt = DateTime.utc(2026, 2, 2, 9, 30);
      final bundle = LedgerExporter(
        storeId: 'store-1',
        deviceId: 'device-a',
      ).export(events, exportedAt: exportedAt);

      expect(bundle.manifest.storeId, 'store-1');
      expect(bundle.manifest.deviceId, 'device-a');
      expect(bundle.manifest.exportedAt, exportedAt);
      expect(bundle.manifest.eventCount, events.length);
      expect(bundle.manifest.vector, <String, int>{
        'device-a': 3,
        'device-b': 2,
      });
      expect(bundle.manifest.rangeFrom, isNull);
      expect(bundle.manifest.rangeTo, isNull);
      expect(
        bundle.manifest.contentHash,
        computeLedgerExportContentHash(bundle.events),
      );
      expect(bundle.manifest.contentHash, startsWith('sha256:'));
      expect(bundle.manifest.contentHash, hasLength('sha256:'.length + 64));

      final decoded = LedgerExportBundle.fromJson(
        jsonDecode(bundle.encode()) as Map<String, Object?>,
      )..decodeEvents();
      expect(decoded.toJson(), equals(bundle.toJson()));
      expect(
        decoded.decodeEvents().map((event) => event.eventId),
        events.map((event) => event.eventId),
      );
    });

    test('按 occurred_at 时间范围导出，两端为闭区间', () {
      final events = buildDemoEvents();
      final from = DateTime.utc(2026, 2, 1, 8, 1);
      final to = DateTime.utc(2026, 2, 1, 8, 3);
      final bundle = LedgerExporter(
        storeId: 'store-1',
      ).export(events, from: from, to: to);

      expect(bundle.decodeEvents().map((event) => event.eventId), <String>[
        eventIdFor(2),
        eventIdFor(3),
        eventIdFor(4),
      ]);
      expect(bundle.manifest.eventCount, 3);
      expect(bundle.manifest.rangeFrom, from);
      expect(bundle.manifest.rangeTo, to);
      expect(bundle.manifest.vector, <String, int>{
        'device-a': 3,
        'device-b': 1,
      });
    });

    test('from 晚于 to 时拒绝导出', () {
      expect(
        () => LedgerExporter(storeId: 'store-1').export(
          buildDemoEvents(),
          from: DateTime.utc(2026, 2, 2),
          to: DateTime.utc(2026, 2, 1),
        ),
        throwsArgumentError,
      );
    });

    test('拒绝不属于导出店铺的事件', () {
      final foreign = buildEvent(
        ordinal: 90,
        storeId: 'store-2',
        seq: 1,
        payload: movementPayload(90),
        occurredAt: DateTime.utc(2026, 2, 1, 9),
      );
      expect(
        () => LedgerExporter(
          storeId: 'store-1',
        ).export(<LedgerEvent>[...buildDemoEvents(), foreign]),
        throwsA(isA<LedgerExportException>()),
      );
    });

    test('事件乱序或重复输入时导出结果确定', () {
      final events = buildDemoEvents();
      final exporter = LedgerExporter(storeId: 'store-1');
      final canonical = exporter.export(events);
      final shuffled = exporter.export(<LedgerEvent>[
        ...events.reversed,
        ...events.take(2),
      ]);

      expect(shuffled.events, equals(canonical.events));
      expect(shuffled.manifest.contentHash, canonical.manifest.contentHash);
      expect(shuffled.manifest.vector, canonical.manifest.vector);
    });

    test('事件内容被篡改后解析导出包失败', () {
      final bundle = LedgerExporter(
        storeId: 'store-1',
      ).export(buildDemoEvents());
      final json = jsonDecode(bundle.encode()) as Map<String, Object?>;
      final events = json['events']! as List<Object?>;
      final first = Map<String, Object?>.from(events.first! as Map);
      final payload = Map<String, Object?>.from(first['payload']! as Map);
      payload['initial_price'] = 999;
      first['payload'] = payload;
      events[0] = first;

      expect(
        () => LedgerExportBundle.fromJson(json),
        throwsA(isA<LedgerExportException>()),
      );
    });

    test('manifest event_count 与实际事件数不符时解析失败', () {
      final bundle = LedgerExporter(
        storeId: 'store-1',
      ).export(buildDemoEvents());
      final json = jsonDecode(bundle.encode()) as Map<String, Object?>;
      final manifest = Map<String, Object?>.from(json['manifest']! as Map);
      manifest['event_count'] = 999;
      json['manifest'] = manifest;

      expect(
        () => LedgerExportBundle.fromJson(json),
        throwsA(isA<LedgerExportException>()),
      );
    });
  });
}
