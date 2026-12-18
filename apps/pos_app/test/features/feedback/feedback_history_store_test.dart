import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/feedback/data/feedback_history_store.dart';
import 'package:pos_app/features/feedback/domain/feedback_models.dart';
import 'package:pos_app/features/feedback/domain/feedback_status.dart';

void main() {
  late Directory tempDir;
  late FileFeedbackHistoryStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('feedback-history-test');
    store = FileFeedbackHistoryStore(directoryProvider: () async => tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('缺失文件时返回空列表', () async {
    expect(await store.load(), isEmpty);
  });

  test('JSON roundtrip 保留全部字段', () async {
    final FeedbackHistoryEntry entry = FeedbackHistoryEntry(
      feedbackId: 'WPT-FB-20261213-ABC123',
      kind: FeedbackKind.suggestion,
      description: '希望支持批量导入',
      contact: '13800000000',
      createdAt: DateTime.utc(2026, 12, 13, 5),
      issueNumber: 42,
      issueUrl: 'https://github.com/LuSrackhall/wang_pu_tong/issues/42',
      status: FeedbackIssueState.inProgress,
      lastCheckedAt: DateTime.utc(2026, 12, 13, 6),
      issueUpdatedAt: DateTime.utc(2026, 12, 13, 5, 30),
      fixVersion: '0.2.0',
    );

    await store.upsert(entry);
    final List<FeedbackHistoryEntry> loaded = await store.load();

    expect(loaded, hasLength(1));
    final FeedbackHistoryEntry actual = loaded.single;
    expect(actual.feedbackId, entry.feedbackId);
    expect(actual.kind, FeedbackKind.suggestion);
    expect(actual.description, entry.description);
    expect(actual.contact, entry.contact);
    expect(actual.createdAt, entry.createdAt);
    expect(actual.issueNumber, 42);
    expect(actual.issueUrl, entry.issueUrl);
    expect(actual.status, FeedbackIssueState.inProgress);
    expect(actual.lastCheckedAt, entry.lastCheckedAt);
    expect(actual.issueUpdatedAt, entry.issueUpdatedAt);
    expect(actual.fixVersion, '0.2.0');
  });

  test('tryFromJson 只接受非空字符串修复版本', () {
    Map<String, Object?> json(Object? fixVersion) => <String, Object?>{
      'feedback_id': 'WPT-FB-20261213-ABC123',
      'description': '收银页闪退',
      'created_at': '2026-12-13T05:00:00.000Z',
      'fix_version': ?fixVersion,
    };

    expect(
      FeedbackHistoryEntry.tryFromJson(json('0.2.0'))!.fixVersion,
      '0.2.0',
    );
    expect(FeedbackHistoryEntry.tryFromJson(json(null))!.fixVersion, isNull);
    expect(FeedbackHistoryEntry.tryFromJson(json(''))!.fixVersion, isNull);
    expect(FeedbackHistoryEntry.tryFromJson(json(42))!.fixVersion, isNull);
    expect(FeedbackHistoryEntry.tryFromJson(json('   '))!.fixVersion, isNull);
  });

  test('applyStatus 写入修复版本并在最新查询无版本时清空', () {
    final FeedbackHistoryEntry entry = _entry(
      id: 'WPT-FB-20261213-ABC123',
      description: '收银页闪退',
      createdAt: DateTime.utc(2026, 12, 13, 5),
    );

    final FeedbackHistoryEntry fixed = entry.applyStatus(
      const FeedbackIssueStatus(
        state: FeedbackIssueState.fixed,
        issueNumber: 42,
        fixVersion: '0.2.0',
      ),
      checkedAt: DateTime.utc(2026, 12, 13, 6),
    );
    expect(fixed.fixVersion, '0.2.0');

    final FeedbackHistoryEntry cleared = fixed.applyStatus(
      FeedbackIssueStatus.notFound(),
      checkedAt: DateTime.utc(2026, 12, 13, 7),
    );
    expect(cleared.fixVersion, isNull);
  });

  test('按反馈编号 upsert 更新既有记录', () async {
    final FeedbackHistoryEntry original = _entry(
      id: 'WPT-FB-20261213-ABC123',
      description: '原始描述',
      createdAt: DateTime.utc(2026, 12, 13, 5),
    );
    await store.upsert(original);
    await store.upsert(
      original.copyWith(
        status: FeedbackIssueState.fixed,
        issueNumber: 7,
        lastCheckedAt: DateTime.utc(2026, 12, 13, 6),
      ),
    );

    final List<FeedbackHistoryEntry> loaded = await store.load();
    expect(loaded, hasLength(1));
    expect(loaded.single.status, FeedbackIssueState.fixed);
    expect(loaded.single.issueNumber, 7);
    expect(loaded.single.description, '原始描述');
  });

  test('按创建时间倒序返回并限制最多保留条数', () async {
    final FileFeedbackHistoryStore limited = FileFeedbackHistoryStore(
      directoryProvider: () async => tempDir,
      maxEntries: 3,
    );
    for (var index = 0; index < 5; index++) {
      await limited.upsert(
        _entry(
          id: 'WPT-FB-20261213-00000$index',
          description: '记录 $index',
          createdAt: DateTime.utc(2026, 12, 13, 5, index),
        ),
      );
    }

    final List<FeedbackHistoryEntry> loaded = await limited.load();
    expect(loaded, hasLength(3));
    expect(
      loaded.map((FeedbackHistoryEntry entry) => entry.feedbackId).toList(),
      <String>[
        'WPT-FB-20261213-000004',
        'WPT-FB-20261213-000003',
        'WPT-FB-20261213-000002',
      ],
    );
  });

  test('损坏文件回退为空表', () async {
    final File file = File(
      '${tempDir.path}/${FileFeedbackHistoryStore.relativePath}',
    );
    await file.parent.create(recursive: true);
    await file.writeAsString('{not-json');

    expect(await store.load(), isEmpty);
  });

  test('非列表 JSON 回退为空表并跳过非法记录', () async {
    final File file = File(
      '${tempDir.path}/${FileFeedbackHistoryStore.relativePath}',
    );
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '[{"feedback_id": "WPT-FB-20261213-ABC123", "description": "ok", '
      '"created_at": "2026-12-13T05:00:00.000Z"},'
      '{"feedback_id": "", "description": "bad", "created_at": "2026-12-13T05:00:00.000Z"},'
      '{"feedback_id": "WPT-FB-20261213-DEF456"}]',
    );

    final List<FeedbackHistoryEntry> loaded = await store.load();
    expect(loaded, hasLength(1));
    expect(loaded.single.feedbackId, 'WPT-FB-20261213-ABC123');
    expect(loaded.single.kind, FeedbackKind.other);
    expect(loaded.single.status, FeedbackIssueState.unknown);
  });

  test('FeedbackHistoryEntry.fromPackage 记录编号与摘要', () {
    final FeedbackPackage package = FeedbackPackage(
      draft: const FeedbackDraft(
        kind: FeedbackKind.issue,
        description: '  收银页\n闪退  ',
        contact: '13800000000',
      ),
      feedbackId: 'WPT-FB-20261213-ABC123',
      createdAt: DateTime.utc(2026, 12, 13, 5),
    );

    final FeedbackHistoryEntry entry = FeedbackHistoryEntry.fromPackage(
      package,
    );
    expect(entry.feedbackId, 'WPT-FB-20261213-ABC123');
    expect(entry.kind, FeedbackKind.issue);
    expect(entry.summary, '收银页 闪退');
    expect(entry.status, FeedbackIssueState.unknown);
  });

  test('「加入我的反馈」写入的 entry 重新加载后字段完整', () async {
    final FeedbackHistoryEntry entry = FeedbackHistoryEntry(
      feedbackId: 'WPT-FB-20261219-A12345',
      kind: FeedbackKind.suggestion,
      description: '收银页闪退',
      createdAt: DateTime.utc(2026, 12, 19, 3),
      issueNumber: 42,
      issueUrl: 'https://github.com/LuSrackhall/wang_pu_tong/issues/42',
      status: FeedbackIssueState.fixed,
      lastCheckedAt: DateTime.utc(2026, 12, 19, 4),
      issueUpdatedAt: DateTime.utc(2026, 12, 19, 4, 30),
      fixVersion: '0.2.0',
    );

    await store.upsert(entry);
    final List<FeedbackHistoryEntry> loaded = await store.load();

    expect(loaded, hasLength(1));
    final FeedbackHistoryEntry actual = loaded.single;
    expect(actual.feedbackId, 'WPT-FB-20261219-A12345');
    expect(actual.kind, FeedbackKind.suggestion);
    expect(actual.description, '收银页闪退');
    expect(actual.issueNumber, 42);
    expect(
      actual.issueUrl,
      'https://github.com/LuSrackhall/wang_pu_tong/issues/42',
    );
    expect(actual.status, FeedbackIssueState.fixed);
    expect(actual.lastCheckedAt, DateTime.utc(2026, 12, 19, 4));
    expect(actual.issueUpdatedAt, DateTime.utc(2026, 12, 19, 4, 30));
    expect(actual.fixVersion, '0.2.0');
  });

  test('applyStatus 更新状态快照并清空未录入的 Issue 信息', () {
    final FeedbackHistoryEntry entry =
        _entry(
          id: 'WPT-FB-20261213-ABC123',
          description: '收银页闪退',
          createdAt: DateTime.utc(2026, 12, 13, 5),
        ).copyWith(
          issueNumber: 42,
          issueUrl: 'https://github.com/LuSrackhall/wang_pu_tong/issues/42',
          status: FeedbackIssueState.accepted,
        );

    final FeedbackHistoryEntry updated = entry.applyStatus(
      FeedbackIssueStatus.notFound(),
      checkedAt: DateTime.utc(2026, 12, 13, 6),
    );

    expect(updated.status, FeedbackIssueState.notFound);
    expect(updated.issueNumber, isNull);
    expect(updated.issueUrl, isNull);
    expect(updated.lastCheckedAt, DateTime.utc(2026, 12, 13, 6));
    expect(updated.issueUpdatedAt, isNull);
  });
}

FeedbackHistoryEntry _entry({
  required String id,
  required String description,
  required DateTime createdAt,
}) {
  return FeedbackHistoryEntry(
    feedbackId: id,
    kind: FeedbackKind.issue,
    description: description,
    createdAt: createdAt,
  );
}
