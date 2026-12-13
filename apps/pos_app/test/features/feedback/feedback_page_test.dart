import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/app.dart';
import 'package:pos_app/app/device/device_info.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/app/logging/app_logger.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/feedback/data/feedback_diagnostics_collector.dart';
import 'package:pos_app/features/feedback/data/feedback_export_service.dart';
import 'package:pos_app/features/feedback/domain/feedback_models.dart';
import 'package:pos_app/features/feedback/feedback_page.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';

void main() {
  test('反馈文件名包含 UTC 时间戳', () {
    expect(
      feedbackMarkdownFileName(DateTime.utc(2026, 12, 13, 4, 5, 6, 7)),
      'wanputong-feedback-2026-12-13T04-05-06-007Z.md',
    );
  });

  group('FeedbackPage', () {
    testWidgets('描述为空时导出按钮禁用，输入后启用', (WidgetTester tester) async {
      await _pumpPage(tester);

      expect(_button(tester, 'feedback-copy').onPressed, isNull);
      expect(_button(tester, 'feedback-share').onPressed, isNull);
      expect(_button(tester, 'feedback-save').onPressed, isNull);

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '收银时偶发闪退',
      );
      await tester.pump();

      expect(_button(tester, 'feedback-copy').onPressed, isNotNull);
      expect(_button(tester, 'feedback-share').onPressed, isNotNull);
      expect(_button(tester, 'feedback-save').onPressed, isNotNull);
    });

    testWidgets('诊断信息默认附带且可预览、可关闭', (WidgetTester tester) async {
      await _pumpPage(tester);

      expect(
        find.byKey(const ValueKey<String>('feedback-diagnostics-preview')),
        findsOneWidget,
      );
      expect(find.textContaining('应用版本：0.1.0'), findsOneWidget);
      expect(find.textContaining('设备型号：Pixel 8'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-diagnostics-toggle')),
      );
      await tester.pumpAndSettle();

      expect(find.text('关闭后将不带诊断信息，可能影响问题定位。仍要关闭？'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('feedback-diagnostics-preview')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-diagnostics-toggle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('仍要关闭'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('feedback-diagnostics-preview')),
        findsNothing,
      );
    });

    testWidgets('诊断预览可展开最近日志', (WidgetTester tester) async {
      await _pumpPage(tester);

      expect(
        find.byKey(const ValueKey<String>('feedback-diagnostics-logs')),
        findsOneWidget,
      );
      expect(find.text('最近日志（1 条）'), findsOneWidget);

      await tester.tap(find.text('最近日志（1 条）'));
      await tester.pumpAndSettle();

      expect(find.textContaining('INFO 应用启动'), findsOneWidget);
    });

    testWidgets('复制生成反馈包并提示成功', (WidgetTester tester) async {
      final _FakeFeedbackExportService service = await _pumpPage(tester);
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '希望支持小票自定义',
      );
      await tester.tap(find.text('功能建议'));
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey<String>('feedback-copy')));
      await tester.pumpAndSettle();

      expect(service.copiedText, isNotNull);
      expect(service.copiedText, contains('类型：功能建议'));
      expect(service.copiedText, contains('描述：希望支持小票自定义'));
      expect(service.copiedText, contains('## 诊断信息'));
      expect(service.copiedText, contains('| 应用版本 | 0.1.0 |'));
      expect(find.text('反馈内容已复制'), findsOneWidget);
    });

    testWidgets('关闭诊断开关后反馈包不含诊断信息', (WidgetTester tester) async {
      final _FakeFeedbackExportService service = await _pumpPage(tester);
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '建议增加批量导入',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-diagnostics-toggle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('仍要关闭'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('feedback-copy')));
      await tester.pumpAndSettle();

      expect(service.copiedText, contains('未包含诊断信息。'));
      expect(service.copiedText, isNot(contains('| 应用版本 |')));
    });

    testWidgets('诊断采集中导出会等待完成后包含诊断', (WidgetTester tester) async {
      final Completer<FeedbackDiagnostics> completer =
          Completer<FeedbackDiagnostics>();
      final _FakeFeedbackExportService service = await _pumpPage(
        tester,
        diagnosticsFactory: (Ref ref) => completer.future,
        settle: false,
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '诊断采集中导出',
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey<String>('feedback-copy')));
      await tester.pump();

      expect(service.copiedText, isNull);
      expect(_button(tester, 'feedback-copy').onPressed, isNull);

      completer.complete(_diagnostics());
      await tester.pumpAndSettle();

      expect(service.copiedText, contains('| 应用版本 | 0.1.0 |'));
      expect(find.text('反馈内容已复制'), findsOneWidget);
    });

    testWidgets('诊断采集失败时不导出并提示关闭诊断后重试', (WidgetTester tester) async {
      final _FakeFeedbackExportService service = await _pumpPage(
        tester,
        diagnosticsFactory: (Ref ref) =>
            Future<FeedbackDiagnostics>.error(StateError('diagnostics failed')),
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '诊断采集失败',
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey<String>('feedback-copy')));
      await tester.pumpAndSettle();

      expect(service.copiedText, isNull);
      expect(find.textContaining('诊断信息采集失败'), findsOneWidget);
      expect(find.textContaining('可关闭「附带诊断信息」后导出'), findsOneWidget);
    });

    testWidgets('诊断采集中关闭诊断开关后仍可导出', (WidgetTester tester) async {
      final Completer<FeedbackDiagnostics> completer =
          Completer<FeedbackDiagnostics>();
      final _FakeFeedbackExportService service = await _pumpPage(
        tester,
        diagnosticsFactory: (Ref ref) => completer.future,
        settle: false,
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '不附带诊断导出',
      );
      await tester.pump();

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-diagnostics-toggle')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('仍要关闭'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byKey(const ValueKey<String>('feedback-copy')));
      await tester.pumpAndSettle();

      expect(service.copiedText, contains('未包含诊断信息。'));
      expect(service.copiedText, isNot(contains('| 应用版本 |')));
    });

    testWidgets('系统分享不可用时回退到剪贴板', (WidgetTester tester) async {
      final _FakeFeedbackExportService service = await _pumpPage(
        tester,
        shareResult: FeedbackShareResult.unavailable,
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '打印小票缺页',
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pumpAndSettle();

      expect(service.sharedText, isNotNull);
      expect(service.copiedText, service.sharedText);
      expect(find.text('系统分享不可用，已复制到剪贴板'), findsOneWidget);
    });

    testWidgets('保存 Markdown 使用默认文件名并提示路径', (WidgetTester tester) async {
      final _FakeFeedbackExportService service = await _pumpPage(tester);
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '导出反馈文件',
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey<String>('feedback-save')));
      await tester.pumpAndSettle();

      expect(service.savedName, isNotNull);
      expect(service.savedName, startsWith('wanputong-feedback-'));
      expect(service.savedName, endsWith('.md'));
      expect(service.savedContent, contains('# 旺铺通意见反馈'));
      expect(find.textContaining('反馈文件已保存到'), findsOneWidget);
    });

    testWidgets('设置页意见反馈入口可进入反馈页', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final AppLogger logger = AppLogger();
      addTearDown(logger.dispose);
      final store = SqliteEventStore(openInMemoryLedgerDatabase());
      addTearDown(store.database.dispose);
      final ProductRepository productRepository = ProductRepository(
        eventStore: store,
        projectionStore: SqliteProjectionStore(store),
        storeId: 'store-test',
        deviceId: 'device-test',
      );
      final CheckoutRepository checkoutRepository = CheckoutRepository(
        eventStore: store,
        localStore: CheckoutLocalStore(store.database),
        productRepository: productRepository,
        permissions: CheckoutPermissions(store),
        storeId: 'store-test',
        deviceId: 'device-test',
      );
      final _FakeFeedbackExportService service = _FakeFeedbackExportService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eventStoreProvider.overrideWith((Ref ref) async => store),
            deviceInfoProvider.overrideWithValue(
              const DeviceInfo(
                appVersion: '9.9.9',
                platform: 'android',
                osVersion: 'Android 14',
                processorCount: 8,
                dartVersion: 'Dart 3.14.3',
              ),
            ),
            appLoggerProvider.overrideWithValue(logger),
            productRepositoryProvider.overrideWith(
              (Ref ref) async => productRepository,
            ),
            checkoutRepositoryProvider.overrideWith(
              (Ref ref) async => checkoutRepository,
            ),
            feedbackDiagnosticsProvider.overrideWith(
              (Ref ref) async => _diagnostics(),
            ),
            feedbackExportServiceProvider.overrideWithValue(service),
          ],
          child: const WangPuTongApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('nav-settings')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('settings-feedback')),
        200,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('settings-feedback')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('settings-feedback')));
      await tester.pumpAndSettle();

      expect(find.text('意见反馈'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('feedback-description')),
        findsOneWidget,
      );
    });
  });
}

Future<_FakeFeedbackExportService> _pumpPage(
  WidgetTester tester, {
  FeedbackShareResult shareResult = FeedbackShareResult.shared,
  Future<FeedbackDiagnostics> Function(Ref ref)? diagnosticsFactory,
  bool settle = true,
}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final _FakeFeedbackExportService service = _FakeFeedbackExportService()
    ..shareResult = shareResult;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        feedbackDiagnosticsProvider.overrideWith(
          diagnosticsFactory ?? (Ref ref) async => _diagnostics(),
        ),
        feedbackExportServiceProvider.overrideWithValue(service),
      ],
      child: const MaterialApp(home: FeedbackPage()),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return service;
}

OutlinedButton _button(WidgetTester tester, String key) {
  return tester.widget<OutlinedButton>(find.byKey(ValueKey<String>(key)));
}

FeedbackDiagnostics _diagnostics() {
  return FeedbackDiagnostics(
    generatedAt: DateTime.utc(2026, 12, 13, 4),
    appVersion: '0.1.0',
    buildCommit: 'abc1234',
    buildTimestamp: '2026-12-13T00:00:00Z',
    platform: 'android',
    osVersion: 'Android 14',
    processorCount: 8,
    deviceModel: 'Pixel 8',
    storeIdHash: 'aabbccddeeff',
    deviceIdHash: '112233445566',
    topology: StoreTopology.standalone,
    role: StoreRole.terminal,
    pairedDeviceCount: 0,
    lastSuccessfulSyncAt: null,
    syncFailureCount: 0,
    syncGapEventCount: 0,
    eventCount: 42,
    lastEventAt: DateTime.utc(2026, 12, 13, 3, 59),
    recentLogs: const <String>['[2026-12-13T03:59:00.000Z] INFO 应用启动'],
  );
}

class _FakeFeedbackExportService implements FeedbackExportService {
  String? copiedText;
  String? sharedText;
  String? savedName;
  String? savedContent;
  FeedbackShareResult shareResult = FeedbackShareResult.shared;

  @override
  Future<void> copyText(String text) async {
    copiedText = text;
  }

  @override
  Future<FeedbackShareResult> shareText(String text, {String? subject}) async {
    sharedText = text;
    return shareResult;
  }

  @override
  Future<String?> saveMarkdown(String suggestedName, String content) async {
    savedName = suggestedName;
    savedContent = content;
    return '/tmp/$suggestedName';
  }
}
