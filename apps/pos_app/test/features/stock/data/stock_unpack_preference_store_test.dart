import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/stock/data/stock_unpack_preference_store.dart';
import 'package:pos_app/features/stock/stock_unpack_page.dart';

class _BoundaryPrefStore implements StockUnpackPreferenceStore {
  bool throwOnWrite = false;
  Completer<void>? writeGate;
  bool writeStarted = false;
  int writeCalls = 0;

  @override
  Future<StockUnpackPreference?> read() async => null;

  @override
  Future<void> clear() async {}

  @override
  Future<void> write(StockUnpackPreference preference) async {
    writeCalls++;
    writeStarted = true;
    if (throwOnWrite) throw StateError('write failed');
    if (writeGate != null) await writeGate!.future;
  }
}

void main() {
  group('FileStockUnpackPreferenceStore', () {
    test('文件不存在时 read 返回 null', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp(
        'stock_unpack_pref_test',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final FileStockUnpackPreferenceStore s = FileStockUnpackPreferenceStore(
        directoryProvider: () async => tempDir,
      );
      expect(await s.read(), isNull);
    });

    test('写入后读取一致且落盘相对路径正确', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp(
        'stock_unpack_pref_test',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final FileStockUnpackPreferenceStore s = FileStockUnpackPreferenceStore(
        directoryProvider: () async => tempDir,
      );
      await s.write(
        const StockUnpackPreference(
          sourceStockUnitId: 's1',
          targetStockUnitId: 't1',
        ),
      );
      final StockUnpackPreference? read = await s.read();
      expect(read, isNotNull);
      expect(read!.sourceStockUnitId, 's1');
      expect(read.targetStockUnitId, 't1');
      final File file = File('${tempDir.path}/stock/unpack_preference.json');
      expect(file.existsSync(), isTrue);
      final Map<String, Object?> decoded =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      expect(decoded['source_stock_unit_id'], 's1');
      expect(
        FileStockUnpackPreferenceStore.relativePath,
        'stock/unpack_preference.json',
      );
    });

    test('损坏 JSON 文件 read 返回 null', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp(
        'stock_unpack_pref_test',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final FileStockUnpackPreferenceStore s = FileStockUnpackPreferenceStore(
        directoryProvider: () async => tempDir,
      );
      final File file = File('${tempDir.path}/stock/unpack_preference.json');
      file.createSync(recursive: true);
      file.writeAsStringSync('{broken');
      expect(await s.read(), isNull);
    });

    test('非 Map JSON read 返回 null', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp(
        'stock_unpack_pref_test',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final FileStockUnpackPreferenceStore s = FileStockUnpackPreferenceStore(
        directoryProvider: () async => tempDir,
      );
      final File file = File('${tempDir.path}/stock/unpack_preference.json');
      file.parent.createSync(recursive: true);
      for (final String content in <String>['[]', '"text"', '42', 'true']) {
        file.writeAsStringSync(content);
        expect(await s.read(), isNull);
      }
    });

    test('字段缺失或类型非 String 或空串返回 null', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp(
        'stock_unpack_pref_test',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final FileStockUnpackPreferenceStore s = FileStockUnpackPreferenceStore(
        directoryProvider: () async => tempDir,
      );
      final List<Map<String, Object?>> invalid = <Map<String, Object?>>[
        <String, Object?>{},
        <String, Object?>{'target_stock_unit_id': 't1'},
        <String, Object?>{'source_stock_unit_id': 's1'},
        <String, Object?>{
          'source_stock_unit_id': 1,
          'target_stock_unit_id': 't1',
        },
        <String, Object?>{
          'source_stock_unit_id': 's1',
          'target_stock_unit_id': 2,
        },
        <String, Object?>{
          'source_stock_unit_id': '',
          'target_stock_unit_id': 't1',
        },
        <String, Object?>{
          'source_stock_unit_id': 's1',
          'target_stock_unit_id': '',
        },
        <String, Object?>{
          'source_stock_unit_id': null,
          'target_stock_unit_id': 't1',
        },
      ];
      for (final Map<String, Object?> m in invalid) {
        expect(StockUnpackPreference.tryFromJson(m), isNull);
      }
      final File file = File('${tempDir.path}/stock/unpack_preference.json');
      file.parent.createSync(recursive: true);
      for (final Map<String, Object?> m in invalid.take(3)) {
        file.writeAsStringSync(jsonEncode(m));
        expect(await s.read(), isNull);
      }
      final StockUnpackPreference? valid = StockUnpackPreference.tryFromJson(
        <String, Object?>{
          'source_stock_unit_id': 's1',
          'target_stock_unit_id': 't1',
        },
      );
      expect(valid, isNotNull);
      expect(valid!.sourceStockUnitId, 's1');
      expect(valid.targetStockUnitId, 't1');
    });

    test('clear 删除文件且幂等', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp(
        'stock_unpack_pref_test',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final FileStockUnpackPreferenceStore s = FileStockUnpackPreferenceStore(
        directoryProvider: () async => tempDir,
      );
      await s.write(
        const StockUnpackPreference(
          sourceStockUnitId: 's1',
          targetStockUnitId: 't1',
        ),
      );
      final File file = File('${tempDir.path}/stock/unpack_preference.json');
      expect(file.existsSync(), isTrue);
      await s.clear();
      expect(file.existsSync(), isFalse);
      expect(await s.read(), isNull);
      await expectLater(s.clear(), completes);
    });

    test('目录获取失败与父路径被文件占用时 write/clear/read 均不抛错', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp(
        'stock_unpack_pref_test',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final FileStockUnpackPreferenceStore s1 = FileStockUnpackPreferenceStore(
        directoryProvider: () async => throw FileSystemException('dir failed'),
      );
      await expectLater(
        s1.write(
          const StockUnpackPreference(
            sourceStockUnitId: 'a',
            targetStockUnitId: 'b',
          ),
        ),
        completes,
      );
      await expectLater(s1.clear(), completes);
      expect(await s1.read(), isNull);

      File('${tempDir.path}/blocker').writeAsStringSync('x');
      final FileStockUnpackPreferenceStore s2 = FileStockUnpackPreferenceStore(
        directoryProvider: () async => Directory('${tempDir.path}/blocker'),
      );
      await expectLater(
        s2.write(
          const StockUnpackPreference(
            sourceStockUnitId: 'a',
            targetStockUnitId: 'b',
          ),
        ),
        completes,
      );
      await expectLater(s2.clear(), completes);
      expect(await s2.read(), isNull);

      final FileStockUnpackPreferenceStore s3 = FileStockUnpackPreferenceStore(
        directoryProvider: () async =>
            throw StateError('MissingPluginException'),
      );
      await expectLater(
        s3.write(
          const StockUnpackPreference(
            sourceStockUnitId: 'a',
            targetStockUnitId: 'b',
          ),
        ),
        completes,
      );
      await expectLater(s3.clear(), completes);
      expect(await s3.read(), isNull);
    });
  });

  group('StockUnpackPage 偏好写入边界', () {
    late SqliteEventStore store;
    late StockRepository stock;

    setUp(() {
      store = SqliteEventStore(openInMemoryLedgerDatabase());
      store.setMeta(CheckoutPermissions.managerPinMetaKey, '8888');
      stock = StockRepository(
        eventStore: store,
        projectionStore: SqliteProjectionStore(store),
        storeId: 'store-test',
        deviceId: 'device-test',
        clock: () => DateTime.utc(2026, 1, 2, 3, 4),
      );
    });

    tearDown(() {
      store.database.dispose();
    });

    ({StockUnitRecord source, StockUnitRecord target}) createPair({
      String productName = '可口可乐',
      String sourceBarcode = 'BC-BOX',
      String targetBarcode = 'BC-BOTTLE',
      String sourceUnit = '箱',
      String targetUnit = '瓶',
    }) {
      final source = stock.createStockUnit(
        barcode: sourceBarcode,
        unit: sourceUnit,
        priceCents: 3500,
        name: productName,
        category: '饮料',
      );
      final target = stock.createStockUnit(
        barcode: targetBarcode,
        unit: targetUnit,
        priceCents: 350,
        name: productName,
        category: '饮料',
      );
      stock.createStockUnitGroup(<String>[
        source.stockUnitId,
        target.stockUnitId,
      ]);
      stock.createStockUnitPair(
        sourceStockUnitId: source.stockUnitId,
        targetStockUnitId: target.stockUnitId,
        operatorId: '店员',
      );
      stock.recordMovement(
        stockUnitId: source.stockUnitId,
        direction: StockDirection.inbound,
        qty: 2,
        operatorId: '店员',
        authorizedBy: '店长',
        authorizationCode: '8888',
      );
      return (source: source, target: target);
    }

    Future<void> pumpHost(
      WidgetTester tester,
      _BoundaryPrefStore prefStore,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stockRepositoryProvider.overrideWith((Ref ref) async => stock),
            stockUnpackPreferenceStoreProvider.overrideWithValue(prefStore),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    key: const ValueKey<String>('host-open-btn'),
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => const StockUnpackPage(),
                      ),
                    ),
                    child: const Text('打开拆箱'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('write 抛异常时拆箱成功且页面 pop 回宿主页、无失败 SnackBar', (
      WidgetTester tester,
    ) async {
      final pair = createPair();
      final _BoundaryPrefStore prefStore = _BoundaryPrefStore()
        ..throwOnWrite = true;
      await pumpHost(tester, prefStore);

      await tester.tap(find.byKey(const ValueKey<String>('host-open-btn')));
      await tester.pumpAndSettle();

      expect(find.text('从：箱 → 拆成：瓶 → 实点数量'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey<String>('stock-unpack-actual-qty-field')),
        '1',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
      );
      await tester.pumpAndSettle();

      expect(prefStore.writeCalls, 1);
      expect(
        find.byKey(const ValueKey<String>('host-open-btn')),
        findsOneWidget,
      );
      expect(stock.stockItem(pair.source.stockUnitId)!.quantity, 1);
      expect(find.textContaining('保存失败'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('await write 期间页面已销毁，write 完成后不抛异常也不 pop 其他页面', (
      WidgetTester tester,
    ) async {
      createPair();
      final _BoundaryPrefStore prefStore = _BoundaryPrefStore()
        ..writeGate = Completer<void>();
      await pumpHost(tester, prefStore);

      await tester.tap(find.byKey(const ValueKey<String>('host-open-btn')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey<String>('stock-unpack-actual-qty-field')),
        '1',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('stock-unpack-submit-button')),
      );

      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (prefStore.writeStarted) break;
      }
      expect(prefStore.writeStarted, isTrue);

      await tester.pumpWidget(const SizedBox());
      prefStore.writeGate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.takeException(), isNull);
    });
  });
}
