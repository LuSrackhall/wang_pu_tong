import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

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
import 'package:pos_app/features/feedback/application/feedback_history_controller.dart';
import 'package:pos_app/features/feedback/application/feedback_relay_providers.dart';
import 'package:pos_app/features/feedback/data/feedback_diagnostics_collector.dart';
import 'package:pos_app/features/feedback/data/feedback_export_service.dart';
import 'package:pos_app/features/feedback/data/feedback_history_store.dart';
import 'package:pos_app/features/feedback/data/feedback_relay_client.dart';
import 'package:pos_app/features/feedback/domain/feedback_models.dart';
import 'package:pos_app/features/feedback/domain/feedback_status.dart';
import 'package:pos_app/features/feedback/feedback_page.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';

void main() {
  test('反馈 ZIP 文件名包含 UTC 时间戳', () {
    expect(
      feedbackZipFileName(DateTime.utc(2026, 12, 13, 4, 5, 6, 7)),
      'wanputong-feedback-2026-12-13T04-05-06-007Z.zip',
    );
  });

  group('FeedbackPage', () {
    testWidgets('描述为空时导出按钮禁用，输入后启用', (WidgetTester tester) async {
      await _pumpPage(tester);

      expect(find.byKey(const ValueKey<String>('feedback-copy')), findsNothing);
      expect(_button(tester, 'feedback-share').onPressed, isNull);
      expect(_button(tester, 'feedback-save').onPressed, isNull);

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '收银时偶发闪退',
      );
      await tester.pump();

      expect(_button(tester, 'feedback-share').onPressed, isNotNull);
      expect(_button(tester, 'feedback-save').onPressed, isNotNull);
    });

    testWidgets('反馈类型包含问题、建议、使用咨询与其他', (WidgetTester tester) async {
      await _pumpPage(tester);

      expect(find.text('问题'), findsOneWidget);
      expect(find.text('建议'), findsOneWidget);
      expect(find.text('使用咨询'), findsOneWidget);
      expect(find.text('其他'), findsOneWidget);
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

    testWidgets('添加图片后可预览、计数与删除', (WidgetTester tester) async {
      final _FakeFeedbackExportService service = await _pumpPage(
        tester,
        imagesToPick: <FeedbackAttachment>[
          _attachment('photo-1.png'),
          _attachment('photo-2.png'),
        ],
      );

      expect(find.text('0/3'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await tester.pumpAndSettle();

      expect(service.pickCalls, 1);
      expect(find.text('2/3'), findsOneWidget);
      expect(find.text('photo-1.png'), findsOneWidget);
      expect(find.text('photo-2.png'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-remove-image-0')),
      );
      await tester.pumpAndSettle();

      expect(find.text('1/3'), findsOneWidget);
      expect(find.text('photo-1.png'), findsNothing);
      expect(find.text('photo-2.png'), findsOneWidget);
    });

    testWidgets('最多添加 3 张图片，达到上限后禁用添加', (WidgetTester tester) async {
      await _pumpPage(
        tester,
        imagesToPick: <FeedbackAttachment>[
          _attachment('a.png'),
          _attachment('b.png'),
          _attachment('c.png'),
          _attachment('d.png'),
        ],
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await tester.pumpAndSettle();

      expect(find.text('3/3'), findsOneWidget);
      expect(find.text('a.png'), findsOneWidget);
      expect(find.text('d.png'), findsNothing);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const ValueKey<String>('feedback-add-image')),
            )
            .onPressed,
        isNull,
      );
    });

    testWidgets('不支持图片选择的平台给出明确提示', (WidgetTester tester) async {
      await _pumpPage(tester, pickError: UnimplementedError('unsupported'));

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await tester.pumpAndSettle();

      expect(find.text('当前平台暂不支持选择图片'), findsOneWidget);
    });

    testWidgets('完整反馈包预览包含最近日志与附件清单', (WidgetTester tester) async {
      await _pumpPage(
        tester,
        imagesToPick: <FeedbackAttachment>[_attachment('preview.png')],
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '预览反馈包',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('完整反馈包预览'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('feedback-preview-thumbnail-0')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(
            const ValueKey<String>('feedback-preview-thumbnail-0'),
          ),
          matching: find.text('preview.png'),
        ),
        findsOneWidget,
      );
      final SelectableText preview = tester.widget<SelectableText>(
        find.byKey(const ValueKey<String>('feedback-package-preview-text')),
      );
      expect(preview.data, contains('## 图片附件'));
      expect(preview.data, contains('- 图片 1：preview.png'));
      expect(preview.data, contains('## 最近日志（最多 100 条）'));
      expect(preview.data, contains('INFO 应用启动'));
    });

    testWidgets('缩略图使用真实文件图像并能解码 PNG', (WidgetTester tester) async {
      // 真实文件 IO 必须走 runAsync，否则在 testWidgets 的伪异步 zone 里永不完成。
      final Directory dir = (await tester.runAsync(() async {
        final Directory created = await Directory.systemTemp.createTemp(
          'wpt-thumb',
        );
        await File('${created.path}/real.png').writeAsBytes(_tinyPngBytes);
        return created;
      }))!;
      addTearDown(() => dir.delete(recursive: true));
      final String imagePath = '${dir.path}/real.png';

      await _pumpPage(
        tester,
        imagesToPick: <FeedbackAttachment>[
          FeedbackAttachment(path: imagePath, name: 'real.png'),
        ],
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '真实缩略图',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('完整反馈包预览'));
      await tester.pumpAndSettle();

      final Finder thumbnail = find.byKey(
        const ValueKey<String>('feedback-preview-thumbnail-0'),
      );
      expect(thumbnail, findsOneWidget);
      // 缩略图使用 Image.file（RawImage）渲染，而非 errorBuilder 的占位图标。
      expect(
        find.descendant(of: thumbnail, matching: find.byType(RawImage)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: thumbnail,
          matching: find.byIcon(Icons.image_outlined),
        ),
        findsNothing,
      );

      // 临时文件确实是可解码的 1x1 PNG（非空占位），且缩略图指向该文件。
      await tester.runAsync(() async {
        final ui.Image decoded = await decodeImageFromList(_tinyPngBytes);
        expect(decoded.width, 1);
        expect(decoded.height, 1);
      });
      final Image image = tester.widget<Image>(
        find.descendant(of: thumbnail, matching: find.byType(Image)),
      );
      expect(image.image, isA<FileImage>());
      expect((image.image as FileImage).file.path, imagePath);
    });

    testWidgets('页面不再提供复制按钮', (WidgetTester tester) async {
      await _pumpPage(tester);

      expect(find.byKey(const ValueKey<String>('feedback-copy')), findsNothing);
      expect(find.text('复制文字（不含图片）'), findsNothing);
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

      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pumpAndSettle();

      expect(service.sharedContent, contains('未包含诊断信息。'));
      expect(service.sharedContent, isNot(contains('| 应用版本 |')));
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

      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pump();

      expect(service.sharedContent, isNull);
      expect(_button(tester, 'feedback-share').onPressed, isNull);

      completer.complete(_diagnostics());
      await tester.pumpAndSettle();

      expect(service.sharedContent, contains('| 应用版本 | 0.1.0 |'));
      expect(find.text('已打开系统分享（ZIP 反馈包）'), findsOneWidget);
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

      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pumpAndSettle();

      expect(service.sharedContent, isNull);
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

      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pumpAndSettle();

      expect(service.sharedContent, contains('未包含诊断信息。'));
      expect(service.sharedContent, isNot(contains('| 应用版本 |')));
    });

    testWidgets('系统分享不可用时提示改用导出反馈包', (WidgetTester tester) async {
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

      expect(service.sharedContent, isNotNull);
      expect(find.text('系统分享不可用，请使用「导出反馈包」保存 ZIP 后发送'), findsOneWidget);
    });

    testWidgets('发送反馈时生成并分享包含图片的 ZIP 包', (WidgetTester tester) async {
      final _FakeFeedbackExportService service = await _pumpPage(
        tester,
        imagesToPick: <FeedbackAttachment>[_attachment('share.png')],
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '带图分享',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pumpAndSettle();

      expect(service.sharedName, isNotNull);
      expect(service.sharedName, endsWith('.zip'));
      expect(service.sharedContent, contains('带图分享'));
      expect(service.sharedShareText, contains('1 张图片'));
      expect(service.sharedAttachments, hasLength(1));
      expect(service.sharedAttachments.single.name, 'share.png');
      expect(find.text('已打开系统分享（ZIP 反馈包含 1 张图片）'), findsOneWidget);
    });

    testWidgets('导出反馈包保存 ZIP 并提示图片数量', (WidgetTester tester) async {
      final _FakeFeedbackExportService service = await _pumpPage(
        tester,
        imagesToPick: <FeedbackAttachment>[_attachment('export.png')],
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '导出反馈文件',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('feedback-save')));
      await tester.pumpAndSettle();

      expect(service.savedName, isNotNull);
      expect(service.savedName, startsWith('wanputong-feedback-'));
      expect(service.savedName, endsWith('.zip'));
      expect(service.savedContent, contains('# 旺铺通意见反馈'));
      expect(service.savedAttachments, hasLength(1));
      expect(service.savedAttachments.single.name, 'export.png');
      expect(find.textContaining('反馈包 ZIP 已保存到'), findsOneWidget);
      expect(find.textContaining('含 1 张图片'), findsOneWidget);
    });

    testWidgets('不支持保存的平台隐藏导出按钮并提示使用发送反馈', (WidgetTester tester) async {
      await _pumpPage(tester, canSavePackage: false);

      expect(find.byKey(const ValueKey<String>('feedback-save')), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('feedback-save-unavailable')),
        findsOneWidget,
      );
    });

    testWidgets('进入页面生成并展示反馈编号，发送使用同一编号', (WidgetTester tester) async {
      final _FakeFeedbackExportService service = await _pumpPage(tester);
      final SelectableText feedbackId = tester.widget<SelectableText>(
        find.byKey(const ValueKey<String>('feedback-id')),
      );
      expect(feedbackId.data, matches(RegExp(r'^WPT-FB-\d{8}-[0-9A-Z]{6}$')));

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '反馈编号测试',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pumpAndSettle();

      expect(
        service.sharedContent,
        contains('feedback_id: ${feedbackId.data}'),
      );
      expect(service.sharedContent, contains('反馈编号：${feedbackId.data}'));
    });

    testWidgets('发送成功后写入本地历史', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore historyStore =
          _FakeFeedbackHistoryStore();
      final _FakeFeedbackExportService service = await _pumpPage(
        tester,
        historyStore: historyStore,
      );
      final SelectableText feedbackId = tester.widget<SelectableText>(
        find.byKey(const ValueKey<String>('feedback-id')),
      );

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '希望支持批量导入',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pumpAndSettle();

      expect(service.sharedContent, isNotNull);
      expect(historyStore.entries, hasLength(1));
      final FeedbackHistoryEntry entry = historyStore.entries.single;
      expect(entry.feedbackId, feedbackId.data);
      expect(entry.kind, FeedbackKind.issue);
      expect(entry.description, '希望支持批量导入');
      expect(entry.status, FeedbackIssueState.unknown);
    });

    testWidgets('分享成功后写入本地历史', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore historyStore =
          _FakeFeedbackHistoryStore();
      await _pumpPage(tester, historyStore: historyStore);
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '分享反馈',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pumpAndSettle();

      expect(historyStore.entries, hasLength(1));
      expect(historyStore.entries.single.description, '分享反馈');
    });

    testWidgets('取消导出时不写入本地历史', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore historyStore =
          _FakeFeedbackHistoryStore();
      await _pumpPage(tester, historyStore: historyStore, cancelSave: true);
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '取消导出',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('feedback-save')));
      await tester.pumpAndSettle();

      expect(historyStore.entries, isEmpty);
    });

    testWidgets('未配置中继时隐藏在线提交按钮', (WidgetTester tester) async {
      await _pumpPage(tester);

      expect(
        find.byKey(const ValueKey<String>('feedback-submit-online')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('feedback-online-privacy')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('feedback-share')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey<String>('feedback-copy')), findsNothing);
    });

    testWidgets('中继可用时展示在线提交与隐私说明', (WidgetTester tester) async {
      await _pumpPage(tester, relayClient: _FakeFeedbackRelayClient());

      expect(
        find.byKey(const ValueKey<String>('feedback-submit-online')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('feedback-online-privacy')),
        findsOneWidget,
      );
      expect(find.textContaining('不含联系方式'), findsOneWidget);
      expect(find.textContaining('图片会上传为公开 GitHub 附件'), findsOneWidget);
    });

    testWidgets('在线提交成功后写入 accepted 状态与 Issue 编号', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore historyStore =
          _FakeFeedbackHistoryStore();
      final _FakeFeedbackRelayClient relay = _FakeFeedbackRelayClient();
      await _pumpPage(tester, relayClient: relay, historyStore: historyStore);
      final SelectableText feedbackId = tester.widget<SelectableText>(
        find.byKey(const ValueKey<String>('feedback-id')),
      );

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '在线提交反馈',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-submit-online')),
      );
      await tester.pumpAndSettle();

      expect(relay.submitted, hasLength(1));
      expect(relay.submitted.single.feedbackId, feedbackId.data);
      expect(historyStore.entries, hasLength(1));
      final FeedbackHistoryEntry entry = historyStore.entries.single;
      expect(entry.status, FeedbackIssueState.accepted);
      expect(entry.issueNumber, 42);
      expect(
        entry.issueUrl,
        'https://github.com/LuSrackhall/wang_pu_tong/issues/42',
      );
      expect(find.textContaining('Issue #42'), findsOneWidget);
      expect(_button(tester, 'feedback-submit-online').onPressed, isNull);
    });

    testWidgets('在线提交失败保留本地记录并提示手动分享', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore historyStore =
          _FakeFeedbackHistoryStore();
      final _FakeFeedbackRelayClient relay = _FakeFeedbackRelayClient()
        ..error = const FeedbackRelayException(
          '在线提交超时，请检查网络后重试',
          code: 'timeout',
        );
      await _pumpPage(tester, relayClient: relay, historyStore: historyStore);

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '超时反馈',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-submit-online')),
      );
      await tester.pumpAndSettle();

      expect(historyStore.entries, hasLength(1));
      expect(historyStore.entries.single.status, FeedbackIssueState.unknown);
      expect(find.textContaining('在线提交超时'), findsOneWidget);
      expect(find.textContaining('手动提交'), findsNothing);
      expect(find.textContaining('「发送反馈」或「导出反馈包」提交'), findsOneWidget);
      expect(_button(tester, 'feedback-submit-online').onPressed, isNotNull);
      expect(
        find.byKey(const ValueKey<String>('feedback-share')),
        findsOneWidget,
      );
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
            deviceInfoProvider.overrideWith(
              (Ref ref) async => const DeviceInfo(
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
      expect(find.textContaining('可在应用内查看处理进度'), findsOneWidget);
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
  List<FeedbackAttachment> imagesToPick = const <FeedbackAttachment>[],
  Object? pickError,
  bool canSavePackage = true,
  bool cancelSave = false,
  _FakeFeedbackHistoryStore? historyStore,
  FeedbackRelayClient? relayClient,
}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final _FakeFeedbackExportService service = _FakeFeedbackExportService()
    ..shareResult = shareResult
    ..imagesToPick = imagesToPick
    ..pickError = pickError
    ..canSavePackage = canSavePackage
    ..cancelSave = cancelSave;
  final _FakeFeedbackHistoryStore history =
      historyStore ?? _FakeFeedbackHistoryStore();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        feedbackDiagnosticsProvider.overrideWith(
          diagnosticsFactory ?? (Ref ref) async => _diagnostics(),
        ),
        feedbackExportServiceProvider.overrideWithValue(service),
        feedbackHistoryStoreProvider.overrideWithValue(history),
        feedbackRelayClientProvider.overrideWithValue(
          relayClient ?? const _UnavailableFeedbackRelayClient(),
        ),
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

ButtonStyleButton _button(WidgetTester tester, String key) {
  return tester.widget<ButtonStyleButton>(find.byKey(ValueKey<String>(key)));
}

FeedbackAttachment _attachment(String name) {
  return FeedbackAttachment(path: '/tmp/$name', name: name);
}

// 1x1 透明 PNG，用于验证缩略图真实解码。
final Uint8List _tinyPngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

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
  String? sharedName;
  String? sharedContent;
  String? sharedShareText;
  List<FeedbackAttachment> sharedAttachments = const <FeedbackAttachment>[];
  String? savedName;
  String? savedContent;
  List<FeedbackAttachment> savedAttachments = const <FeedbackAttachment>[];
  FeedbackShareResult shareResult = FeedbackShareResult.shared;
  List<FeedbackAttachment> imagesToPick = const <FeedbackAttachment>[];
  Object? pickError;
  int pickCalls = 0;
  bool cancelSave = false;

  @override
  bool canSavePackage = true;

  @override
  Future<FeedbackShareResult> sharePackage(
    String suggestedName,
    String content, {
    String? subject,
    String? shareText,
    List<FeedbackAttachment> attachments = const <FeedbackAttachment>[],
  }) async {
    sharedName = suggestedName;
    sharedContent = content;
    sharedShareText = shareText;
    sharedAttachments = attachments;
    return shareResult;
  }

  @override
  Future<String?> savePackage(
    String suggestedName,
    String content, {
    List<FeedbackAttachment> attachments = const <FeedbackAttachment>[],
  }) async {
    if (cancelSave) {
      return null;
    }
    savedName = suggestedName;
    savedContent = content;
    savedAttachments = attachments;
    return '/tmp/$suggestedName';
  }

  @override
  Future<List<FeedbackAttachment>> pickImages({
    int maxCount = FeedbackDraft.maxAttachments,
  }) async {
    pickCalls += 1;
    final Object? error = pickError;
    if (error != null) {
      throw error;
    }
    return imagesToPick.take(maxCount).toList(growable: false);
  }
}

class _UnavailableFeedbackRelayClient implements FeedbackRelayClient {
  const _UnavailableFeedbackRelayClient();

  @override
  bool get isAvailable => false;

  @override
  Future<FeedbackRelayResult> submit(FeedbackPackage package) async {
    throw const FeedbackRelayException('未配置反馈中继地址');
  }
}

class _FakeFeedbackRelayClient implements FeedbackRelayClient {
  final List<FeedbackPackage> submitted = <FeedbackPackage>[];
  FeedbackRelayException? error;
  FeedbackRelayResult result = const FeedbackRelayResult(
    issueNumber: 42,
    issueUrl: 'https://github.com/LuSrackhall/wang_pu_tong/issues/42',
  );

  @override
  bool get isAvailable => true;

  @override
  Future<FeedbackRelayResult> submit(FeedbackPackage package) async {
    submitted.add(package);
    final FeedbackRelayException? failure = error;
    if (failure != null) {
      throw failure;
    }
    return result;
  }
}

class _FakeFeedbackHistoryStore implements FeedbackHistoryStore {
  final List<FeedbackHistoryEntry> entries = <FeedbackHistoryEntry>[];

  @override
  Future<List<FeedbackHistoryEntry>> load() async {
    return List<FeedbackHistoryEntry>.of(entries);
  }

  @override
  Future<void> upsert(FeedbackHistoryEntry entry) async {
    entries.removeWhere(
      (FeedbackHistoryEntry existing) =>
          existing.feedbackId == entry.feedbackId,
    );
    entries.add(entry);
  }
}
