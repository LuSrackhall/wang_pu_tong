import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

import 'import_export_support.dart';

void main() {
  group('账本导入', () {
    test('空账本导入完整恢复事件与投影（换机恢复）', () {
      final source = buildDemoEvents();
      final bundle = LedgerExporter(
        storeId: 'store-1',
        deviceId: 'device-a',
      ).export(source, exportedAt: DateTime.utc(2026, 2, 2));
      final target = SimulatedLedger();
      final report = LedgerImporter(
        target: target,
        expectedStoreId: 'store-1',
      ).import(bundle, importedAt: DateTime.utc(2026, 2, 3));

      expect(report.totalEvents, source.length);
      expect(report.importedEvents, source.length);
      expect(report.duplicateEvents, 0);
      expect(report.conflictEvents, 0);
      expect(report.rejectedEvents, 0);
      expect(report.complete, isTrue);
      expect(target.length, source.length);
      expect(target.vector(), bundle.manifest.vector);
      expect(
        target.allEvents().map((event) => event.eventId),
        source.map((event) => event.eventId),
      );
      expect(
        projectionFingerprint(target.allEvents()),
        projectionFingerprint(source),
      );
    });

    test('同一批次导入两次不重复计账', () {
      final source = buildDemoEvents();
      final bundle = LedgerExporter(storeId: 'store-1').export(source);
      final target = SimulatedLedger();
      final importer = LedgerImporter(target: target);

      final first = importer.import(bundle);
      final fingerprintAfterFirst = projectionFingerprint(target.allEvents());
      final second = importer.import(bundle);

      expect(first.importedEvents, source.length);
      expect(first.duplicateEvents, 0);
      expect(second.importedEvents, 0);
      expect(second.duplicateEvents, source.length);
      expect(second.conflictEvents, 0);
      expect(second.rejectedEvents, 0);
      expect(second.complete, isTrue);
      expect(target.length, source.length);
      expect(projectionFingerprint(target.allEvents()), fingerprintAfterFirst);
      expect(
        projectionFingerprint(target.allEvents()),
        projectionFingerprint(source),
      );
    });

    test('导入报告列出目标账本中的 (device_id, seq) 冲突', () {
      final source = buildDemoEvents();
      final bundle = LedgerExporter(storeId: 'store-1').export(source);
      final target = SimulatedLedger();
      final conflicting = buildEvent(
        ordinal: 500,
        deviceId: 'device-a',
        seq: 3,
        payload: movementPayload(500),
        occurredAt: DateTime.utc(2026, 2, 1, 7),
      );
      target.append(conflicting);

      final report = LedgerImporter(target: target).import(bundle);

      expect(report.totalEvents, source.length);
      expect(report.importedEvents, source.length - 1);
      expect(report.conflictEvents, 1);
      expect(report.complete, isFalse);
      expect(report.conflicts.single.deviceId, 'device-a');
      expect(report.conflicts.single.seq, 3);
      expect(report.conflicts.single.existingEventId, eventIdFor(500));
      expect(report.conflicts.single.incomingEventId, eventIdFor(3));
      expect(report.conflicts.single.existingSource, 'target');
      expect(target.length, source.length);
    });

    test('同一导入批内重复占用 (device_id, seq) 记为 batch 冲突', () {
      final first = buildEvent(
        ordinal: 10,
        seq: 1,
        payload: movementPayload(10),
        occurredAt: DateTime.utc(2026, 2, 1, 8),
      );
      final second = buildEvent(
        ordinal: 11,
        seq: 1,
        payload: movementPayload(11),
        occurredAt: DateTime.utc(2026, 2, 1, 8, 0, 1),
      );
      final bundle = LedgerExporter(
        storeId: 'store-1',
      ).export(<LedgerEvent>[first, second]);

      final report = LedgerImporter(target: SimulatedLedger()).import(bundle);

      expect(report.importedEvents, 1);
      expect(report.conflictEvents, 1);
      expect(report.conflicts.single.existingSource, 'batch');
      expect(report.conflicts.single.existingEventId, eventIdFor(10));
      expect(report.conflicts.single.incomingEventId, eventIdFor(11));
    });

    test('拒绝跨店、超版本与损坏事件并列入报告', () {
      final template = buildDemoEvents().first.toJson();
      Map<String, Object?> variant({
        required String eventId,
        String storeId = 'store-1',
        int schemaVersion = 1,
        bool omitPayload = false,
      }) {
        final json = <String, Object?>{
          ...template,
          'event_id': eventId,
          'store_id': storeId,
          'schema_version': schemaVersion,
        };
        if (omitPayload) {
          json.remove('payload');
        }
        return json;
      }

      final events = <Map<String, Object?>>[
        variant(eventId: eventIdFor(100)),
        variant(eventId: eventIdFor(101), storeId: 'store-2'),
        variant(eventId: eventIdFor(102), schemaVersion: 99),
        variant(eventId: eventIdFor(103), omitPayload: true),
      ];
      final bundle = LedgerExportBundle.fromJson(<String, Object?>{
        'manifest': <String, Object?>{
          'format': ledgerExportFormat,
          'format_version': ledgerExportFormatVersion,
          'store_id': 'store-1',
          'device_id': 'device-a',
          'exported_at': '2026-02-02T00:00:00.000Z',
          'range_from': null,
          'range_to': null,
          'event_count': events.length,
          'content_hash': computeLedgerExportContentHash(events),
          'vector': <String, Object?>{'device-a': 1},
        },
        'events': events,
      });

      final target = SimulatedLedger();
      final report = LedgerImporter(target: target).import(bundle);

      expect(report.totalEvents, 4);
      expect(report.importedEvents, 1);
      expect(report.duplicateEvents, 0);
      expect(report.conflictEvents, 0);
      expect(report.rejectedEvents, 3);
      expect(report.complete, isFalse);
      expect(
        report.rejections.map((rejection) => rejection.reason),
        containsAll(<ImportRejectionReason>[
          ImportRejectionReason.foreignStore,
          ImportRejectionReason.unsupportedSchemaVersion,
          ImportRejectionReason.malformedEvent,
        ]),
      );
      expect(target.length, 1);
      expect(report.toJson()['rejected_events'], 3);
      expect(report.toJson()['complete'], isFalse);
    });

    test('本地店铺与导出店铺不一致时拒绝整包导入', () {
      final bundle = LedgerExporter(
        storeId: 'store-1',
      ).export(buildDemoEvents());
      expect(
        () => LedgerImporter(
          target: SimulatedLedger(),
          expectedStoreId: 'store-2',
        ).import(bundle),
        throwsA(isA<ImportStoreMismatchException>()),
      );
    });

    test('批次记录器收到可幂等重放的导入批次报告', () {
      final bundle = LedgerExporter(
        storeId: 'store-1',
        deviceId: 'device-a',
      ).export(buildDemoEvents());
      final recorder = _RecordingBatchRecorder();
      final importer = LedgerImporter(
        target: SimulatedLedger(),
        batchRecorder: recorder,
      );

      final first = importer.import(bundle, importedAt: DateTime.utc(2026, 3));
      final second = importer.import(bundle);

      expect(first.batchRecorded, isTrue);
      expect(second.batchRecorded, isFalse);
      expect(recorder.calls, hasLength(1));
      expect(recorder.calls.single.batchId, first.batchId);
      expect(recorder.calls.single.source, 'ledger-export:device-a');
      expect(recorder.calls.single.eventCount, bundle.manifest.eventCount);
      expect(recorder.calls.single.duplicateCount, 0);
      expect(recorder.calls.single.contentHash, bundle.manifest.contentHash);
      expect(first.batchId, startsWith('import-'));
      expect(second.batchId, first.batchId);
    });
  });
}

final class _RecordedBatch {
  const _RecordedBatch({
    required this.batchId,
    required this.source,
    required this.eventCount,
    required this.duplicateCount,
    required this.contentHash,
  });

  final String batchId;
  final String source;
  final int eventCount;
  final int duplicateCount;
  final String? contentHash;
}

final class _RecordingBatchRecorder implements ImportBatchRecorder {
  final List<_RecordedBatch> calls = <_RecordedBatch>[];

  @override
  bool recordImportBatch({
    required String batchId,
    required String source,
    required int eventCount,
    required int duplicateCount,
    String? contentHash,
    DateTime? importedAt,
  }) {
    if (calls.any((call) => call.batchId == batchId)) {
      return false;
    }
    calls.add(
      _RecordedBatch(
        batchId: batchId,
        source: source,
        eventCount: eventCount,
        duplicateCount: duplicateCount,
        contentHash: contentHash,
      ),
    );
    return true;
  }
}
