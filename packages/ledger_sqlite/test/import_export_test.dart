import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Map<String, Object?> _movementPayload(int index) => <String, Object?>{
  'movement_id': 'movement-$index',
  'stock_unit_id': 'product-1',
  'direction': 'in',
  'qty': index + 1,
  'reason': 'test',
  'reference': 'ref-$index',
};

String _projectionFingerprint(List<LedgerEvent> events) =>
    LedgerProjection.rebuild(events).snapshot().contentHash;

void main() {
  late SqliteEventStore source;
  late SqliteEventStore target;

  setUp(() {
    source = SqliteEventStore(sqlite3.openInMemory());
    target = SqliteEventStore(sqlite3.openInMemory());
  });

  tearDown(() {
    source.close();
    target.close();
  });

  test('导出包导入 SQLite 空库可完整恢复账本，且重复导入幂等', () {
    for (var index = 0; index < 6; index++) {
      source.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'stock.moved',
        payload: _movementPayload(index),
      );
    }
    final bundle = LedgerExporter(
      storeId: 'store-1',
      deviceId: 'device-a',
    ).export(source.eventsByHlc(limit: 1000));
    final importer = LedgerImporter(
      target: target,
      batchRecorder: target,
      expectedStoreId: 'store-1',
    );

    final first = importer.import(bundle);

    expect(first.totalEvents, 6);
    expect(first.importedEvents, 6);
    expect(first.duplicateEvents, 0);
    expect(first.complete, isTrue);
    expect(first.batchRecorded, isTrue);
    expect(target.count(), 6);
    expect(target.currentVector(), <String, int>{'device-a': 6});
    expect(
      _projectionFingerprint(target.eventsByHlc(limit: 1000)),
      _projectionFingerprint(source.eventsByHlc(limit: 1000)),
    );

    final second = importer.import(bundle);

    expect(second.importedEvents, 0);
    expect(second.duplicateEvents, 6);
    expect(second.complete, isTrue);
    expect(second.batchRecorded, isFalse);
    expect(target.count(), 6);

    final batches = target.importBatches();
    expect(batches, hasLength(1));
    expect(batches.single.batchId, first.batchId);
    expect(batches.single.source, 'ledger-export:device-a');
    expect(batches.single.eventCount, 6);
    expect(batches.single.duplicateCount, 0);
    expect(batches.single.contentHash, bundle.manifest.contentHash);
  });

  test('导入报告保留目标库的 (device_id, seq) 冲突事件', () {
    target.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(99),
    );
    for (var index = 0; index < 3; index++) {
      source.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'stock.moved',
        payload: _movementPayload(index),
      );
    }
    final bundle = LedgerExporter(
      storeId: 'store-1',
      deviceId: 'device-a',
    ).export(source.eventsByHlc(limit: 1000));

    final report = LedgerImporter(target: target).import(bundle);

    expect(report.totalEvents, 3);
    expect(report.importedEvents, 2);
    expect(report.conflictEvents, 1);
    expect(report.complete, isFalse);
    expect(report.conflicts.single.deviceId, 'device-a');
    expect(report.conflicts.single.seq, 1);
    expect(target.count(), 3);
  });

  test('导入会拒绝不属于本地店铺的导出包', () {
    source.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );
    final bundle = LedgerExporter(
      storeId: 'store-1',
    ).export(source.eventsByHlc(limit: 1000));

    expect(
      () => LedgerImporter(
        target: target,
        expectedStoreId: 'store-2',
      ).import(bundle),
      throwsA(isA<ImportStoreMismatchException>()),
    );
    expect(target.count(), 0);
  });

  test('导入到空库会采纳 manifest 的 store_id 并可继续导出', () {
    for (var index = 0; index < 3; index++) {
      source.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'stock.moved',
        payload: _movementPayload(index),
      );
    }
    final bundle = LedgerExporter(
      storeId: 'store-1',
      deviceId: 'device-a',
    ).export(source.eventsByHlc(limit: 1000));

    expect(target.storeId, isNull);
    final report = LedgerImporter(target: target).import(bundle);

    expect(report.complete, isTrue);
    expect(target.storeId, 'store-1');
    // 恢复后继续追加本地事件，再次导出不应因店铺不一致失败。
    target.appendNew(
      storeId: target.storeId!,
      deviceId: 'device-b',
      type: 'stock.moved',
      payload: _movementPayload(10),
    );
    final second = LedgerExporter(
      storeId: target.storeId!,
      deviceId: 'device-b',
    ).export(target.eventsByHlc(limit: 1000));
    expect(second.events, hasLength(4));
  });

  test('导入到已有其他店铺的库直接拒绝', () {
    target.setMeta('store_id', 'store-2');
    source.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );
    final bundle = LedgerExporter(
      storeId: 'store-1',
    ).export(source.eventsByHlc(limit: 1000));

    expect(
      () => LedgerImporter(target: target).import(bundle),
      throwsA(isA<ImportStoreMismatchException>()),
    );
    expect(target.count(), 0);
  });

  test('同 event_id 不同内容的导入记为冲突且不覆盖原事件', () {
    final original = source.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );
    final bundle = LedgerExporter(
      storeId: 'store-1',
      deviceId: 'device-a',
    ).export(<LedgerEvent>[original]);
    LedgerImporter(target: target).import(bundle);

    final modifiedJson = original.toJson();
    modifiedJson['payload'] = <String, Object?>{
      ..._movementPayload(0),
      'qty': 999,
    };
    final modified = LedgerEvent.fromJson(modifiedJson);
    final conflicting = LedgerExportBundle.create(
      storeId: 'store-1',
      deviceId: 'device-a',
      events: <LedgerEvent>[modified],
    );

    final report = LedgerImporter(target: target).import(conflicting);

    expect(report.conflictEvents, 1);
    expect(report.duplicateEvents, 0);
    expect(report.conflicts.single.existingSource, 'content_mismatch');
    expect(report.conflicts.single.incomingEventId, original.eventId);
    expect(target.count(), 1);
    final stored = target.eventsByHlc(limit: 10).single;
    expect(stored.payload['qty'], 1);
  });
}
