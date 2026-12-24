// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/backup/application/backup_controller.dart';
import 'package:pos_app/features/backup/backup_page.dart';
import 'package:pos_app/features/backup/data/backup_file_service.dart';
import 'package:pos_app/features/backup/data/backup_service.dart';

class _FakeBackupFileService implements BackupFileService {
  final Map<String, String> files = <String, String>{};
  String? nextImportPath;
  List<RecentBackupFile> recentBackups = <RecentBackupFile>[];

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
  Future<List<RecentBackupFile>> listRecentBackups() async => recentBackups;

  @override
  Future<String> readFile(String path) async => files[path]!;

  @override
  Future<void> shareFile(String path) async {}
}

Map<String, Object?> _movementPayload(int index) => <String, Object?>{
  'movement_id': 'movement-$index',
  'stock_unit_id': 'product-1',
  'direction': 'in',
  'qty': index + 1,
  'reason': 'test',
  'reference': 'ref-$index',
};

Map<String, Object?> _productPayload({String productId = 'product-1'}) =>
    <String, Object?>{
      'product_id': productId,
      'stock_unit_id': 'stock-unit-$productId',
      'barcode': 'SKU-$productId',
      'name': '可乐',
      'category': '饮料',
      'unit': '瓶',
      'price_cents': 350,
      'operator_id': 'operator-1',
    };

Map<String, Object?> _shiftOpenPayload({String shiftId = 'shift-1'}) =>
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
          'product_id': 'product-1',
          'sku': 'SKU-product-1',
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

class _FailingSaveFileService extends _FakeBackupFileService {
  @override
  Future<String> saveExport(String suggestedName, String content) async {
    throw StateError('disk full');
  }
}

class _PendingSaveFileService extends _FakeBackupFileService {
  final Completer<String> save = Completer<String>();

  @override
  Future<String> saveExport(String suggestedName, String content) =>
      save.future;
}

class _TimeoutOnceSaveFileService extends _FakeBackupFileService {
  int saveCalls = 0;

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    saveCalls += 1;
    if (saveCalls == 1) {
      throw const SystemFilePickerTimeout('系统保存对话框等待超时');
    }
    return super.saveExport(suggestedName, content);
  }
}

class _PendingImportFileService extends _FakeBackupFileService {
  final Completer<String?> pick = Completer<String?>();

  @override
  Future<String?> pickImportFile() async {
    final String? path = await pick.future;
    if (path == null) {
      throw const BackupPickerCancelled();
    }
    return path;
  }
}

class _PendingSavePathFileService extends _FakeBackupFileService {
  final Completer<String> saveToPath = Completer<String>();

  @override
  Future<String> saveExportToPath(String path, String content) =>
      saveToPath.future;
}

class _PendingSaveFileSelector extends FileSelectorPlatform {
  _PendingSaveFileSelector(this.result);

  final Future<FileSaveLocation?> result;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) => result;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => null;
}

class _PendingOpenFileSelector extends FileSelectorPlatform {
  _PendingOpenFileSelector(this.result);

  final Future<XFile?> result;
  int openFileCalls = 0;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async => null;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) {
    openFileCalls++;
    return result;
  }
}

class _FailOnCallFileSelector extends FileSelectorPlatform {
  int getSaveLocationCalls = 0;
  int openFileCalls = 0;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    getSaveLocationCalls++;
    fail('Windows 应用内路径对话框不应调用 getSaveLocation');
  }

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    openFileCalls++;
    fail('Windows 应用内路径对话框不应调用 openFile');
  }
}

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.documentsPath);

  final String documentsPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => documentsPath;
}

class _DiskSyncBackupFileService implements BackupFileService {
  final List<String> savedPaths = <String>[];
  final List<String> importedPaths = <String>[];

  @override
  Future<String> saveExport(String suggestedName, String content) async {
    fail('Windows 导出不应走系统保存对话框 saveExport');
  }

  @override
  Future<String> saveExportToPath(String path, String content) async {
    savedPaths.add(path);
    File(path).writeAsStringSync(content, flush: true);
    return path;
  }

  @override
  Future<String?> pickImportFile() async {
    fail('Windows 导入不应走系统文件选择对话框 pickImportFile');
  }

  @override
  Future<List<RecentBackupFile>> listRecentBackups() async =>
      const <RecentBackupFile>[];

  @override
  Future<String> readFile(String path) async {
    importedPaths.add(path);
    return File(path).readAsStringSync();
  }

  @override
  Future<void> shareFile(String path) async {}
}

Future<void> _pumpUntilVisible(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (finder.evaluate().isNotEmpty) {
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

String _textFieldText(WidgetTester tester, String key) {
  final Finder finder = find.byKey(ValueKey<String>(key));
  if (finder.evaluate().isEmpty) {
    return '';
  }
  return tester.widget<TextField>(finder).controller!.text;
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (ready()) {
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// 在测试体内设置平台覆盖，并在测试体结束前恢复。
///
/// flutter_test 会在测试体返回后、addTearDown 之前校验 foundation debug
/// 变量未被改动，因此不能用 addTearDown 延迟还原。
void _testWidgetsAsPlatform(
  TargetPlatform platform,
  String description,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(description, (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

void _testWidgetsAsWindows(
  String description,
  Future<void> Function(WidgetTester tester) body,
) {
  _testWidgetsAsPlatform(TargetPlatform.windows, description, body);
}

void main() {
  testWidgets('备份页导出、导入报告与冲突明细渲染', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    for (var index = 0; index < 2; index++) {
      store.appendNew(
        storeId: 'store-1',
        deviceId: 'device-a',
        type: 'stock.moved',
        payload: _movementPayload(index),
      );
    }

    final fileService = _FakeBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('HarmonyOS'), findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'backup-pass-1',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'backup-pass-1',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(find.textContaining('已备份 2 条记录'), findsOneWidget);
    expect(find.textContaining('已保存在本机：'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('backup-export-counts')),
          )
          .data,
      '本次备份：商品 0 个 · 订单 0 笔 · 班次 0 个',
    );
    expect(fileService.files, hasLength(1));
    expect(isEncryptedBackupContent(fileService.files.values.single), isTrue);
    final String exportPath = fileService.files.keys.single;

    // 重复导入同一文件：全部按重复计数。
    fileService.nextImportPath = exportPath;
    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      findsNothing,
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'backup-pass-1',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('总记录 2 · 导入 0 · 重复 2 · 冲突 0 · 拒绝 0'),
      findsOneWidget,
    );

    // 构造同 event_id 不同内容的冲突包并导入。
    final LedgerEvent original = store.eventsByHlc(limit: 10).first;
    final Map<String, Object?> modifiedJson = original.toJson();
    modifiedJson['payload'] = <String, Object?>{
      ..._movementPayload(0),
      'qty': 999,
    };
    final conflicting = LedgerExportBundle.create(
      storeId: 'store-1',
      deviceId: 'device-a',
      events: <LedgerEvent>[LedgerEvent.fromJson(modifiedJson)],
    );
    fileService.files['/fake/conflict.json'] = conflicting.encode();
    fileService.nextImportPath = '/fake/conflict.json';
    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('总记录 1 · 导入 0 · 重复 0 · 冲突 1 · 拒绝 0'),
      findsOneWidget,
    );
    expect(find.textContaining('冲突：content_mismatch'), findsOneWidget);
  });

  testWidgets('导入时间范围包显示明确拒绝原因且账本不变', (WidgetTester tester) async {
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
    final exported = await BackupService(
      eventStore: sourceStore,
      fileService: fileService,
    ).export(from: DateTime.utc(2026, 5, 1), to: DateTime.utc(2026, 5, 31));

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    final service = BackupService(
      eventStore: targetStore,
      fileService: fileService,
    );
    fileService.nextImportPath = exported.filePath;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => targetStore),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await tester.pumpAndSettle();

    final Finder errorFinder = find.byKey(
      const ValueKey<String>('backup-error'),
    );
    expect(errorFinder, findsOneWidget);
    expect(
      tester.widget<Text>(errorFinder).data,
      contains('审计导出（不可恢复）仅用于审计与人工核对，不得作为恢复包导入'),
    );
    expect(targetStore.count(), 0);
    expect(targetStore.meta('store_id'), isNull);
  });

  testWidgets('导出等待提示只在导出卡显示，超时自动退出并显示重试/返回', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final fileService = _PendingSaveFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting-export')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting-import')),
      findsNothing,
    );
    expect(find.textContaining('正在等待系统文件对话框'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-picker-cancel')),
      findsOneWidget,
    );
    expect(find.text('取消等待'), findsOneWidget);
    final FilledButton exportAll = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('backup-export-all')),
    );
    final FilledButton importButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('backup-import')),
    );
    expect(exportAll.onPressed, isNull);
    expect(importButton.onPressed, isNull);

    fileService.save.completeError(
      const SystemFilePickerTimeout('系统保存对话框等待超时'),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting-export')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting-import')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-picker-recover')),
      findsNothing,
    );
    final Finder errorFinder = find.byKey(
      const ValueKey<String>('backup-error'),
    );
    expect(errorFinder, findsOneWidget);
    expect(
      tester.widget<Text>(errorFinder).data,
      '系统文件对话框等待超时，请点击「重试」重新操作，或点击「返回」。',
    );
    expect(
      find.byKey(const ValueKey<String>('backup-error-retry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-error-return')),
      findsOneWidget,
    );
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('返回'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('backup-error-return')));
    await tester.pumpAndSettle();
    expect(errorFinder, findsNothing);
  });

  testWidgets('超时后点重试重跑同一导出操作', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final fileService = _TimeoutOnceSaveFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();

    expect(fileService.saveCalls, 1);
    expect(find.byKey(const ValueKey<String>('backup-error')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-picker-recover')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey<String>('backup-error-retry')));
    await tester.pumpAndSettle();

    expect(fileService.saveCalls, 2);
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey<String>('backup-error')), findsNothing);
  });

  testWidgets('导入等待提示只在导入卡，取消后自动退出并显示重试/返回', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final fileService = _PendingImportFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting-import')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting-export')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-picker-cancel')),
      findsOneWidget,
    );
    expect(find.text('取消等待'), findsOneWidget);

    fileService.pick.complete(null);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-picker-recover')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-picker-retry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-picker-back')),
      findsOneWidget,
    );
    expect(find.textContaining('已取消选择文件'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('backup-picker-back')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('backup-picker-recover')),
      findsNothing,
    );
  });

  testWidgets('导入等待系统文件对话框时等待提示位于从备份恢复卡片内并可取消等待', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final fileService = _PendingImportFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsOneWidget,
    );
    final Finder importCard = find
        .ancestor(
          of: find.byKey(const ValueKey<String>('backup-import')),
          matching: find.byType(Card),
        )
        .first;
    final Finder exportCard = find
        .ancestor(
          of: find.byKey(const ValueKey<String>('backup-export-all')),
          matching: find.byType(Card),
        )
        .first;
    expect(importCard, findsOneWidget);
    expect(exportCard, findsOneWidget);
    expect(
      find.descendant(
        of: importCard,
        matching: find.byKey(const ValueKey<String>('backup-picker-waiting')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: exportCard,
        matching: find.byKey(const ValueKey<String>('backup-picker-waiting')),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: importCard,
        matching: find.byKey(const ValueKey<String>('backup-picker-cancel')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: exportCard,
        matching: find.byKey(const ValueKey<String>('backup-picker-cancel')),
      ),
      findsNothing,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-picker-cancel')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('backup-error')))
          .data,
      '已取消等待系统文件对话框',
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-import')),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('最近导入批次列表展示 content_hash', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.recordImportBatch(
      batchId: 'batch-1',
      source: 'ledger-export:device-b',
      eventCount: 3,
      duplicateCount: 1,
      contentHash: 'sha256:deadbeef',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [eventStoreProvider.overrideWith((Ref ref) async => store)],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-batch-hash-batch-1')),
      findsOneWidget,
    );
    expect(find.textContaining('sha256:deadbeef'), findsOneWidget);
  });

  testWidgets('备份页入口概念收敛：主路径文案、换机入口与适用场景指引', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [eventStoreProvider.overrideWith((Ref ref) async => store)],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('backup-export-all')),
        matching: find.text('备份本机数据'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('backup-import')),
        matching: find.text('从备份恢复'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('backup-host-recovery-entry')),
        matching: find.text('换机到新设备'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-scenario-guide')),
      findsOneWidget,
    );
    expect(find.text('同一台设备：备份本机数据 / 从备份恢复。换到新设备：换机到新设备。'), findsOneWidget);
    expect(find.textContaining('全量导出'), findsNothing);
    expect(find.textContaining('店主机全量备份'), findsNothing);
    Iterable<String> visibleTexts() => tester
        .widgetList<Text>(find.byType(Text))
        .map((Text widget) => widget.data ?? '')
        .where((String text) => text.isNotEmpty);
    for (final String oldTerm in <String>['店主机', '终端', '账本', '全量备份']) {
      expect(
        visibleTexts().where((String text) => text.contains(oldTerm)),
        isEmpty,
        reason: '旧术语不应出现在备份页 UI：$oldTerm',
      );
    }
  });

  testWidgets('备份密码设置弹窗：确认密码、显隐切换、强度与警示', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [eventStoreProvider.overrideWith((Ref ref) async => store)],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();

    expect(find.text('备份本机数据将使用该密码加密，导入时需要输入同一密码。'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      findsOneWidget,
    );
    expect(find.text('确认密码'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-passphrase-warning')),
      findsOneWidget,
    );
    expect(find.text('忘记密码将无法恢复，请务必妥善保管。'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-passphrase-strength')),
      findsOneWidget,
    );
    expect(find.text('已输入 0 位，建议至少 8 位'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-passphrase-visibility-toggle')),
      findsNWidgets(2),
    );

    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('backup-passphrase-input')),
          )
          .obscureText,
      isTrue,
    );
    await tester.tap(
      find
          .byKey(const ValueKey<String>('backup-passphrase-visibility-toggle'))
          .first,
    );
    await tester.pump();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('backup-passphrase-input')),
          )
          .obscureText,
      isFalse,
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      '12345678',
    );
    await tester.pump();
    expect(find.text('已输入 8 位，建议至少 8 位'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
          )
          .onPressed,
      isNull,
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      '12345679',
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('backup-passphrase-mismatch')),
      findsOneWidget,
    );
    expect(find.text('两次输入的密码不一致'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
          )
          .onPressed,
      isNull,
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      '12345678',
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('backup-passphrase-mismatch')),
      findsNothing,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
          )
          .onPressed,
      isNotNull,
    );
  });

  test('backupFileBaseName 取路径的 basename', () {
    expect(
      backupFileBaseName(
        '/data/user/0/dev.wangputong.pos_app/files/'
        'wang_pu_tong_backups/backup.wptbak',
      ),
      'backup.wptbak',
    );
    expect(backupFileBaseName(r'C:\Users\shop\backup.json'), 'backup.json');
    expect(backupFileBaseName('backup.json'), 'backup.json');
  });

  testWidgets('导出结果只显示文件名与已保存在本机，并显示分享/另存引导', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );

    final fileService = _FakeBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'backup-pass-1',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'backup-pass-1',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();

    final Text result = tester.widget<Text>(
      find.byKey(const ValueKey<String>('backup-export-result')),
    );
    expect(result.data, isNot(contains('/fake')));
    expect(result.data, contains('已保存在本机：'));
    expect(result.data, contains('已备份 1 条记录'));
    expect(result.data, contains('wang_pu_tong_backup_'));
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('backup-export-counts')),
          )
          .data,
      '本次备份：商品 0 个 · 订单 0 笔 · 班次 0 个',
    );
    expect(find.text('备份文件已生成，可分享或另存到系统可见位置'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('backup-share')),
        matching: find.text('分享/另存'),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-share')),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('最近备份列表显示并点击可导入', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );

    final fileService = _FakeBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    final exported = await service.export();
    fileService.recentBackups = <RecentBackupFile>[
      RecentBackupFile(
        path: exported.filePath,
        fileName: backupFileBaseName(exported.filePath),
        modifiedAt: DateTime.utc(2026, 6, 1, 8),
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-recent-list')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-recent-item-0')),
      findsOneWidget,
    );
    expect(find.text(backupFileBaseName(exported.filePath)), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-recent-item-0')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-import-report')),
      findsOneWidget,
    );
  });

  testWidgets('最近备份为空显示 backup-recent-empty', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    final service = BackupService(
      eventStore: store,
      fileService: _FakeBackupFileService(),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-recent-empty')),
    );

    expect(
      find.byKey(const ValueKey<String>('backup-recent-empty')),
      findsOneWidget,
    );
  });

  testWidgets('W6 审计导出（不可恢复）降为次要文字入口且备份主按钮独占', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [eventStoreProvider.overrideWith((Ref ref) async => store)],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    final Finder exportRange = find.byKey(
      const ValueKey<String>('backup-export-range'),
    );
    expect(exportRange, findsOneWidget);
    expect(tester.widget<TextButton>(exportRange), isA<TextButton>());
    expect(
      find.descendant(of: exportRange, matching: find.byType(Icon)),
      findsNothing,
    );
    expect(
      find.ancestor(of: exportRange, matching: find.byType(Row)),
      findsNothing,
    );
    expect(
      tester.getTopLeft(exportRange).dy,
      greaterThan(
        tester
            .getTopLeft(find.byKey(const ValueKey<String>('backup-export-all')))
            .dy,
      ),
    );
    expect(find.text('审计导出（不可恢复）'), findsOneWidget);
    expect(find.text('按时间范围导出'), findsNothing);
    expect(find.text('审计导出（不可恢复）仅用于审计与人工核对，不得作为恢复包导入。'), findsOneWidget);
    expect(
      find.text('审计导出（不可恢复）的文件仅用于审计与人工核对，导入端会直接拒绝，不能作为恢复包导入。'),
      findsOneWidget,
    );

    final Finder exportCard = find
        .ancestor(
          of: find.byKey(const ValueKey<String>('backup-export-all')),
          matching: find.byType(Card),
        )
        .first;
    final Finder filledButtons = find.descendant(
      of: exportCard,
      matching: find.byWidgetPredicate(
        (Widget widget) => widget is FilledButton,
      ),
    );
    expect(filledButtons, findsOneWidget);
    expect(
      tester.widget(filledButtons),
      same(
        tester.widget(find.byKey(const ValueKey<String>('backup-export-all'))),
      ),
    );
  });

  testWidgets('W7 首次使用空态：0 条记录文案、备份成功提示与两个下一步', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final fileService = _FakeBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();
    await _pumpUntilVisible(tester, find.text('还没有导入过备份'));

    expect(find.text('还没有导入过备份'), findsOneWidget);
    expect(find.text('下一步：先点上方「备份本机数据」做第一次备份。'), findsOneWidget);
    expect(find.text('暂无导入批次'), findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'backup-pass-1',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'backup-pass-1',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();

    final Text result = tester.widget<Text>(
      find.byKey(const ValueKey<String>('backup-export-result')),
    );
    expect(result.data, contains('已备份 0 条记录（新店暂无数据，属正常）'));
    expect(result.data, contains('已保存在本机：'));
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('backup-export-counts')),
          )
          .data,
      '本次备份：商品 0 个 · 订单 0 笔 · 班次 0 个',
    );
    final String exportPath = fileService.files.keys.single;
    expect(
      tester
          .widget<Text>(
            find.byKey(
              const ValueKey<String>('backup-export-location-guidance'),
            ),
          )
          .data,
      contains(backupFileBaseName(exportPath)),
    );
    final String shareHint = tester
        .widget<Text>(
          find.byKey(const ValueKey<String>('backup-export-share-hint')),
        )
        .data!;
    expect(shareHint, contains('分享/另存'));
    expect(shareHint, contains('外部存储'));
    final String emptyGuidance = tester
        .widget<Text>(
          find.byKey(const ValueKey<String>('backup-export-empty-guidance')),
        )
        .data!;
    expect(emptyGuidance, contains('请先去「商品」页建商品'));
    expect(emptyGuidance, contains('开单'));
    expect(
      find.byKey(const ValueKey<String>('backup-success-hint')),
      findsOneWidget,
    );
    expect(find.text('备份成功'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-next-step-products')),
      findsOneWidget,
    );
    expect(find.text('去建商品'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-next-step-checkout')),
      findsOneWidget,
    );
    expect(find.text('去开单'), findsOneWidget);
    expect(find.textContaining('事件'), findsNothing);
  });

  testWidgets('W7 下一步按钮跳转：去建商品 → /products，去开单 → /', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );

    final fileService = _FakeBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    final GoRouter router = GoRouter(
      initialLocation: '/settings/backup',
      routes: <RouteBase>[
        GoRoute(
          path: '/settings/backup',
          builder: (BuildContext context, GoRouterState state) =>
              const BackupPage(),
        ),
        GoRoute(
          path: '/products',
          builder: (BuildContext context, GoRouterState state) =>
              const Scaffold(body: Text('products-page')),
        ),
        GoRoute(
          path: '/',
          builder: (BuildContext context, GoRouterState state) =>
              const Scaffold(body: Text('checkout-page')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'backup-pass-1',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'backup-pass-1',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-next-step-products')),
    );
    await tester.pumpAndSettle();
    expect(find.text('products-page'), findsOneWidget);

    router.go('/settings/backup');
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-next-step-checkout')),
    );
    await tester.pumpAndSettle();
    expect(find.text('checkout-page'), findsOneWidget);
  });

  test('SystemBackupFileService.filePickerTimeout 默认 30 秒不变', () {
    expect(
      SystemBackupFileService().filePickerTimeout,
      const Duration(seconds: 30),
    );
  });

  testWidgets('原生保存对话框未完成时显示等待提示并可取消等待', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final fileService = _PendingSaveFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsOneWidget,
    );
    expect(find.textContaining('正在等待系统文件对话框'), findsOneWidget);
    final FilledButton exportAll = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('backup-export-all')),
    );
    final FilledButton importButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('backup-import')),
    );
    expect(exportAll.onPressed, isNull);
    expect(importButton.onPressed, isNull);

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-picker-cancel')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('backup-error')))
          .data,
      '已取消等待系统文件对话框',
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-export-all')),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('pickImportFile 超时后显示超时提示与「重试」「返回」入口', (
    WidgetTester tester,
  ) async {
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    final _PendingOpenFileSelector selector = _PendingOpenFileSelector(
      Completer<XFile?>().future,
    );
    FileSelectorPlatform.instance = selector;
    addTearDown(() => FileSelectorPlatform.instance = originalFileSelector);

    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final service = BackupService(
      eventStore: store,
      fileService: SystemBackupFileService(
        filePickerTimeout: Duration(milliseconds: 10),
      ),
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();

    final Finder errorFinder = find.byKey(
      const ValueKey<String>('backup-error'),
    );
    expect(errorFinder, findsOneWidget);
    final String errorText = tester.widget<Text>(errorFinder).data!;
    expect(errorText, contains('系统文件对话框等待超时'));
    expect(errorText, isNot(contains('系统窗口')));
    expect(
      find.byKey(const ValueKey<String>('backup-error-retry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-error-return')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('backup-error-return')));
    await tester.pump();
    expect(errorFinder, findsNothing);
    expect(selector.openFileCalls, 1);

    // 再次触发超时后点击「重试」应重新走导入操作并再次得到超时入口。
    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();
    expect(errorFinder, findsOneWidget);
    expect(selector.openFileCalls, 2);

    await tester.tap(find.byKey(const ValueKey<String>('backup-error-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();
    expect(selector.openFileCalls, 3);
    expect(errorFinder, findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('backup-error-retry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-error-return')),
      findsOneWidget,
    );
  });

  _testWidgetsAsWindows('Windows 全量导出走应用内路径对话框，不调用 getSaveLocation', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-export-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });
    final PathProviderPlatform originalPathProvider =
        PathProviderPlatform.instance;
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    final _FailOnCallFileSelector selector = _FailOnCallFileSelector();
    PathProviderPlatform.instance = _FakePathProviderPlatform(
      tempDirectory.path,
    );
    FileSelectorPlatform.instance = selector;
    addTearDown(() {
      PathProviderPlatform.instance = originalPathProvider;
      FileSelectorPlatform.instance = originalFileSelector;
    });

    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );

    final fileService = _DiskSyncBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-save-path-input')),
    );
    expect(
      find.byKey(const ValueKey<String>('backup-save-path-input')),
      findsOneWidget,
    );
    final String savePath =
        '${tempDirectory.path}${Platform.pathSeparator}win-export.wptbak';
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-save-path-input')),
      savePath,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-confirm')),
    );
    await tester.pumpAndSettle();
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-export-result')),
    );

    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(File(savePath).existsSync(), isTrue);
    expect(isEncryptedBackupContent(File(savePath).readAsStringSync()), isTrue);
    expect(fileService.savedPaths, <String>[savePath]);
    expect(selector.getSaveLocationCalls, 0);
    expect(selector.openFileCalls, 0);
  });

  _testWidgetsAsWindows('Windows 选择备份文件导入走应用内路径对话框，不调用 openFile', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-import-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });
    final Directory backupDirectory = Directory(
      '${tempDirectory.path}${Platform.pathSeparator}'
      '${SystemBackupFileService.backupDirectoryName}',
    )..createSync(recursive: true);
    final File recentFile = File(
      '${backupDirectory.path}${Platform.pathSeparator}recent-backup.json',
    );
    final LedgerExportBundle bundle = LedgerExportBundle.create(
      storeId: 'store-1',
      deviceId: 'device-a',
      events: <LedgerEvent>[],
    );
    recentFile.writeAsStringSync(bundle.encode());
    final File manualFile = File(
      '${tempDirectory.path}${Platform.pathSeparator}manual-backup.json',
    )..writeAsStringSync(bundle.encode());

    final PathProviderPlatform originalPathProvider =
        PathProviderPlatform.instance;
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    final _FailOnCallFileSelector selector = _FailOnCallFileSelector();
    PathProviderPlatform.instance = _FakePathProviderPlatform(
      tempDirectory.path,
    );
    FileSelectorPlatform.instance = selector;
    addTearDown(() {
      PathProviderPlatform.instance = originalPathProvider;
      FileSelectorPlatform.instance = originalFileSelector;
    });

    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final fileService = _DiskSyncBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await _pumpUntilVisible(
      tester,
      find.byKey(
        const ValueKey<String>('backup-recent-file-recent-backup.json'),
      ),
    );
    expect(
      find.byKey(const ValueKey<String>('backup-import-path-input')),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<String>('backup-recent-file-recent-backup.json'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(
        const ValueKey<String>('backup-recent-file-recent-backup.json'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('backup-import-report')),
      findsOneWidget,
    );
    expect(fileService.importedPaths, <String>[recentFile.path]);
    expect(selector.openFileCalls, 0);
    expect(selector.getSaveLocationCalls, 0);

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-import-path-input')),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-import-path-input')),
      manualFile.path,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-import-path-confirm')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('backup-import-report')),
      findsOneWidget,
    );
    expect(
      find.textContaining('总记录 0 · 导入 0 · 重复 0 · 冲突 0 · 拒绝 0'),
      findsOneWidget,
    );
    expect(fileService.importedPaths, <String>[
      recentFile.path,
      manualFile.path,
    ]);
    expect(selector.openFileCalls, 0);
  });

  _testWidgetsAsWindows('Windows 全量导出默认预填保存路径可直接确认并创建备份目录', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-default-path-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });
    final PathProviderPlatform originalPathProvider =
        PathProviderPlatform.instance;
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    final _FailOnCallFileSelector selector = _FailOnCallFileSelector();
    PathProviderPlatform.instance = _FakePathProviderPlatform(
      tempDirectory.path,
    );
    FileSelectorPlatform.instance = selector;
    addTearDown(() {
      PathProviderPlatform.instance = originalPathProvider;
      FileSelectorPlatform.instance = originalFileSelector;
    });

    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );

    final service = BackupService(
      eventStore: store,
      fileService: SystemBackupFileService(),
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    final Directory backupDirectory = Directory(
      '${tempDirectory.path}${Platform.pathSeparator}'
      '${SystemBackupFileService.backupDirectoryName}',
    );
    expect(backupDirectory.existsSync(), isFalse);

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-save-path-input')),
    );
    await _pumpUntil(
      tester,
      () => _textFieldText(tester, 'backup-save-path-input').isNotEmpty,
    );
    final String prefilledPath = _textFieldText(
      tester,
      'backup-save-path-input',
    );
    expect(
      prefilledPath,
      startsWith(
        '${backupDirectory.path}${Platform.pathSeparator}'
        'wang_pu_tong_backup_',
      ),
    );
    expect(prefilledPath, endsWith('.wptbak'));
    expect(backupDirectory.existsSync(), isFalse);
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-confirm')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-export-result')),
    );

    expect(find.byKey(const ValueKey<String>('backup-error')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(File(prefilledPath).existsSync(), isTrue);
    expect(
      isEncryptedBackupContent(File(prefilledPath).readAsStringSync()),
      isTrue,
    );
    expect(selector.getSaveLocationCalls, 0);
    expect(selector.openFileCalls, 0);
  });

  _testWidgetsAsWindows('Windows 应用内路径流程不显示等待系统文件对话框并保持可完成', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-no-waiting-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });
    final PathProviderPlatform originalPathProvider =
        PathProviderPlatform.instance;
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    final _FailOnCallFileSelector selector = _FailOnCallFileSelector();
    PathProviderPlatform.instance = _FakePathProviderPlatform(
      tempDirectory.path,
    );
    FileSelectorPlatform.instance = selector;
    addTearDown(() {
      PathProviderPlatform.instance = originalPathProvider;
      FileSelectorPlatform.instance = originalFileSelector;
    });

    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );

    final fileService = _PendingSavePathFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-save-path-input')),
    );
    final String savePath =
        '${tempDirectory.path}${Platform.pathSeparator}pending.wptbak';
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-save-path-input')),
      savePath,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-confirm')),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-export-all')),
          )
          .onPressed,
      isNull,
    );

    fileService.saveToPath.complete(savePath);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-export-all')),
          )
          .onPressed,
      isNotNull,
    );
    expect(selector.getSaveLocationCalls, 0);
    expect(selector.openFileCalls, 0);
  });

  _testWidgetsAsWindows('Windows 按时间范围导出走应用内路径对话框', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-range-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });
    final PathProviderPlatform originalPathProvider =
        PathProviderPlatform.instance;
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    final _FailOnCallFileSelector selector = _FailOnCallFileSelector();
    PathProviderPlatform.instance = _FakePathProviderPlatform(
      tempDirectory.path,
    );
    FileSelectorPlatform.instance = selector;
    addTearDown(() {
      PathProviderPlatform.instance = originalPathProvider;
      FileSelectorPlatform.instance = originalFileSelector;
    });

    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
      now: DateTime.utc(2026, 12, 19, 12),
    );

    final service = BackupService(
      eventStore: store,
      fileService: SystemBackupFileService(),
      clock: () => DateTime.utc(2026, 12, 19, 12),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-range')));
    await tester.pumpAndSettle();
    expect(find.text('Select range'), findsOneWidget);
    final Finder dec19 = find.bySemanticsLabel(RegExp('December 19, 2026'));
    expect(dec19, findsOneWidget);
    await tester.tap(dec19);
    await tester.pumpAndSettle();
    await tester.tap(dec19);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-save-path-input')),
    );
    await _pumpUntil(
      tester,
      () => _textFieldText(tester, 'backup-save-path-input').isNotEmpty,
    );
    final String prefilledPath = _textFieldText(
      tester,
      'backup-save-path-input',
    );
    expect(
      prefilledPath,
      startsWith(
        '${tempDirectory.path}${Platform.pathSeparator}'
        '${SystemBackupFileService.backupDirectoryName}'
        '${Platform.pathSeparator}wang_pu_tong_backup_',
      ),
    );
    expect(prefilledPath, endsWith('_range.json'));

    await tester.tap(
      find.byKey(const ValueKey<String>('backup-save-path-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-export-result')),
    );

    expect(find.byKey(const ValueKey<String>('backup-error')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(File(prefilledPath).existsSync(), isTrue);
    expect(
      isEncryptedBackupContent(File(prefilledPath).readAsStringSync()),
      isFalse,
    );
    expect(selector.getSaveLocationCalls, 0);
    expect(selector.openFileCalls, 0);
  });

  _testWidgetsAsWindows('Windows 选择加密备份导入：输入密码后重试导入成功', (
    WidgetTester tester,
  ) async {
    final Directory tempDirectory = Directory.systemTemp.createTempSync(
      'wpt-backup-win-encrypted-import-',
    );
    addTearDown(() {
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });

    final sourceStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(sourceStore.database.dispose);
    sourceStore.setMeta('store_id', 'store-1');
    sourceStore.setMeta('device_id', 'device-a');
    sourceStore.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
    );
    final String encryptedPath =
        '${tempDirectory.path}${Platform.pathSeparator}encrypted.wptbak';
    await tester.runAsync(() async {
      await BackupService(
        eventStore: sourceStore,
        fileService: SystemBackupFileService(),
        clock: () => DateTime.utc(2026, 6, 1, 8),
      ).export(passphrase: 'shop1234', savePath: encryptedPath);
    });
    expect(File(encryptedPath).existsSync(), isTrue);
    expect(
      isEncryptedBackupContent(File(encryptedPath).readAsStringSync()),
      isTrue,
    );

    final PathProviderPlatform originalPathProvider =
        PathProviderPlatform.instance;
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    final _FailOnCallFileSelector selector = _FailOnCallFileSelector();
    PathProviderPlatform.instance = _FakePathProviderPlatform(
      tempDirectory.path,
    );
    FileSelectorPlatform.instance = selector;
    addTearDown(() {
      PathProviderPlatform.instance = originalPathProvider;
      FileSelectorPlatform.instance = originalFileSelector;
    });

    final targetStore = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(targetStore.database.dispose);
    final service = BackupService(
      eventStore: targetStore,
      fileService: SystemBackupFileService(),
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => targetStore),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-import')));
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-import-path-input')),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-import-path-input')),
      encryptedPath,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-import-path-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
    );
    expect(find.text('输入备份密码'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await _pumpUntilVisible(
      tester,
      find.byKey(const ValueKey<String>('backup-import-report')),
    );

    expect(
      find.byKey(const ValueKey<String>('backup-import-report')),
      findsOneWidget,
    );
    expect(
      find.textContaining('总记录 1 · 导入 1 · 重复 0 · 冲突 0 · 拒绝 0'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    expect(selector.openFileCalls, 0);
    expect(selector.getSaveLocationCalls, 0);
    expect(targetStore.count(), 1);
    expect(targetStore.meta('store_id'), 'store-1');
  });

  _testWidgetsAsPlatform(TargetPlatform.linux, '导出系统对话框超时后显示超时提示与「重试」「返回」入口', (
    WidgetTester tester,
  ) async {
    final FileSelectorPlatform originalFileSelector =
        FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = _PendingSaveFileSelector(
      Completer<FileSaveLocation?>().future,
    );
    addTearDown(() => FileSelectorPlatform.instance = originalFileSelector);

    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final service = BackupService(
      eventStore: store,
      fileService: SystemBackupFileService(
        filePickerTimeout: Duration(milliseconds: 10),
      ),
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pump();
    final Finder errorFinder = find.byKey(
      const ValueKey<String>('backup-error'),
    );
    for (
      var attempt = 0;
      attempt < 20 && errorFinder.evaluate().isEmpty;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(errorFinder, findsOneWidget);
    final String errorText = tester.widget<Text>(errorFinder).data!;
    expect(errorText, contains('系统文件对话框等待超时'));
    expect(errorText, isNot(contains('系统窗口')));
    expect(
      find.byKey(const ValueKey<String>('backup-error-retry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-error-return')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('backup-error-return')));
    await tester.pump();
    expect(errorFinder, findsNothing);
  });

  testWidgets('空账本全量导出显示备份成功反馈与下一步指引', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final fileService = _FakeBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'backup-pass-1',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'backup-pass-1',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('backup-export-counts')),
          )
          .data,
      '本次备份：商品 0 个 · 订单 0 笔 · 班次 0 个',
    );
    expect(find.textContaining('已导出'), findsNothing);
    final String exportPath = fileService.files.keys.single;
    expect(
      tester
          .widget<Text>(
            find.byKey(
              const ValueKey<String>('backup-export-location-guidance'),
            ),
          )
          .data,
      contains(backupFileBaseName(exportPath)),
    );
    final String shareHint = tester
        .widget<Text>(
          find.byKey(const ValueKey<String>('backup-export-share-hint')),
        )
        .data!;
    expect(shareHint, contains('分享/另存'));
    expect(shareHint, contains('外部存储'));
    final String emptyGuidance = tester
        .widget<Text>(
          find.byKey(const ValueKey<String>('backup-export-empty-guidance')),
        )
        .data!;
    expect(emptyGuidance, contains('请先去「商品」页建商品'));
    expect(emptyGuidance, contains('开单'));
    expect(
      find.byKey(const ValueKey<String>('backup-success-hint')),
      findsOneWidget,
    );
    expect(find.text('备份成功'), findsOneWidget);
    expect(fileService.files, hasLength(1));
    expect(isEncryptedBackupContent(fileService.files.values.single), isTrue);
  });

  testWidgets('非空账本全量导出展示非零业务数量且不显示空账本指引', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.unit.created',
      payload: _productPayload(),
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'shift.opened',
      payload: _shiftOpenPayload(),
    );
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'sale.committed',
      payload: _salePayload(),
    );

    final fileService = _FakeBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'backup-pass-1',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'backup-pass-1',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('backup-export-counts')),
          )
          .data,
      '本次备份：商品 1 个 · 订单 1 笔 · 班次 1 个',
    );
    expect(
      find.byKey(const ValueKey<String>('backup-export-empty-guidance')),
      findsNothing,
    );
    expect(find.textContaining('已导出'), findsNothing);
  });

  testWidgets('按时间范围导出不显示业务数量与空账本指引', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    store.appendNew(
      storeId: 'store-1',
      deviceId: 'device-a',
      type: 'stock.moved',
      payload: _movementPayload(0),
      now: DateTime.utc(2020, 1, 2),
    );

    final fileService = _FakeBackupFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-range')));
    await tester.pumpAndSettle();
    final Finder todayCell = find.bySemanticsLabel(RegExp(r', Today$'));
    expect(todayCell, findsOneWidget);
    await tester.tap(todayCell);
    await tester.pumpAndSettle();
    await tester.tap(todayCell);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-export-counts')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-export-empty-guidance')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-export-location-guidance')),
      findsNothing,
    );
    expect(fileService.files.keys.single, contains('_range'));
  });

  testWidgets('导出失败时显示错误且不显示成功反馈', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');

    final fileService = _FailingSaveFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'backup-pass-1',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'backup-pass-1',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pumpAndSettle();

    final Finder errorFinder = find.byKey(
      const ValueKey<String>('backup-error'),
    );
    expect(errorFinder, findsOneWidget);
    expect(tester.widget<Text>(errorFinder).data, contains('导出失败：'));
    expect(
      find.byKey(const ValueKey<String>('backup-success-hint')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-export-counts')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsNothing,
    );
    expect(fileService.files, isEmpty);
  });

  testWidgets('应用从后台回到前台时取消等待系统文件对话框并显示取消文案', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final fileService = _PendingSaveFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsOneWidget,
    );

    // ignore: invalid_use_of_protected_member
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    // ignore: invalid_use_of_protected_member
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('backup-error')))
          .data,
      '已取消等待系统文件对话框',
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('backup-export-all')),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('系统对话框结果先于应用回到前台到达时不被误取消', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final fileService = _PendingSaveFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsOneWidget,
    );

    // ignore: invalid_use_of_protected_member
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    fileService.save.complete('/fake/result.wptbak');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // ignore: invalid_use_of_protected_member
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey<String>('backup-error')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
  });

  testWidgets('未经历后台态的 resumed 不取消系统对话框等待', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final fileService = _PendingSaveFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsOneWidget,
    );

    // ignore: invalid_use_of_protected_member
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey<String>('backup-error')), findsNothing);
  });

  testWidgets('注入短 pickerWaitTimeout 到期后退出等待并显示超时文案', (
    WidgetTester tester,
  ) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final fileService = _PendingSaveFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
          backupControllerProvider.overrideWith(
            () => BackupController(
              pickerWaitTimeout: const Duration(milliseconds: 20),
            ),
          ),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 5));
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsOneWidget,
    );

    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsNothing,
    );
    final Finder errorFinder = find.byKey(
      const ValueKey<String>('backup-error'),
    );
    expect(errorFinder, findsOneWidget);
    expect(
      tester.widget<Text>(errorFinder).data,
      '系统文件对话框等待超时，请点击「重试」重新操作，或点击「返回」。',
    );
    expect(
      find.byKey(const ValueKey<String>('backup-error-retry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-error-return')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('backup-export-result')),
      findsNothing,
    );
  });

  testWidgets('页面 dispose 时移除生命周期 observer', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta('store_id', 'store-1');
    store.setMeta('device_id', 'device-a');
    final fileService = _PendingSaveFileService();
    final service = BackupService(
      eventStore: store,
      fileService: fileService,
      clock: () => DateTime.utc(2026, 6, 1, 8),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => store),
          backupServiceProvider.overrideWith((Ref ref) async => service),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('backup-export-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-input')),
      'shop1234',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm-input')),
      'shop1234',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('backup-passphrase-confirm')),
    );
    // 让 PBKDF2 的 1ms 让出定时器跑完，停在 pending 的 saveExport 上，避免测试结束时残留 timer。
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.byKey(const ValueKey<String>('backup-picker-waiting')),
      findsOneWidget,
    );

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();
    // ignore: invalid_use_of_protected_member
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
