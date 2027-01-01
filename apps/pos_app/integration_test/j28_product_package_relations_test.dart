// J28 商品档案包 v2 关联往返：4 商品 → 关联两条同款组 → 配一条拆箱搭配 →
// 导出 v2 → 清空/新账本导入 → 校验 groupId 一致、pair 存在、可拆箱；
// 另设前置断言场景：目标侧已手工建档部分同条码商品且默认 existingAction=skip，
// 再导入 v2 仍完整重建组与配对、无半组、跳过拆箱搭配 warning 为 0。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 文件往返边界按平台写死替身矩阵（对齐 J24）：
// - Android 装 wangputong/backup_saf MethodChannel 替身返回 content:// URI；
// - 其它平台用 FileSelectorPlatform 记录型替身让 getSaveLocation 抛
//   UnimplementedError 触发应用文档目录 wang_pu_tong_backups 回退；
// 三平台均断言导出文件在 resetLedger() 后仍存在、导入经 pickImportFile/readFile
// 读回（不直接喂字节），并在 share_plus 边界用记录型替身承接系统分享。
//
// 断言锚定 product-package-export-result 与 product-package-result-report，
// 避免相同子串误判。

import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:file_selector_android/file_selector_android.dart';
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider/path_provider.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/product_package/domain/product_package_parser.dart';
// ignore: depend_on_referenced_packages
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite show Database, ResultSet, Row;

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _skuA1 = '6900000000281';
const String _skuA2 = '6900000000282';
const String _skuB1 = '6900000000283';
const String _skuB2 = '6900000000284';
const String _nameA1 = 'J28大瓶可乐';
const String _nameA2 = 'J28小瓶可乐';
const String _nameB1 = 'J28大瓶雪碧';
const String _nameB2 = 'J28小瓶雪碧';

class _RecordingFileSelectorPlatform extends FileSelectorPlatform {
  int getSaveLocationCalls = 0;
  int openFileCalls = 0;
  String? suggestedName;
  String? openFilePath;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    getSaveLocationCalls += 1;
    suggestedName = options.suggestedName;
    throw UnimplementedError('getSavePath() has not been implemented.');
  }

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    openFileCalls += 1;
    final String? path = openFilePath;
    return path == null ? null : XFile(path);
  }
}

class _RecordingSharePlatform extends SharePlatform {
  _RecordingSharePlatform(this.calls);

  final List<ShareParams> calls;

  @override
  Future<ShareResult> share(ShareParams params) async {
    calls.add(params);
    return const ShareResult('', ShareResultStatus.success);
  }
}

/// 商品档案包边界替身：记录文件选择、Android SAF 与 share_plus 调用。
class _J28FileBridge {
  final _RecordingFileSelectorPlatform selector =
      _RecordingFileSelectorPlatform();
  final Map<String, String> safBackingByUri = <String, String>{};
  final List<MethodCall> safCalls = <MethodCall>[];
  final List<ShareParams> shareCalls = <ShareParams>[];

  String exportPath = '';
  String? safBackingPath;
  String? safSavedUri;
  int readFileCalls = 0;

  Future<void> install() async {
    if (Platform.isAndroid) {
      expect(FileSelectorPlatform.instance, isA<FileSelectorAndroid>());
    }
    final FileSelectorPlatform original = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = selector;
    addTearDown(() => FileSelectorPlatform.instance = original);

    final SharePlatform originalShare = SharePlatform.instance;
    SharePlatform.instance = _RecordingSharePlatform(shareCalls);
    addTearDown(() => SharePlatform.instance = originalShare);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemBackupFileService.androidSafChannel, (
          MethodCall call,
        ) async {
          safCalls.add(call);
          final Map<Object?, Object?> args =
              call.arguments as Map<Object?, Object?>;
          switch (call.method) {
            case 'saveExport':
              final String suggestedName = args['suggestedName']! as String;
              final String content = args['content']! as String;
              final Directory support = await getApplicationSupportDirectory();
              final Directory directory = Directory(
                '${support.path}${Platform.pathSeparator}e2e-saf-packages',
              );
              directory.createSync(recursive: true);
              final File file = File(
                '${directory.path}${Platform.pathSeparator}$suggestedName',
              );
              file.writeAsStringSync(content, flush: true);
              safBackingPath = file.path;
              final String uri = 'content://e2e-saf/$suggestedName';
              safSavedUri = uri;
              safBackingByUri[uri] = file.path;
              return uri;
            case 'readExportUri':
              final String uri = args['uri']! as String;
              final String? backing = safBackingByUri[uri];
              if (backing == null) {
                throw PlatformException(
                  code: 'SAF_READ_FAILED',
                  message: 'unknown uri $uri',
                );
              }
              readFileCalls += 1;
              return File(backing).readAsStringSync();
            case 'cacheExportUri':
              final String uri = args['uri']! as String;
              return safBackingByUri[uri];
            default:
              return null;
          }
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            SystemBackupFileService.androidSafChannel,
            null,
          );
    });
  }

  /// 按平台完成导出并断言落盘路径。
  Future<void> exportPackage(WidgetTester tester) async {
    await tapByKey(tester, 'product-package-export-start');
    await pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('product-package-export-result')),
    );
    expect(shareCalls, hasLength(1));

    if (Platform.isAndroid) {
      expect(selector.getSaveLocationCalls, 0);
      expect(safCalls.map((MethodCall call) => call.method), <String>[
        'saveExport',
        'cacheExportUri',
      ]);
      expect(safSavedUri, startsWith('content://e2e-saf/'));
      expect(safBackingPath, isNotNull);
      expect(File(safBackingPath!).existsSync(), isTrue);
      exportPath = safSavedUri!;
    } else {
      expect(selector.getSaveLocationCalls, 1);
      expect(selector.suggestedName, endsWith('.csv'));
      final Directory documents = await getApplicationDocumentsDirectory();
      exportPath =
          '${documents.path}${Platform.pathSeparator}'
          '${SystemBackupFileService.backupDirectoryName}'
          '${Platform.pathSeparator}${selector.suggestedName}';
      expect(File(exportPath).existsSync(), isTrue);
    }
  }

  /// 按平台走 pickImportFile/readFile 读回导出文件。
  Future<void> importPackage(WidgetTester tester) async {
    selector.openFilePath = exportPath;
    await tapByKey(tester, 'product-package-pick-file');
    await pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('product-package-confirm')),
    );
    expect(selector.openFileCalls, 1);
    if (Platform.isAndroid) {
      expect(readFileCalls, 1);
    }
  }
}

/// 商品详情/规格页由 MaterialPageRoute 推入，底部切 tab 不会 pop，
/// 先切到商品分支再逐级返回直到商品列表可见。
Future<void> _openProductsListPage(WidgetTester tester) async {
  await tapByKey(tester, 'nav-products');
  for (int i = 0; i < 5; i++) {
    if (find
        .byKey(const ValueKey<String>('product-package-menu'))
        .evaluate()
        .isNotEmpty) {
      return;
    }
    await tester.pageBack();
    await tester.pumpAndSettle();
  }
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('product-package-menu')),
  );
}

Future<void> _openPackageMenu(WidgetTester tester) async {
  await _openProductsListPage(tester);
  await tapByKey(tester, 'product-package-menu');
  await tester.pumpAndSettle();
}

Future<void> _openExportPage(WidgetTester tester) async {
  await _openPackageMenu(tester);
  await tapByText(tester, '导出商品档案包');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('product-package-export-start')),
  );
}

Future<void> _openImportPage(WidgetTester tester) async {
  await _openPackageMenu(tester);
  await tapByText(tester, '导入商品档案包');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('product-package-pick-file')),
  );
}

Future<void> _createFourProducts(WidgetTester tester) async {
  await createProductViaUi(
    tester,
    sku: _skuA1,
    name: _nameA1,
    unit: '瓶',
    price: '3.50',
  );
  await createProductViaUi(
    tester,
    sku: _skuA2,
    name: _nameA2,
    unit: '瓶',
    price: '2.00',
  );
  await createProductViaUi(
    tester,
    sku: _skuB1,
    name: _nameB1,
    unit: '瓶',
    price: '3.50',
  );
  await createProductViaUi(
    tester,
    sku: _skuB2,
    name: _nameB2,
    unit: '瓶',
    price: '2.00',
  );
}

/// 在运行中 App 的真实 SQLite 连接上清空账本表，保留连接与 device_id，
/// 避免 Windows 下删除被占用数据库文件报 errno 32。
Future<void> _clearLedgerInPlace(WidgetTester tester) async {
  final ProviderContainer container = ProviderScope.containerOf(
    tester.element(find.byType(MaterialApp)),
  );
  final sqlite.Database db = await container.read(
    ledgerDatabaseProvider.future,
  );
  final sqlite.ResultSet tables = db.select(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
  );
  db.execute('BEGIN IMMEDIATE');
  try {
    for (final sqlite.Row row in tables) {
      final String name = row['name'] as String;
      if (name.startsWith('projection_')) {
        db.execute('DROP TABLE "$name"');
      } else if (name != 'ledger_meta') {
        db.execute('DELETE FROM "$name"');
      }
    }
    db.execute('COMMIT');
  } on Object {
    db.execute('ROLLBACK');
    rethrow;
  }
  container.invalidate(ledgerDatabaseProvider);
  await container.read(ledgerDatabaseProvider.future);
  await tester.pumpAndSettle();
}

/// 通过规格管理页把两条已有规格关联为同款组，并按需添加一条拆箱搭配。
Future<void> _linkGroupAndPair(
  WidgetTester tester, {
  required String productName,
  required String sourceBarcode,
  required String targetBarcode,
  bool addPair = false,
}) async {
  await _openProductsListPage(tester);
  await revealFinder(tester, find.text(productName));
  await openStockUnitPageViaUi(tester, productName);
  await tapByKey(tester, 'stock-unit-group-link-button');
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('stock-unit-group-link-confirm')),
  );
  final List<LedgerEvent> events = await readLedgerEvents();
  final String targetId = stockUnitIdByBarcode(events, targetBarcode);
  await tapByKey(tester, 'stock-unit-group-checkbox-$targetId');
  await tapByKey(tester, 'stock-unit-group-link-confirm');
  await pumpUntilGone(
    tester,
    find.byKey(const ValueKey<String>('stock-unit-group-link-confirm')),
  );
  await pumpUntilVisible(
    tester,
    find.byKey(ValueKey<String>('stock-unit-card-$targetId')),
  );
  if (addPair) {
    await addStockUnitPairViaUi(
      tester,
      sourceBarcode: sourceBarcode,
      sourceUnit: '瓶',
      targetBarcode: targetBarcode,
      targetUnit: '瓶',
    );
  }
}

Future<String> _readExportCsv(_J28FileBridge bridge) async {
  final String content = Platform.isAndroid
      ? File(bridge.safBackingPath!).readAsStringSync()
      : File(bridge.exportPath).readAsStringSync();
  return content.startsWith('﻿') ? content.substring(1) : content;
}

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J28 商品档案包 v2 关联往返：主场景与 existingAction=skip 前置场景', (
    WidgetTester tester,
  ) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j28');
    final _J28FileBridge bridge = _J28FileBridge();
    await bridge.install();

    await driver.step('启动 App → 建 4 商品 → 关联两条同款组 + 一条拆箱搭配', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await _createFourProducts(tester);
      await _linkGroupAndPair(
        tester,
        productName: _nameA1,
        sourceBarcode: _skuA1,
        targetBarcode: _skuA2,
        addPair: true,
      );
      await _linkGroupAndPair(
        tester,
        productName: _nameB1,
        sourceBarcode: _skuB1,
        targetBarcode: _skuB2,
      );
      final List<LedgerEvent> events = await readLedgerEvents();
      expect(
        events
            .where((LedgerEvent e) => e.type == 'stock.unit.group.joined')
            .length,
        4,
      );
      expect(
        events
            .where((LedgerEvent e) => e.type == 'stock.unit.pair.created')
            .length,
        1,
      );
    });

    await driver.step(
      '导出商品档案包 v2 → 断言 product-package-export-result 含组/搭配数',
      () async {
        await _openExportPage(tester);
        expect(
          find.byKey(
            const ValueKey<String>('product-package-export-scope-hint'),
          ),
          findsOneWidget,
        );
        await bridge.exportPackage(tester);

        final Text result = tester.widget<Text>(
          find.byKey(const ValueKey<String>('product-package-export-result')),
        );
        expect(result.data, contains('已导出 4 个商品'));
        expect(result.data, contains('关联同款组 2 组、拆箱搭配 1 条'));
        final ProductPackageParseResult parsed = parseProductPackageCsv(
          await _readExportCsv(bridge),
        );
        expect(parsed.formatVersion, 2);
        expect(parsed.groups, hasLength(2));
        expect(parsed.pairs, hasLength(1));
      },
    );

    await driver.step(
      '清空账本 → 走 pickImportFile/readFile 导入 v2 → 断言组/配对/跳过 warning',
      () async {
        await _clearLedgerInPlace(tester);
        expect(
          Platform.isAndroid
              ? File(bridge.safBackingPath!)
              : File(bridge.exportPath),
          (File file) => file.existsSync(),
        );
        await _openImportPage(tester);
        await bridge.importPackage(tester);
        await tapByKey(tester, 'product-package-confirm');
        await pumpUntilVisible(
          tester,
          find.byKey(const ValueKey<String>('product-package-result-report')),
        );

        final Text report = tester.widget<Text>(
          find.byKey(const ValueKey<String>('product-package-result-report')),
        );
        expect(report.data, contains('新增 4、更新 0、重复跳过 0、错误 0'));
        expect(report.data, contains('关联同款组 2 组、拆箱搭配 1 条'));
        expect(
          find.byKey(
            const ValueKey<String>('product-package-result-skipped-pairs'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('跳过拆箱搭配 '), findsNothing);

        final List<LedgerEvent> events = await readLedgerEvents();
        Map<String, Object?>? groupFor(String barcode) {
          for (final LedgerEvent event in events) {
            if (event.type == 'stock.unit.created' &&
                event.payload['barcode'] == barcode) {
              final String id = event.payload['stock_unit_id']! as String;
              for (final LedgerEvent join in events) {
                if (join.type == 'stock.unit.group.joined' &&
                    join.payload['stock_unit_id'] == id) {
                  return join.payload;
                }
              }
            }
          }
          return null;
        }

        final String? groupA1 = groupFor(_skuA1)?['group_id'] as String?;
        final String? groupA2 = groupFor(_skuA2)?['group_id'] as String?;
        expect(groupA1, isNotNull);
        expect(groupA2, groupA1);
        final String? groupB1 = groupFor(_skuB1)?['group_id'] as String?;
        final String? groupB2 = groupFor(_skuB2)?['group_id'] as String?;
        expect(groupB1, isNotNull);
        expect(groupB1, isNot(groupA1));
        expect(groupB2, groupB1);
        expect(
          events
              .where((LedgerEvent e) => e.type == 'stock.unit.pair.created')
              .length,
          1,
        );
      },
    );

    await driver.step('导入 pair 可执行拆箱：源规格入库 1 瓶 → 拆箱单 → 源 0 / 目标 +1', () async {
      await recordStockInboundForStockUnitViaUi(
        tester,
        productName: _nameA1,
        barcode: _skuA1,
        unit: '瓶',
        qty: '1',
      );
      final List<LedgerEvent> events = await readLedgerEvents();
      final String sourceId = stockUnitIdByBarcode(events, _skuA1);
      final String targetId = stockUnitIdByBarcode(events, _skuA2);
      await tapByKey(tester, 'stock-tile-$sourceId');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-unpack-button')),
      );
      await recordStockUnpackViaUi(
        tester,
        productName: _nameA1,
        targetBarcode: _skuA2,
        targetUnit: '瓶',
        actualQty: '1',
        note: 'J28 导入配对拆箱',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await expectStockQuantity(tester, sourceId, '0 瓶');
      await expectStockQuantity(tester, targetId, '1 瓶');
    });

    await driver.step('前置断言场景：目标侧已手工建档部分同条码商品，再导入 v2 仍完整重建组与配对', () async {
      await _clearLedgerInPlace(tester);
      await createProductViaUi(
        tester,
        sku: _skuA1,
        name: '目标侧已建档可乐',
        unit: '瓶',
        price: '9.90',
      );
      await _openImportPage(tester);
      await bridge.importPackage(tester);
      await tapByKey(tester, 'product-package-confirm');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('product-package-result-report')),
      );

      final Text report = tester.widget<Text>(
        find.byKey(const ValueKey<String>('product-package-result-report')),
      );
      expect(report.data, contains('新增 3、更新 0、重复跳过 1、错误 0'));
      expect(report.data, contains('关联同款组 2 组、拆箱搭配 1 条'));
      expect(find.textContaining('跳过拆箱搭配 '), findsNothing);

      final List<LedgerEvent> events = await readLedgerEvents();
      expect(
        events
            .where((LedgerEvent e) => e.type == 'stock.unit.group.joined')
            .length,
        4,
      );
      expect(
        events
            .where((LedgerEvent e) => e.type == 'stock.unit.pair.created')
            .length,
        1,
      );
    });
  });
}
