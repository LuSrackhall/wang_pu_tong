// J8 反馈页 → 反馈历史。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。
//
// 反馈提交依赖系统分享（share_plus）或在线中继；模拟器上既无网络也不应弹出
// 系统分享面板，因此本旅程覆盖离线可验证的反馈编写链路与历史空状态：
// 编号生成、类型选择、描述与联系方式、完整反馈包预览、诊断信息开关、
// 「我的反馈」入口与空状态。真实发送/导出与在线提交按 docs/e2e.md
// 「未验证清单」标注，不在此假装覆盖。

import 'dart:convert';
import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider/path_provider.dart';
// ignore: depend_on_referenced_packages
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _description = 'E2E 反馈：结账后小票上的时间显示为 UTC。';

// 1x1 透明 PNG，用于 J8b 的选图与缓存副本断言。
const List<int> _kTinyPngBytes = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];

class _J08RecordingFileSelectorPlatform extends FileSelectorPlatform {
  _J08RecordingFileSelectorPlatform({required this.filesToOpen});

  final List<XFile> filesToOpen;
  int openFilesCalls = 0;

  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    openFilesCalls += 1;
    return List<XFile>.of(filesToOpen);
  }
}

class _J08RecordingSharePlatform extends SharePlatform {
  final List<ShareParams> calls = <ShareParams>[];

  @override
  Future<ShareResult> share(ShareParams params) async {
    calls.add(params);
    return const ShareResult('', ShareResultStatus.success);
  }
}

String _currentFeedbackId(WidgetTester tester) {
  final Finder finder = find.byKey(const ValueKey<String>('feedback-id'));
  if (finder.evaluate().isEmpty) {
    return '';
  }
  final SelectableText text = tester.widget<SelectableText>(finder);
  return text.data ?? '';
}

Future<void> _pumpUntilFeedbackId(
  WidgetTester tester,
  String expected, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final int attempts = timeout.inMilliseconds ~/ 100;
  for (int i = 0; i < attempts; i++) {
    if (_currentFeedbackId(tester) == expected) {
      return;
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
  fail('等待 feedback-id 为 $expected 超时（${timeout.inSeconds} 秒）');
}

Future<void> _pumpUntilFeedbackIdChanged(
  WidgetTester tester,
  String previous, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final int attempts = timeout.inMilliseconds ~/ 100;
  for (int i = 0; i < attempts; i++) {
    final String current = _currentFeedbackId(tester);
    if (current.isNotEmpty && current != previous) {
      return;
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
  fail('等待 feedback-id 变更超时（${timeout.inSeconds} 秒）');
}

List<Map<String, Object?>> _readDraftRecords(Directory supportDir) {
  final File file = File('${supportDir.path}/feedback/drafts.json');
  if (!file.existsSync()) {
    return <Map<String, Object?>>[];
  }
  try {
    final Object? decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map) {
      return <Map<String, Object?>>[];
    }
    final Map<String, Object?> root = Map<String, Object?>.from(decoded);
    final Object? rawDrafts = root['drafts'];
    if (rawDrafts is! List) {
      return <Map<String, Object?>>[];
    }
    final List<Map<String, Object?>> records = <Map<String, Object?>>[];
    for (final Object? item in rawDrafts) {
      if (item is Map) {
        records.add(Map<String, Object?>.from(item));
      }
    }
    return records;
  } on FormatException {
    return <Map<String, Object?>>[];
  } on FileSystemException {
    return <Map<String, Object?>>[];
  }
}

bool _draftHasDescription(
  List<Map<String, Object?>> records,
  String feedbackId,
  String text,
) {
  for (final Map<String, Object?> record in records) {
    if (record['feedbackId'] != feedbackId) {
      continue;
    }
    final Object? description = record['description'];
    if (description is String && description.contains(text)) {
      return true;
    }
  }
  return false;
}

bool _draftAttachmentReady(Directory supportDir, String feedbackId) {
  final Directory directory = Directory(
    '${supportDir.path}/feedback/draft_attachments/$feedbackId',
  );
  if (!directory.existsSync()) {
    return false;
  }
  int count = 0;
  for (final FileSystemEntity entity in directory.listSync()) {
    if (entity is File &&
        entity.path.endsWith('.png') &&
        entity.lengthSync() > 0) {
      count += 1;
    }
  }
  return count == 1;
}

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J8 反馈页 → 反馈历史', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j08');

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('设置页进入意见反馈', () async {
      await tapByKey(tester, 'nav-settings');
      await tapByKey(tester, 'settings-feedback');
      await pumpUntilVisible(tester, find.text('意见反馈'));
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('feedback-id')),
      );
    });

    await driver.step('反馈编号与类型选择', () async {
      final SelectableText id = tester.widget<SelectableText>(
        find.byKey(const ValueKey<String>('feedback-id')),
      );
      expect(id.data, startsWith('WPT-FB-'));
      expect(find.text('本次反馈编号'), findsOneWidget);
      await tapByKey(tester, 'feedback-kind-suggestion');
      final ChoiceChip chip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey<String>('feedback-kind-suggestion')),
      );
      expect(chip.selected, isTrue);
    });

    await driver.step('填写描述与联系方式', () async {
      await enterTextByKey(tester, 'feedback-description', _description);
      await enterTextByKey(tester, 'feedback-contact', 'e2e@example.com');
      expect(find.text(_description), findsOneWidget);
    });

    await driver.step('完整反馈包预览包含反馈内容', () async {
      await tapByKey(tester, 'feedback-package-preview');
      await revealByKey(tester, 'feedback-package-preview-text');
      final SelectableText preview = tester.widget<SelectableText>(
        find.byKey(const ValueKey<String>('feedback-package-preview-text')),
      );
      expect(preview.data, contains('反馈内容'));
      expect(preview.data, contains(_description));
      expect(preview.data, contains('suggestion'));
      expect(preview.data, contains('e2e@example.com'));
    });

    await driver.step('诊断信息预览已采集', () async {
      await revealByKey(tester, 'feedback-diagnostics-preview');
      expect(find.text('诊断信息预览'), findsOneWidget);
    });

    await driver.step('关闭诊断信息需二次确认', () async {
      await tapByKey(tester, 'feedback-diagnostics-toggle');
      await pumpUntilVisible(tester, find.text('关闭诊断信息'));
      await tapByText(tester, '仍要关闭');
      await pumpUntilGone(
        tester,
        find.byKey(const ValueKey<String>('feedback-diagnostics-preview')),
      );
    });

    await driver.step('导出反馈包入口随平台能力显示', () async {
      final bool desktop =
          Platform.isWindows || Platform.isMacOS || Platform.isLinux;
      if (desktop) {
        await revealByKey(tester, 'feedback-save');
        expect(
          find.byKey(const ValueKey<String>('feedback-save')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('feedback-save-unavailable')),
          findsNothing,
        );
      } else {
        await revealByKey(tester, 'feedback-save-unavailable');
        expect(find.textContaining('导出反馈包仅桌面端支持'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('feedback-save')),
          findsNothing,
        );
      }
      // 未配置在线中继时不展示「在线提交」。
      expect(
        find.byKey(const ValueKey<String>('feedback-submit-online')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('feedback-share')),
        findsOneWidget,
      );
    });

    await driver.step('进入我的反馈，初始为空', () async {
      await tapByKey(tester, 'feedback-history-open');
      await pumpUntilVisible(tester, find.text('我的反馈'));
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('feedback-history-empty')),
      );
      expect(find.text('暂无反馈记录'), findsOneWidget);
      expect(find.textContaining('在「意见反馈」页发送或导出反馈后'), findsOneWidget);
    });
  });

  testWidgets('J8b 反馈草稿切页恢复、挂起切换与提交成功默认不保留', (WidgetTester tester) async {
    final Directory supportDir = await getApplicationSupportDirectory();
    final Directory pickedDir = Directory(
      '${supportDir.path}/e2e_feedback_picked/${DateTime.now().microsecondsSinceEpoch}',
    );
    await pickedDir.create(recursive: true);
    addTearDown(() async {
      if (await pickedDir.exists()) {
        await pickedDir.delete(recursive: true);
      }
    });
    final File sourcePng = File('${pickedDir.path}/picked-photo-1.png');
    await sourcePng.writeAsBytes(_kTinyPngBytes, flush: true);

    final FileSelectorPlatform originalSelector = FileSelectorPlatform.instance;
    final _J08RecordingFileSelectorPlatform selectorStub =
        _J08RecordingFileSelectorPlatform(
          filesToOpen: <XFile>[
            XFile(
              sourcePng.path,
              name: 'picked-photo-1.png',
              mimeType: 'image/png',
            ),
          ],
        );
    FileSelectorPlatform.instance = selectorStub;
    addTearDown(() => FileSelectorPlatform.instance = originalSelector);

    final SharePlatform originalShare = SharePlatform.instance;
    final _J08RecordingSharePlatform shareRecorder =
        _J08RecordingSharePlatform();
    SharePlatform.instance = shareRecorder;
    addTearDown(() => SharePlatform.instance = originalShare);

    final JourneyDriver driver = JourneyDriver(tester, journey: 'j08');
    late String id1;
    late String id2;

    await driver.step('启动并进入反馈页，等待草稿初始化完成', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
      await tapByKey(tester, 'nav-settings');
      await tapByKey(tester, 'settings-feedback');
      bool ready = false;
      for (int i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        final Finder draftsOpen = find.byKey(
          const ValueKey<String>('feedback-drafts-open'),
        );
        if (draftsOpen.evaluate().isNotEmpty &&
            tester.widget<OutlinedButton>(draftsOpen).onPressed != null &&
            find
                .byKey(const ValueKey<String>('feedback-description'))
                .evaluate()
                .isNotEmpty) {
          ready = true;
          break;
        }
      }
      if (!ready) {
        fail('反馈页草稿初始化未在 10 秒内完成');
      }
      id1 = _currentFeedbackId(tester);
      expect(id1, isNotEmpty);
    });

    await driver.step('填写文字、联系方式并选图 → 断言草稿 JSON 与缓存副本落盘', () async {
      await enterTextByKey(tester, 'feedback-description', 'E2E 草稿恢复与删除验证描述');
      await enterTextByKey(tester, 'feedback-contact', 'draft-e2e@example.com');
      await revealByKey(tester, 'feedback-add-image');
      await tapByKey(tester, 'feedback-add-image');
      await pumpUntilVisible(tester, find.text('1/3'));
      expect(selectorStub.openFilesCalls, greaterThanOrEqualTo(1));

      bool saved = false;
      bool attachmentSaved = false;
      for (int i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        final List<Map<String, Object?>> records = _readDraftRecords(
          supportDir,
        );
        saved = _draftHasDescription(records, id1, 'E2E 草稿恢复与删除验证描述');
        attachmentSaved = _draftAttachmentReady(supportDir, id1);
        if (saved && attachmentSaved) {
          break;
        }
      }
      expect(saved, isTrue);
      expect(attachmentSaved, isTrue);
    });

    await driver.step('Navigator.pop 切走再回来 → 断言文字、图片、编号完整恢复', () async {
      // 上一步 revealByKey 已把 feedback-add-image 滚到视口顶部，feedback-description
      // 会被懒构建 ListView 卸载，不能作为取 Navigator 的锚点。
      final BuildContext pageContext = tester.element(
        find.byKey(const ValueKey<String>('feedback-add-image')),
      );
      Navigator.of(pageContext).pop();
      await tester.pumpAndSettle();
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('settings-feedback')),
      );
      await tapByKey(tester, 'settings-feedback');
      await _pumpUntilFeedbackId(tester, id1);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller
            ?.text,
        'E2E 草稿恢复与删除验证描述',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-contact')),
            )
            .controller
            ?.text,
        'draft-e2e@example.com',
      );
      // macOS 800×600 窗口扣掉底部导航与 AppBar 后视口较矮，重进页面滚动在顶部，
      // 附件卡在视口下方被 ListView 判为 offstage（find.text 默认跳过），先滚进视口再断言。
      await revealByKey(tester, 'feedback-attachment-count');
      expect(find.text('1/3'), findsOneWidget);
    });

    await driver.step('挂起当前草稿、新建另一条并来回切换 → 多草稿互不覆盖', () async {
      await tapByKey(tester, 'feedback-drafts-open');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('feedback-draft-list')),
      );
      await tapByKey(tester, 'feedback-draft-hold');
      await _pumpUntilFeedbackIdChanged(tester, id1);
      id2 = _currentFeedbackId(tester);
      expect(id2, isNot(id1));
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller
            ?.text,
        isEmpty,
      );
      await enterTextByKey(tester, 'feedback-description', 'E2E 第二条草稿内容');
      await tester.pump(const Duration(milliseconds: 600));

      await tapByKey(tester, 'feedback-drafts-open');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('feedback-draft-list')),
      );
      await revealByKey(tester, 'feedback-draft-resume-$id1');
      await tapByKey(tester, 'feedback-draft-resume-$id1');
      await _pumpUntilFeedbackId(tester, id1);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller
            ?.text,
        'E2E 草稿恢复与删除验证描述',
      );
      await revealByKey(tester, 'feedback-attachment-count');
      expect(find.text('1/3'), findsOneWidget);

      await tapByKey(tester, 'feedback-drafts-open');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('feedback-draft-list')),
      );
      await revealByKey(tester, 'feedback-draft-resume-$id2');
      await tapByKey(tester, 'feedback-draft-resume-$id2');
      await _pumpUntilFeedbackId(tester, id2);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller
            ?.text,
        'E2E 第二条草稿内容',
      );

      await tapByKey(tester, 'feedback-drafts-open');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('feedback-draft-list')),
      );
      await revealByKey(tester, 'feedback-draft-resume-$id1');
      await tapByKey(tester, 'feedback-draft-resume-$id1');
      await _pumpUntilFeedbackId(tester, id1);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('feedback-description')),
            )
            .controller
            ?.text,
        'E2E 草稿恢复与删除验证描述',
      );
      await revealByKey(tester, 'feedback-attachment-count');
      expect(find.text('1/3'), findsOneWidget);
    });

    await driver.step(
      '成功分享 → 弹 feedback-keep-draft-dialog → 选不保留（默认）→ 草稿与附件删除、历史仍在',
      () async {
        await revealByKey(tester, 'feedback-share');
        await tapByKey(tester, 'feedback-share');
        await pumpUntilVisible(
          tester,
          find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
          timeout: const Duration(seconds: 30),
        );
        expect(shareRecorder.calls, hasLength(1));
        expect(shareRecorder.calls.single.files, isNotEmpty);
        expect(
          File(shareRecorder.calls.single.files!.first.path).existsSync(),
          isTrue,
        );
        await tapByKey(tester, 'feedback-keep-draft-no');
        await pumpUntilGone(
          tester,
          find.byKey(const ValueKey<String>('feedback-keep-draft-dialog')),
        );

        bool deleted = false;
        for (int i = 0; i < 50; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          final List<Map<String, Object?>> records = _readDraftRecords(
            supportDir,
          );
          deleted = records
              .where(
                (Map<String, Object?> record) => record['feedbackId'] == id1,
              )
              .isEmpty;
          if (deleted) {
            break;
          }
        }
        expect(deleted, isTrue);
        expect(
          _readDraftRecords(supportDir)
              .where(
                (Map<String, Object?> record) => record['feedbackId'] == id1,
              )
              .length,
          0,
        );
        expect(
          Directory(
            '${supportDir.path}/feedback/draft_attachments/$id1',
          ).existsSync(),
          isFalse,
        );
        await _pumpUntilFeedbackIdChanged(tester, id1);
        final String id3 = _currentFeedbackId(tester);
        expect(id3, isNot(id1));
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey<String>('feedback-description')),
              )
              .controller
              ?.text,
          isEmpty,
        );
        await tapByKey(tester, 'feedback-history-open');
        await pumpUntilVisible(tester, find.text('我的反馈'));
        await revealByKey(tester, 'feedback-history-entry-$id1');
        expect(
          find.byKey(ValueKey<String>('feedback-history-entry-$id1')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey<String>('feedback-history-id-$id1')),
          findsOneWidget,
        );
      },
    );
  });
}
