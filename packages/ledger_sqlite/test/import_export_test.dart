import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Map<String, Object?> _movementPayload(int index) => <String, Object?>{
  'movement_id': 'movement-$index',
  'product_id': 'product-1',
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
}
