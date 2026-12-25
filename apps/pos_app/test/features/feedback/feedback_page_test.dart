import 'dart:async';
import 'dart:convert';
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
import 'package:pos_app/features/feedback/application/feedback_draft_providers.dart';
import 'package:pos_app/features/feedback/application/feedback_history_controller.dart';
import 'package:pos_app/features/feedback/application/feedback_relay_providers.dart';
import 'package:pos_app/features/feedback/data/feedback_diagnostics_collector.dart';
import 'package:pos_app/features/feedback/data/feedback_draft_store.dart';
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
      final FileFeedbackDraftStore realStore = FileFeedbackDraftStore(
        directoryProvider: () async => Directory('${dir.path}/support'),
      );

      await _pumpPage(
        tester,
        draftStore: realStore,
        imagesToPick: <FeedbackAttachment>[
          FeedbackAttachment(path: imagePath, name: 'real.png'),
        ],
        settle: false,
      );
      await pumpRealUntil(
        tester,
        () => find
            .byKey(const ValueKey<String>('feedback-description'))
            .evaluate()
            .isNotEmpty,
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '真实缩略图',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await pumpRealUntil(tester, () => find.text('1/3').evaluate().isNotEmpty);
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

      // 临时文件确实是可解码的 1x1 PNG（非空占位）。
      await tester.runAsync(() async {
        final ui.Image decoded = await decodeImageFromList(_tinyPngBytes);
        expect(decoded.width, 1);
        expect(decoded.height, 1);
      });
      final Image image = tester.widget<Image>(
        find.descendant(of: thumbnail, matching: find.byType(Image)),
      );
      expect(image.image, isA<FileImage>());
      final String cachedPath = (image.image as FileImage).file.path;
      expect(cachedPath, isNot(imagePath));
      expect(cachedPath, contains('draft_attachments'));
      final bool cachedExists = (await tester.runAsync(
        () => File(cachedPath).exists(),
      ))!;
      expect(cachedExists, isTrue);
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

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsOneWidget,
      );
      expect(service.sharedContent, contains('未包含诊断信息。'));
      expect(service.sharedContent, isNot(contains('| 应用版本 |')));

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-keep-draft-no')),
      );
      await tester.pumpAndSettle();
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

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsOneWidget,
      );
      expect(service.sharedContent, contains('| 应用版本 | 0.1.0 |'));
      expect(find.text('已打开系统分享（ZIP 反馈包）'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-keep-draft-no')),
      );
      await tester.pumpAndSettle();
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
      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsNothing,
      );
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

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsOneWidget,
      );
      expect(service.sharedContent, contains('未包含诊断信息。'));
      expect(service.sharedContent, isNot(contains('| 应用版本 |')));

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-keep-draft-no')),
      );
      await tester.pumpAndSettle();
    });

    testWidgets('系统分享不可用时提示改用导出反馈包', (WidgetTester tester) async {
      final InMemoryFeedbackDraftStore draftStore =
          InMemoryFeedbackDraftStore();
      final _FakeFeedbackExportService service = await _pumpPage(
        tester,
        shareResult: FeedbackShareResult.unavailable,
        draftStore: draftStore,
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
      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsNothing,
      );
      final String currentFeedbackId = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      final List<FeedbackDraftRecord> drafts = await draftStore.list();
      expect(drafts, isNotEmpty);
      expect(
        drafts.any(
          (FeedbackDraftRecord draft) => draft.feedbackId == currentFeedbackId,
        ),
        isTrue,
      );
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

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsOneWidget,
      );
      expect(service.sharedName, isNotNull);
      expect(service.sharedName, endsWith('.zip'));
      expect(service.sharedContent, contains('带图分享'));
      expect(service.sharedShareText, contains('1 张图片'));
      expect(service.sharedAttachments, hasLength(1));
      expect(service.sharedAttachments.single.name, 'share.png');
      expect(find.text('已打开系统分享（ZIP 反馈包含 1 张图片）'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-keep-draft-no')),
      );
      await tester.pumpAndSettle();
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

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsOneWidget,
      );
      expect(service.savedName, isNotNull);
      expect(service.savedName, startsWith('wanputong-feedback-'));
      expect(service.savedName, endsWith('.zip'));
      expect(service.savedContent, contains('# 旺铺通意见反馈'));
      expect(service.savedAttachments, hasLength(1));
      expect(service.savedAttachments.single.name, 'export.png');
      expect(find.textContaining('反馈包 ZIP 已保存到'), findsOneWidget);
      expect(find.textContaining('含 1 张图片'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-keep-draft-no')),
      );
      await tester.pumpAndSettle();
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
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsOneWidget,
      );
      expect(
        service.sharedContent,
        contains('feedback_id: ${feedbackId.data}'),
      );
      expect(service.sharedContent, contains('反馈编号：${feedbackId.data}'));

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-keep-draft-no')),
      );
      await tester.pumpAndSettle();
      final SelectableText newFeedbackId = tester.widget<SelectableText>(
        find.byKey(const ValueKey<String>('feedback-id')),
      );
      expect(newFeedbackId.data, isNot(feedbackId.data));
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

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsOneWidget,
      );
      expect(service.sharedContent, isNotNull);
      expect(historyStore.entries, hasLength(1));
      final FeedbackHistoryEntry entry = historyStore.entries.single;
      expect(entry.feedbackId, feedbackId.data);
      expect(entry.kind, FeedbackKind.issue);
      expect(entry.description, '希望支持批量导入');
      expect(entry.status, FeedbackIssueState.unknown);

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-keep-draft-no')),
      );
      await tester.pumpAndSettle();
      expect(historyStore.entries, hasLength(1));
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

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsOneWidget,
      );
      expect(historyStore.entries, hasLength(1));
      expect(historyStore.entries.single.description, '分享反馈');

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-keep-draft-no')),
      );
      await tester.pumpAndSettle();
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
      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsNothing,
      );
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

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsOneWidget,
      );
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

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-keep-draft-no')),
      );
      await tester.pumpAndSettle();
      expect(historyStore.entries, hasLength(1));
    });

    testWidgets('在线提交失败保留本地记录并提示手动分享', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore historyStore =
          _FakeFeedbackHistoryStore();
      final InMemoryFeedbackDraftStore draftStore =
          InMemoryFeedbackDraftStore();
      final _FakeFeedbackRelayClient relay = _FakeFeedbackRelayClient()
        ..error = const FeedbackRelayException(
          '在线提交超时，请检查网络后重试',
          code: 'timeout',
        );
      await _pumpPage(
        tester,
        relayClient: relay,
        historyStore: historyStore,
        draftStore: draftStore,
      );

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
      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsNothing,
      );
      final String currentFeedbackId = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      final List<FeedbackDraftRecord> drafts = await draftStore.list();
      expect(
        drafts.any(
          (FeedbackDraftRecord draft) => draft.feedbackId == currentFeedbackId,
        ),
        isTrue,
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
            feedbackDraftStoreProvider.overrideWithValue(
              InMemoryFeedbackDraftStore(),
            ),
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

    testWidgets('N1 恢复活跃草稿不重生成编号', (WidgetTester tester) async {
      final InMemoryFeedbackDraftStore store = InMemoryFeedbackDraftStore();
      final DateTime createdAt = DateTime.utc(2026, 12, 20, 8, 30);
      await store.upsert(
        FeedbackDraftRecord(
          feedbackId: 'WPT-FB-20261220-ABC123',
          kind: FeedbackKind.suggestion,
          description: '恢复的活跃草稿',
          contact: 'draft@example.com',
          includeDiagnostics: false,
          createdAt: createdAt,
          updatedAt: createdAt.add(const Duration(minutes: 1)),
        ),
      );

      await _pumpPage(tester, draftStore: store);

      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey<String>('feedback-id')),
            )
            .data,
        'WPT-FB-20261220-ABC123',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        '恢复的活跃草稿',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-contact')),
            )
            .controller!
            .text,
        'draft@example.com',
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey<String>('feedback-diagnostics-toggle')),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey<String>('feedback-kind-suggestion')),
            )
            .selected,
        isTrue,
      );
    });

    testWidgets('N2 dispose 销毁再进入不丢（内存 store）', (WidgetTester tester) async {
      final InMemoryFeedbackDraftStore store = InMemoryFeedbackDraftStore();
      await _pumpPage(tester, draftStore: store);
      final String feedbackId = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        'dispose 再进入不丢',
      );
      await tester.pump(const Duration(milliseconds: 600));

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      await _pumpPage(tester, draftStore: store);

      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey<String>('feedback-id')),
            )
            .data,
        feedbackId,
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        'dispose 再进入不丢',
      );
    });

    testWidgets('N3 真实 FileFeedbackDraftStore 落盘集成', (
      WidgetTester tester,
    ) async {
      final Directory tempDir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('wpt_feedback_page_n3_'),
      ))!;
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final File source = File('${tempDir.path}/source.png');
      await tester.runAsync(
        () => source.writeAsBytes(_tinyPngBytes, flush: true),
      );
      final FileFeedbackDraftStore store = FileFeedbackDraftStore(
        directoryProvider: () async => tempDir,
      );

      await _pumpPage(
        tester,
        draftStore: store,
        imagesToPick: <FeedbackAttachment>[
          FeedbackAttachment(path: source.path, name: 'real.png'),
        ],
        settle: false,
      );
      await pumpRealUntil(
        tester,
        () => find
            .byKey(const ValueKey<String>('feedback-description'))
            .evaluate()
            .isNotEmpty,
      );
      final String feedbackId = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '真实落盘草稿',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await pumpRealUntil(
        tester,
        () =>
            find.text('1/3').evaluate().isNotEmpty &&
            Directory(
              '${tempDir.path}/feedback/draft_attachments/$feedbackId',
            ).existsSync(),
      );

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '真实落盘草稿-末次',
      );
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      final bool persisted = (await tester.runAsync(() async {
        final DateTime deadline = DateTime.now().add(
          const Duration(seconds: 5),
        );
        while (DateTime.now().isBefore(deadline)) {
          final File draftsFile = File('${tempDir.path}/feedback/drafts.json');
          if (await draftsFile.exists()) {
            final String content = await draftsFile.readAsString();
            final Directory attachments = Directory(
              '${tempDir.path}/feedback/draft_attachments/$feedbackId',
            );
            if (content.contains('真实落盘草稿-末次') &&
                attachments.existsSync() &&
                attachments.listSync().isNotEmpty) {
              return true;
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        return false;
      }))!;
      expect(persisted, isTrue);

      await _pumpPage(tester, draftStore: store, settle: false);
      await pumpRealUntil(
        tester,
        () => find
            .byKey(const ValueKey<String>('feedback-description'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey<String>('feedback-id')),
            )
            .data,
        feedbackId,
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        '真实落盘草稿-末次',
      );
      final FileImage fileImage = tester
          .widgetList<Image>(find.byType(Image))
          .map((Image image) => image.image)
          .whereType<FileImage>()
          .first;
      expect(fileImage.file.path, contains('draft_attachments'));
      final bool attachmentExists = (await tester.runAsync(
        () => fileImage.file.exists(),
      ))!;
      expect(attachmentExists, isTrue);
    });

    testWidgets('N4 草稿箱挂起、新建与继续编辑互不覆盖', (WidgetTester tester) async {
      final InMemoryFeedbackDraftStore store = InMemoryFeedbackDraftStore();
      await _pumpPage(tester, draftStore: store);
      final String idA = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '草稿 A',
      );
      await tester.pump(const Duration(milliseconds: 600));

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-drafts-open')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-draft-hold')),
      );
      await tester.pumpAndSettle();
      final String idB = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      expect(idB, isNot(idA));
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        isEmpty,
      );

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '草稿 B',
      );
      await tester.pump(const Duration(milliseconds: 600));

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-drafts-open')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-draft-new')),
      );
      await tester.pumpAndSettle();
      final String idC = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      expect(idC, isNot(idB));
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        isEmpty,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-drafts-open')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey<String>('feedback-draft-resume-$idA')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey<String>('feedback-id')),
            )
            .data,
        idA,
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        '草稿 A',
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-drafts-open')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey<String>('feedback-draft-resume-$idB')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey<String>('feedback-id')),
            )
            .data,
        idB,
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        '草稿 B',
      );
    });

    testWidgets('N5 编号卡布局与草稿存储说明卡', (WidgetTester tester) async {
      await _pumpPage(tester);

      expect(
        find.byKey(const ValueKey<String>('feedback-id-card')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey<String>('feedback-id')), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('feedback-history-open')),
        findsOneWidget,
      );
      final Finder draftsOpen = find.byKey(
        const ValueKey<String>('feedback-drafts-open'),
      );
      expect(draftsOpen, findsOneWidget);
      final Finder card = find.ancestor(
        of: draftsOpen,
        matching: find.byType(Card),
      );
      expect(card, findsOneWidget);
      expect(
        find.descendant(
          of: card,
          matching: find.byKey(const ValueKey<String>('feedback-id-card')),
        ),
        findsOneWidget,
      );

      final Finder hint = find.byKey(
        const ValueKey<String>('feedback-draft-storage-hint'),
      );
      expect(hint, findsOneWidget);
      expect(
        find.descendant(of: hint, matching: find.textContaining('仅保存在本机')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: hint, matching: find.textContaining('30 天未编辑自动清理')),
        findsOneWidget,
      );
    });

    testWidgets('N6 提交成功选「保留为草稿」', (WidgetTester tester) async {
      final InMemoryFeedbackDraftStore store = InMemoryFeedbackDraftStore();
      await _pumpPage(tester, draftStore: store);
      final String oldId = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '保留草稿测试',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-keep-draft-yes')),
      );
      await tester.pumpAndSettle();

      final String newId = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      expect(newId, isNot(oldId));
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        isEmpty,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-drafts-open')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey<String>('feedback-draft-item-$oldId')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(ValueKey<String>('feedback-draft-resume-$oldId')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey<String>('feedback-id')),
            )
            .data,
        oldId,
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        '保留草稿测试',
      );
    });

    testWidgets('N7 提交成功默认「不保留」清磁盘且 dispose 不复活', (WidgetTester tester) async {
      final Directory tempDir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('wpt_feedback_page_n7_'),
      ))!;
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final File source = File('${tempDir.path}/source.png');
      await tester.runAsync(
        () => source.writeAsBytes(_tinyPngBytes, flush: true),
      );
      final FileFeedbackDraftStore store = FileFeedbackDraftStore(
        directoryProvider: () async => tempDir,
      );
      final _FakeFeedbackHistoryStore historyStore =
          _FakeFeedbackHistoryStore();

      await _pumpPage(
        tester,
        draftStore: store,
        historyStore: historyStore,
        imagesToPick: <FeedbackAttachment>[
          FeedbackAttachment(path: source.path, name: 'real.png'),
        ],
        settle: false,
      );
      await pumpRealUntil(
        tester,
        () => find
            .byKey(const ValueKey<String>('feedback-description'))
            .evaluate()
            .isNotEmpty,
      );
      final String oldId = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        '默认不保留',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await pumpRealUntil(tester, () => find.text('1/3').evaluate().isNotEmpty);

      await pumpRealUntil(tester, () {
        final File file = File('${tempDir.path}/feedback/drafts.json');
        if (!file.existsSync()) {
          return false;
        }
        final String content = file.readAsStringSync();
        return content.contains('默认不保留') && content.contains(oldId);
      });

      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await pumpRealUntil(
        tester,
        () => find
            .byKey(const ValueKey<String>('feedback-keep-draft-dialog'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        historyStore.entries.any(
          (FeedbackHistoryEntry entry) => entry.feedbackId == oldId,
        ),
        isTrue,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-keep-draft-no')),
      );
      await pumpRealUntil(tester, () {
        final Finder idFinder = find.byKey(
          const ValueKey<String>('feedback-id'),
        );
        if (find
            .byKey(const ValueKey<String>('feedback-keep-draft-dialog'))
            .evaluate()
            .isNotEmpty) {
          return false;
        }
        if (idFinder.evaluate().isEmpty) {
          return false;
        }
        return tester.widget<SelectableText>(idFinder).data != oldId;
      });

      bool oldIdGone() {
        final File file = File('${tempDir.path}/feedback/drafts.json');
        if (!file.existsSync()) {
          return false;
        }
        final Map<String, Object?> json = Map<String, Object?>.from(
          jsonDecode(file.readAsStringSync()) as Map,
        );
        final List<Object?> drafts = json['drafts']! as List<Object?>;
        final bool recordGone = !drafts.any(
          (Object? raw) => raw is Map && raw['feedbackId'] == oldId,
        );
        final bool dirGone = !Directory(
          '${tempDir.path}/feedback/draft_attachments/$oldId',
        ).existsSync();
        return recordGone && dirGone;
      }

      expect(oldIdGone(), isTrue);

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      expect(oldIdGone(), isTrue);
      expect(
        historyStore.entries.any(
          (FeedbackHistoryEntry entry) => entry.feedbackId == oldId,
        ),
        isTrue,
      );
    });

    testWidgets('N8 失败路径不误删且能恢复：系统分享不可用', (WidgetTester tester) async {
      final InMemoryFeedbackDraftStore store = InMemoryFeedbackDraftStore();
      await _pumpPage(
        tester,
        draftStore: store,
        shareResult: FeedbackShareResult.unavailable,
        imagesToPick: <FeedbackAttachment>[_attachment('n8a.png')],
      );
      final String feedbackId = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        'N8 分享不可用',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsNothing,
      );
      final FeedbackDraftRecord? record = await store.load(feedbackId);
      expect(record, isNotNull);
      expect(record!.description, 'N8 分享不可用');
      expect(record.attachments, hasLength(1));

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      await _pumpPage(tester, draftStore: store);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        'N8 分享不可用',
      );
    });

    testWidgets('N8 失败路径不误删且能恢复：取消导出', (WidgetTester tester) async {
      final InMemoryFeedbackDraftStore store = InMemoryFeedbackDraftStore();
      await _pumpPage(
        tester,
        draftStore: store,
        cancelSave: true,
        imagesToPick: <FeedbackAttachment>[_attachment('n8b.png')],
      );
      final String feedbackId = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        'N8 取消导出',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('feedback-save')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsNothing,
      );
      final FeedbackDraftRecord? record = await store.load(feedbackId);
      expect(record, isNotNull);
      expect(record!.description, 'N8 取消导出');
      expect(record.attachments, hasLength(1));

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      await _pumpPage(tester, draftStore: store);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        'N8 取消导出',
      );
    });

    testWidgets('N8 失败路径不误删且能恢复：在线提交异常', (WidgetTester tester) async {
      final InMemoryFeedbackDraftStore store = InMemoryFeedbackDraftStore();
      final _FakeFeedbackHistoryStore historyStore =
          _FakeFeedbackHistoryStore();
      final _FakeFeedbackRelayClient relay = _FakeFeedbackRelayClient()
        ..error = const FeedbackRelayException('N8 在线提交超时', code: 'timeout');
      await _pumpPage(
        tester,
        draftStore: store,
        relayClient: relay,
        historyStore: historyStore,
        imagesToPick: <FeedbackAttachment>[_attachment('n8c.png')],
      );
      final String feedbackId = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        'N8 在线失败',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-submit-online')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsNothing,
      );
      expect(historyStore.entries, hasLength(1));
      expect(historyStore.entries.single.status, FeedbackIssueState.unknown);
      final FeedbackDraftRecord? record = await store.load(feedbackId);
      expect(record, isNotNull);
      expect(record!.description, 'N8 在线失败');
      expect(record.attachments, hasLength(1));

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      await _pumpPage(tester, draftStore: store);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        'N8 在线失败',
      );
    });

    testWidgets('N8 失败路径不误删且能恢复：诊断采集失败', (WidgetTester tester) async {
      final InMemoryFeedbackDraftStore store = InMemoryFeedbackDraftStore();
      await _pumpPage(
        tester,
        draftStore: store,
        diagnosticsFactory: (Ref ref) =>
            Future<FeedbackDiagnostics>.error(StateError('diagnostics failed')),
      );
      final String feedbackId = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey<String>('feedback-id')),
          )
          .data!;
      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-description')),
        'N8 诊断失败',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('feedback-share')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));

      expect(
        find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        findsNothing,
      );
      final FeedbackDraftRecord? record = await store.load(feedbackId);
      expect(record, isNotNull);
      expect(record!.description, 'N8 诊断失败');

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      await _pumpPage(tester, draftStore: store);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller!
            .text,
        'N8 诊断失败',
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
  FeedbackDraftStore? draftStore,
}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final List<FeedbackAttachment> materializedImages =
      await _materializePickImages(tester, imagesToPick);
  final _FakeFeedbackExportService service = _FakeFeedbackExportService()
    ..shareResult = shareResult
    ..imagesToPick = materializedImages
    ..pickError = pickError
    ..canSavePackage = canSavePackage
    ..cancelSave = cancelSave;
  final _FakeFeedbackHistoryStore history =
      historyStore ?? _FakeFeedbackHistoryStore();
  final FeedbackDraftStore effectiveDraftStore =
      draftStore ?? InMemoryFeedbackDraftStore();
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
        feedbackDraftStoreProvider.overrideWithValue(effectiveDraftStore),
      ],
      child: const MaterialApp(home: FeedbackPage()),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    for (int i = 0; i < 10; i++) {
      await tester.pump();
      if (find
          .byKey(const ValueKey<String>('feedback-description'))
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
  }
  return service;
}

Future<List<FeedbackAttachment>> _materializePickImages(
  WidgetTester tester,
  List<FeedbackAttachment> items,
) async {
  if (items.isEmpty) {
    return items;
  }
  Directory? tempDir;
  final List<FeedbackAttachment>? materialized = await tester.runAsync(
    () async {
      final List<FeedbackAttachment> out = <FeedbackAttachment>[];
      for (var index = 0; index < items.length; index++) {
        final FeedbackAttachment item = items[index];
        if (File(item.path).existsSync()) {
          out.add(item);
          continue;
        }
        tempDir ??= await Directory.systemTemp.createTemp('wpt_pump_imgs_');
        final String fileName = '${index}_${item.name.replaceAll('/', '_')}';
        final File file = File('${tempDir!.path}/$fileName');
        await file.writeAsBytes(_tinyPngBytes, flush: true);
        out.add(
          FeedbackAttachment(
            path: file.path,
            name: item.name,
            mimeType: item.mimeType,
          ),
        );
      }
      return out;
    },
  );
  if (tempDir != null) {
    final Directory created = tempDir!;
    addTearDown(() async {
      if (await created.exists()) {
        await created.delete(recursive: true);
      }
    });
  }
  return materialized ?? items;
}

Future<void> pumpRealUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (true) {
    await tester.pump();
    if (condition()) {
      return;
    }
    if (DateTime.now().isAfter(deadline)) {
      break;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }
  expect(condition(), isTrue);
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
