import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';

class _FakeBackupFileService implements BackupFileService {
  final Map<String, String> files = <String, String>{};
  String? nextImportPath;

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    final path = '/fake/$suggestedName';
    files[path] = content;
    return path;
  }

  @override
  Future<String> saveExportToPath(String path, String content) async {
    files[path] = content;
    return path;
  }

  @override
  Future<String?> pickImportFile() async => nextImportPath;

  @override
  Future<String> readFile(String path) async {
    final content = files[path];
    if (content == null) {
      throw StateError('missing fake file $path');
    }
    return content;
  }

  @override
  Future<List<RecentBackupFile>> listRecentBackups() async =>
      const <RecentBackupFile>[];

  @override
  Future<void> shareFile(String path) async {}
}

Map<String, Object?> _movementPayload(int index) => <String, Object?>{
  'movement_id': 'movement-$index',
  'stock_unit_id': 'stock-unit-1',
  'direction': 'in',
  'qty': index + 1,
  'reason': 'test',
  'reference': 'ref-$index',
};

Map<String, Object?> _shiftPayload({String shiftId = 'shift-1'}) =>
    <String, Object?>{
      'shift_id': shiftId,
      'operator_id': 'operator-1',
      'opening_cash': 200.0,
    };

Map<String, Object?> _salePayload({String saleId = 'sale-1'}) =>
    <String, Object?>{
      'sale_id': saleId,
      'lines': <Object?>[
        <String, Object?>{
          'stock_unit_id': 'su-1',
          'sku': 'SKU-1',
          'name': '可乐',
          'qty': 1,
          'unit_price': 3.5,
          'discount': 0,
        },
      ],
      'payments': <Object?>[
        <String, Object?>{'method': 'cash', 'amount': 3.5},
      ],
      'total': 3.5,
      'operator_id': 'operator-1',
      'shift_id': 'shift-1',
    };

Map<String, Object?> _stockUnitCreatedPayload({
  String stockUnitId = 'su-1',
  String name = '测试商品',
  String category = '饮料',
  String barcode = '6901234567890',
  String unit = '瓶',
  int priceCents = 350,
  String operatorId = 'operator-1',
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'name': name,
  'category': category,
  'barcode': barcode,
  'unit': unit,
  'price_cents': priceCents,
  'operator_id': operatorId,
};

Map<String, Object?> _stockUnitGroupJoinedPayload({
  required String stockUnitId,
  String groupId = 'group-1',
  String operatorId = 'operator-1',
}) => <String, Object?>{
  'stock_unit_id': stockUnitId,
  'group_id': groupId,
  'operator_id': operatorId,
};

Map<String, Object?> _stockUnitPairCreatedPayload({
  String pairId = 'pair-1',
  String sourceStockUnitId = 'su-2',
  String targetStockUnitId = 'su-1',
  String operatorId = 'operator-1',
}) => <String, Object?>{
  'pair_id': pairId,
  'source_stock_unit_id': sourceStockUnitId,
  'target_stock_unit_id': targetStockUnitId,
  'operator_id': operatorId,
};

Map<String, Object?> _stockUnpackedPayload({
  String unpackId = 'unpack-1',
  String sourceStockUnitId = 'su-2',
  String targetStockUnitId = 'su-1',
  int actualQty = 3,
  String operatorId = 'operator-1',
  String authorizedBy = 'mgr-1',
  String? note,
}) => <String, Object?>{
  'unpack_id': unpackId,
  'source_stock_unit_id': sourceStockUnitId,
  'target_stock_unit_id': targetStockUnitId,
  'actual_qty': actualQty,
  'operator_id': operatorId,
  'authorized_by': authorizedBy,
  'note': ?note,
};

Future<String> _exportStoreOneBackup(_FakeBackupFileService fileService) async {
  final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
  addTearDown(sourceStore.database.dispose);
  sourceStore.setMeta('store_id', 'store-1');
  sourceStore.setMeta('device_id', 'device-a');
  sourceStore.appendNew(
    storeId: 'store-1',
    deviceId: 'device-a',
    type: 'stock.unit.created',
    payload: _stockUnitCreatedPayload(),
  );
  final exported = await BackupService(
    eventStore: sourceStore,
    fileService: fileService,
  ).export();
  return exported.filePath;
}

void main() {
  test('导出→导入空库恢复 store_id→追加→再次导出/导入闭环', () async {
    final fileService = _FakeBackupFileService();
    var clockValue = DateTime.utc(2026, 6, 1, 8);
    DateTime clock() {
      final value = clockValue;
      clockValue = clockValue.add(const Duration(seconds: 1));
      return value;
    }

    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.database.dispose);
    sourceStore.setMeta('store_id', 'store-1');
    sourceStore.setMeta('device_id', 'device-a');
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: <String, Object?>{
        'barcode': 'SKU-1',
        'stock_unit_id': 'stock-unit-1',
        'name': '可乐',
        'category': '饮料',
        'unit': '瓶',
        'price_cents': 350,
        'operator_id': 'operator-1',
      },
    );
    for (var index = 0; index < 2; index++) {
      sourceStore.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'stock.moved',
        payload: _movementPayload(index),
      );
    }

    final sourceBackup = BackupService(
      eventStore: sourceStore,
      fileService: fileService,
      clock: clock,
    );
    final exported = await sourceBackup.export();
    expect(exported.eventCount, 3);
    expect(exported.filePath, contains('wang_pu_tong_backup_'));
    expect(fileService.files, contains(exported.filePath));

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    final targetBackup = BackupService(
      eventStore: targetStore,
      fileService: fileService,
      clock: clock,
    );
    fileService.nextImportPath = exported.filePath;
    final report = await targetBackup.importFromFile();

    expect(report.importedEvents, 3);
    expect(report.complete, isTrue);
    expect(report.isFullBackup, isTrue);
    expect(report.isRangeExport, isFalse);
    expect(report.rangeFrom, isNull);
    expect(report.rangeTo, isNull);
    expect(targetStore.meta('store_id'), 'store-1');
    expect(targetStore.count(), 3);

    // 换机后继续追加本地事件，并以恢复后的 store_id 再次导出/导入。
    targetStore.appendNew(
      storeId: targetStore.meta('store_id')!,
      deviceId: 'device-b',
      type: 'stock.moved',
      payload: _movementPayload(10),
    );
    final secondExport = await targetBackup.export();
    expect(secondExport.eventCount, 4);

    final thirdStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(thirdStore.database.dispose);
    final thirdBackup = BackupService(
      eventStore: thirdStore,
      fileService: fileService,
      clock: clock,
    );
    fileService.nextImportPath = secondExport.filePath;
    final secondReport = await thirdBackup.importFromFile();
    expect(secondReport.importedEvents, 4);
    expect(thirdStore.meta('store_id'), 'store-1');
    expect(thirdStore.count(), 4);
  });

  test('时间范围导出只包含范围内事件并标注审计用途', () async {
    final fileService = _FakeBackupFileService();
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
      now: DateTime.utc(2026, 1, 1),
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(1),
      now: DateTime.utc(2026, 6, 1),
    );

    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 2),
    );
    final result = await service.export(
      from: DateTime.utc(2026, 5, 1),
      to: DateTime.utc(2026, 7, 1),
    );
    expect(result.eventCount, 1);
    expect(result.from, isNotNull);
    expect(result.to, isNotNull);
  });

  test('按时间范围导出的包在导入端被硬性拒绝且账本不变', () async {
    final fileService = _FakeBackupFileService();
    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.database.dispose);
    sourceStore.setMeta('store_id', 'store-1');
    sourceStore.setMeta('device_id', 'device-a');
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
      now: DateTime.utc(2026, 5, 1),
    );
    final sourceBackup = BackupService(
      eventStore: sourceStore,
      fileService: fileService,
    );
    final exported = await sourceBackup.export(
      from: DateTime.utc(2026, 5, 1),
      to: DateTime.utc(2026, 5, 31),
    );

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    final targetBackup = BackupService(
      eventStore: targetStore,
      fileService: fileService,
    );
    fileService.nextImportPath = exported.filePath;

    await expectLater(
      targetBackup.importFromFile(),
      throwsA(
        predicate<BackupException>(
          (BackupException error) =>
              error.message == '审计导出（不可恢复）仅用于审计与人工核对，不得作为恢复包导入',
        ),
      ),
    );
    // 直接导入文本路径同样被拒绝。
    await expectLater(
      targetBackup.importContent(fileService.files[exported.filePath]!),
      throwsA(
        predicate<BackupException>(
          (BackupException error) =>
              error.message == '审计导出（不可恢复）仅用于审计与人工核对，不得作为恢复包导入',
        ),
      ),
    );
    expect(targetStore.count(), 0);
    expect(targetStore.meta('store_id'), isNull);
    expect(targetStore.importBatches(), isEmpty);
  });

  test('非空占位账本导入其他店铺备份被拒绝且账本不变', () async {
    final fileService = _FakeBackupFileService();
    final backupPath = await _exportStoreOneBackup(fileService);

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('store_id', BackupService.placeholderStoreId);
    targetStore.appendNew(
      storeId: BackupService.placeholderStoreId,
      deviceId: 'device-b',
      type: 'stock.unit.created',
      payload: _stockUnitCreatedPayload(
        stockUnitId: 'local-su-1',
        barcode: 'SKU-local',
      ),
    );

    final service = BackupService(
      eventStore: targetStore,
      fileService: fileService,
    );
    fileService.nextImportPath = backupPath;

    await expectLater(
      service.importFromFile(),
      throwsA(
        predicate<BackupException>(
          (BackupException error) =>
              error.message.contains('已有') &&
              error.message.contains('1 条') &&
              error.message.contains('store-1'),
        ),
      ),
    );
    expect(targetStore.meta('store_id'), BackupService.placeholderStoreId);
    expect(targetStore.count(), 1);
    expect(targetStore.importBatches(), isEmpty);
  });

  test('导入失败时恢复原始占位 store_id', () async {
    final fileService = _FakeBackupFileService();
    final backupPath = await _exportStoreOneBackup(fileService);

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('store_id', BackupService.placeholderStoreId);
    targetStore.database.execute(
      'CREATE TRIGGER fail_import BEFORE INSERT ON events '
      'BEGIN SELECT RAISE(ABORT, "forced"); END;',
    );
    addTearDown(() {
      targetStore.database.execute('DROP TRIGGER IF EXISTS fail_import');
    });

    final service = BackupService(
      eventStore: targetStore,
      fileService: fileService,
    );
    fileService.nextImportPath = backupPath;

    await expectLater(service.importFromFile(), throwsA(anything));
    expect(targetStore.meta('store_id'), BackupService.placeholderStoreId);
    expect(targetStore.count(), 0);
  });

  test('已配置同店的非空账本可追加导入', () async {
    final fileService = _FakeBackupFileService();
    final backupPath = await _exportStoreOneBackup(fileService);

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    targetStore.setMeta('store_id', 'store-1');
    targetStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-b',
      type: 'stock.unit.created',
      payload: _stockUnitCreatedPayload(
        stockUnitId: 'local-su-1',
        barcode: 'SKU-local',
      ),
    );

    final service = BackupService(
      eventStore: targetStore,
      fileService: fileService,
    );
    fileService.nextImportPath = backupPath;

    final report = await service.importFromFile();
    expect(report.importedEvents, 1);
    expect(targetStore.meta('store_id'), 'store-1');
    expect(targetStore.count(), 2);
  });

  test('口令加密导出后文件不含明文，正确口令可导入恢复', () async {
    final fileService = _FakeBackupFileService();
    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.database.dispose);
    sourceStore.setMeta('store_id', 'store-1');
    sourceStore.setMeta('device_id', 'device-a');
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitCreatedPayload(),
    );
    final exported = await BackupService(
      eventStore: sourceStore,
      fileService: fileService,
    ).export(passphrase: 'strong-pass-1');

    expect(exported.encrypted, isTrue);
    final String content = fileService.files[exported.filePath]!;
    expect(isEncryptedBackupContent(content), isTrue);
    expect(content, isNot(contains('store-1')));
    expect(content, isNot(contains('"stock_unit_id"')));

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    final targetService = BackupService(
      eventStore: targetStore,
      fileService: fileService,
    );
    fileService.nextImportPath = exported.filePath;
    final report = await targetService.importFromFile(
      passphrase: 'strong-pass-1',
    );

    expect(report.importedEvents, 1);
    expect(report.complete, isTrue);
    expect(targetStore.meta('store_id'), 'store-1');
    expect(targetStore.count(), 1);
  });

  test('加密备份缺口令或口令错误被拒绝且账本不变', () async {
    final fileService = _FakeBackupFileService();
    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.database.dispose);
    sourceStore.setMeta('store_id', 'store-1');
    sourceStore.setMeta('device_id', 'device-a');
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitCreatedPayload(),
    );
    final exported = await BackupService(
      eventStore: sourceStore,
      fileService: fileService,
    ).export(passphrase: 'strong-pass-1');

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    final targetService = BackupService(
      eventStore: targetStore,
      fileService: fileService,
    );
    fileService.nextImportPath = exported.filePath;

    await expectLater(
      targetService.importFromFile(),
      throwsA(
        predicate<BackupException>(
          (BackupException error) => error.message.contains('已加密'),
        ),
      ),
    );
    await expectLater(
      targetService.importFromFile(passphrase: 'wrong-pass'),
      throwsA(
        predicate<BackupException>(
          (BackupException error) => error.message.contains('备份密码错误'),
        ),
      ),
    );
    expect(targetStore.count(), 0);
    expect(targetStore.meta('store_id'), isNull);
  });

  test('导出结果按投影统计商品、订单与班次业务数量', () async {
    final fileService = _FakeBackupFileService();
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitCreatedPayload(stockUnitId: 'su-1', barcode: 'SKU-1'),
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitCreatedPayload(stockUnitId: 'su-2', barcode: 'SKU-2'),
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'shift.opened',
      payload: _shiftPayload(),
    );
    for (var index = 1; index <= 3; index++) {
      store.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'sale.committed',
        payload: _salePayload(saleId: 'sale-$index'),
      );
    }

    final exported = await BackupService(
      eventStore: store,
      fileService: fileService,
    ).export();

    expect(exported.eventCount, 6);
    expect(exported.productCount, 2);
    expect(exported.orderCount, 3);
    expect(exported.shiftCount, 1);
  });

  test('按时间范围导出含拆箱/配对事件的局部区间不抛错且不统计业务数量', () async {
    final fileService = _FakeBackupFileService();
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final DateTime early = DateTime.utc(2026, 1, 1);
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitCreatedPayload(
        stockUnitId: 'su-1',
        barcode: '6901234567890',
        unit: '瓶',
        priceCents: 350,
        operatorId: 'operator-1',
      ),
      now: early,
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitCreatedPayload(
        stockUnitId: 'su-2',
        barcode: '6901234567890',
        unit: '箱',
        priceCents: 3500,
        operatorId: 'operator-1',
      ),
      now: early,
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.group.joined',
      payload: _stockUnitGroupJoinedPayload(stockUnitId: 'su-1'),
      now: early,
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.group.joined',
      payload: _stockUnitGroupJoinedPayload(stockUnitId: 'su-2'),
      now: early,
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.pair.created',
      payload: _stockUnitPairCreatedPayload(
        pairId: 'pair-1',
        sourceStockUnitId: 'su-2',
        targetStockUnitId: 'su-1',
        operatorId: 'operator-1',
      ),
      now: early,
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unpacked',
      payload: _stockUnpackedPayload(
        unpackId: 'unpack-1',
        sourceStockUnitId: 'su-2',
        targetStockUnitId: 'su-1',
        actualQty: 3,
        operatorId: 'operator-1',
        authorizedBy: 'mgr-1',
      ),
      now: DateTime.utc(2026, 6, 1),
    );

    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 2),
    );

    final rangeResult = await service.export(
      from: DateTime.utc(2026, 5, 1),
      to: DateTime.utc(2026, 7, 1),
    );
    expect(rangeResult.eventCount, 1);
    expect(rangeResult.from, isNotNull);
    expect(rangeResult.to, isNotNull);
    expect(rangeResult.productCount, 0);
    expect(rangeResult.orderCount, 0);
    expect(rangeResult.shiftCount, 0);
    final Map<String, Object?> rangeBundle =
        jsonDecode(fileService.files[rangeResult.filePath]!)
            as Map<String, Object?>;
    final Map<String, Object?> rangeManifest = Map<String, Object?>.from(
      rangeBundle['manifest']! as Map,
    );
    expect(rangeManifest['range_from'], isNotNull);
    expect(rangeManifest['range_to'], isNotNull);

    final fullResult = await service.export();
    expect(fullResult.eventCount, 6);
    expect(fullResult.productCount, 2);
    expect(fullResult.orderCount, 0);
    expect(fullResult.shiftCount, 0);
  });

  test('全量导出投影抛错时在写文件前失败且不残留文件', () async {
    final fileService = _FakeBackupFileService();
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitCreatedPayload(
        stockUnitId: 'su-1',
        barcode: '6901234567890',
        unit: '瓶',
      ),
      now: DateTime.utc(2026, 1, 1),
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _stockUnitCreatedPayload(
        stockUnitId: 'su-2',
        barcode: '6901234567891',
        unit: '箱',
      ),
      now: DateTime.utc(2026, 1, 1),
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.pair.created',
      payload: _stockUnitPairCreatedPayload(
        pairId: 'pair-1',
        sourceStockUnitId: 'su-2',
        targetStockUnitId: 'su-1',
        operatorId: 'operator-1',
      ),
      now: DateTime.utc(2026, 1, 1),
    );

    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 2),
    );

    await expectLater(service.export(), throwsA(isA<StockUnitPairException>()));
    expect(fileService.files, isEmpty);
  });
}
