// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pos_app/app/router.dart';
import 'package:pos_app/features/feedback/application/feedback_history_controller.dart';
import 'package:pos_app/features/feedback/data/feedback_history_store.dart';
import 'package:pos_app/features/feedback/data/feedback_status_source.dart';
import 'package:pos_app/features/feedback/domain/feedback_models.dart';
import 'package:pos_app/features/feedback/domain/feedback_status.dart';
import 'package:pos_app/features/feedback/feedback_history_page.dart';

void main() {
  group('FeedbackHistoryPage', () {
    testWidgets('无记录时展示空态说明', (WidgetTester tester) async {
      await _pumpPage(tester, store: _FakeFeedbackHistoryStore());

      expect(
        find.byKey(const ValueKey<String>('feedback-history-empty')),
        findsOneWidget,
      );
      expect(find.text('暂无反馈记录'), findsOneWidget);
      expect(find.textContaining('在「意见反馈」页发送'), findsOneWidget);
    });

    testWidgets('空态仍展示「找回我的反馈」入口', (WidgetTester tester) async {
      await _pumpPage(tester, store: _FakeFeedbackHistoryStore());

      expect(
        find.byKey(const ValueKey<String>('feedback-recovery-entry')),
        findsOneWidget,
      );
      expect(find.text('找回我的反馈'), findsOneWidget);
    });

    testWidgets('有记录态也展示「找回我的反馈」入口', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore store = _FakeFeedbackHistoryStore()
        ..entries.add(
          _entry(
            id: 'WPT-FB-20261213-ABC123',
            kind: FeedbackKind.issue,
            description: '收银页闪退',
          ),
        );
      await _pumpPage(tester, store: store);

      expect(
        find.byKey(const ValueKey<String>('feedback-recovery-entry')),
        findsOneWidget,
      );
    });

    testWidgets('点击「找回我的反馈」入口进入找回页', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final GoRouter router = createAppRouter(
        initialLocation: '/settings/feedback/history',
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            feedbackHistoryStoreProvider.overrideWithValue(
              _FakeFeedbackHistoryStore(),
            ),
            feedbackStatusSourceProvider.overrideWithValue(
              _FakeFeedbackStatusSource(),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-recovery-entry')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('feedback-recovery-input')),
        findsOneWidget,
      );
    });

    testWidgets('倒序展示编号、类型、摘要、状态与 Issue 编号', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore store = _FakeFeedbackHistoryStore()
        ..entries.addAll(<FeedbackHistoryEntry>[
          _entry(
            id: 'WPT-FB-20261213-ABC123',
            kind: FeedbackKind.suggestion,
            description: '希望支持批量导入',
            status: FeedbackIssueState.inProgress,
            issueNumber: 42,
            lastCheckedAt: DateTime.utc(2026, 12, 13, 6),
            issueUpdatedAt: DateTime.utc(2026, 12, 13, 5, 30),
          ),
          _entry(
            id: 'WPT-FB-20261212-DEF456',
            kind: FeedbackKind.issue,
            description: '收银页闪退',
            status: FeedbackIssueState.fixed,
            issueNumber: 7,
            createdAt: DateTime.utc(2026, 12, 12, 5),
          ),
        ]);
      await _pumpPage(tester, store: store);

      expect(find.text('建议 · 希望支持批量导入'), findsOneWidget);
      expect(find.text('编号：WPT-FB-20261213-ABC123'), findsOneWidget);
      expect(find.text('处理中'), findsOneWidget);
      expect(find.text('Issue：#42'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey<String>(
            'feedback-history-updated-WPT-FB-20261213-ABC123',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('问题 · 收银页闪退'), findsOneWidget);
      expect(find.text('已修复'), findsOneWidget);
      expect(find.text('Issue：#7'), findsOneWidget);
    });

    testWidgets('单条刷新更新状态并持久化', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore store = _FakeFeedbackHistoryStore()
        ..entries.add(
          _entry(
            id: 'WPT-FB-20261213-ABC123',
            kind: FeedbackKind.issue,
            description: '收银页闪退',
            status: FeedbackIssueState.unknown,
          ),
        );
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        results: <String, FeedbackIssueStatus>{
          'WPT-FB-20261213-ABC123': FeedbackIssueStatus(
            state: FeedbackIssueState.accepted,
            issueNumber: 7,
            htmlUrl: 'https://github.com/LuSrackhall/wang_pu_tong/issues/7',
            updatedAt: DateTime.utc(2026, 12, 13, 6),
          ),
        },
      );
      await _pumpPage(tester, store: store, source: source);

      await tester.tap(
        find.byKey(
          const ValueKey<String>(
            'feedback-history-refresh-WPT-FB-20261213-ABC123',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(source.lookups, <String>['WPT-FB-20261213-ABC123']);
      expect(find.text('已受理'), findsOneWidget);
      expect(find.text('Issue：#7'), findsOneWidget);
      expect(store.entries.single.status, FeedbackIssueState.accepted);
      expect(store.entries.single.issueNumber, 7);
      expect(find.text('已刷新 WPT-FB-20261213-ABC123'), findsOneWidget);
    });

    testWidgets('全部刷新逐条更新并持久化', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore store = _FakeFeedbackHistoryStore()
        ..entries.addAll(<FeedbackHistoryEntry>[
          _entry(
            id: 'WPT-FB-20261213-ABC123',
            kind: FeedbackKind.issue,
            description: '收银页闪退',
            status: FeedbackIssueState.unknown,
          ),
          _entry(
            id: 'WPT-FB-20261213-DEF456',
            kind: FeedbackKind.suggestion,
            description: '希望支持批量导入',
            status: FeedbackIssueState.unknown,
          ),
        ]);
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        results: <String, FeedbackIssueStatus>{
          'WPT-FB-20261213-ABC123': const FeedbackIssueStatus(
            state: FeedbackIssueState.accepted,
            issueNumber: 7,
          ),
          'WPT-FB-20261213-DEF456': FeedbackIssueStatus(
            state: FeedbackIssueState.inProgress,
            issueNumber: 8,
            updatedAt: DateTime.utc(2026, 12, 13, 6),
          ),
        },
      );
      await _pumpPage(tester, store: store, source: source);

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-history-refresh-all')),
      );
      await tester.pumpAndSettle();

      expect(source.lookups, hasLength(2));
      expect(find.text('已受理'), findsOneWidget);
      expect(find.text('处理中'), findsOneWidget);
      expect(
        store.entries.map((FeedbackHistoryEntry entry) => entry.status),
        <FeedbackIssueState>[
          FeedbackIssueState.accepted,
          FeedbackIssueState.inProgress,
        ],
      );
      expect(find.text('已刷新 2 条记录'), findsOneWidget);
    });

    testWidgets('刷新失败时展示缓存状态与提示，不影响已有记录', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore store = _FakeFeedbackHistoryStore()
        ..entries.add(
          _entry(
            id: 'WPT-FB-20261213-ABC123',
            kind: FeedbackKind.issue,
            description: '收银页闪退',
            status: FeedbackIssueState.accepted,
            issueNumber: 7,
            lastCheckedAt: DateTime.utc(2026, 12, 13, 5),
          ),
        );
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        error: const FeedbackStatusException('网络不可用'),
      );
      await _pumpPage(tester, store: store, source: source);

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-history-refresh-all')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('feedback-history-error')),
        findsOneWidget,
      );
      expect(find.textContaining('已显示上次缓存状态'), findsOneWidget);
      expect(find.text('已受理'), findsOneWidget);
      expect(find.text('编号：WPT-FB-20261213-ABC123'), findsOneWidget);
      expect(store.entries.single.status, FeedbackIssueState.accepted);
      expect(find.textContaining('1 条失败'), findsOneWidget);
    });

    testWidgets('已修复记录展示修复版本，无版本记录不展示', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore store = _FakeFeedbackHistoryStore()
        ..entries.addAll(<FeedbackHistoryEntry>[
          _entry(
            id: 'WPT-FB-20261213-ABC123',
            kind: FeedbackKind.issue,
            description: '收银页闪退',
            status: FeedbackIssueState.fixed,
            issueNumber: 7,
            fixVersion: '0.2.0',
          ),
          _entry(
            id: 'WPT-FB-20261212-DEF456',
            kind: FeedbackKind.suggestion,
            description: '希望支持批量导入',
            status: FeedbackIssueState.fixed,
            issueNumber: 8,
          ),
        ]);
      await _pumpPage(tester, store: store);

      expect(find.text('修复版本：0.2.0'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey<String>(
            'feedback-history-fix-version-WPT-FB-20261213-ABC123',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>(
            'feedback-history-fix-version-WPT-FB-20261212-DEF456',
          ),
        ),
        findsNothing,
      );
    });

    testWidgets('单条刷新后展示修复版本并持久化', (WidgetTester tester) async {
      final _FakeFeedbackHistoryStore store = _FakeFeedbackHistoryStore()
        ..entries.add(
          _entry(
            id: 'WPT-FB-20261213-ABC123',
            kind: FeedbackKind.issue,
            description: '收银页闪退',
            status: FeedbackIssueState.unknown,
          ),
        );
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        results: <String, FeedbackIssueStatus>{
          'WPT-FB-20261213-ABC123': const FeedbackIssueStatus(
            state: FeedbackIssueState.fixed,
            issueNumber: 7,
            fixVersion: '0.2.0',
          ),
        },
      );
      await _pumpPage(tester, store: store, source: source);

      await tester.tap(
        find.byKey(
          const ValueKey<String>(
            'feedback-history-refresh-WPT-FB-20261213-ABC123',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('修复版本：0.2.0'), findsOneWidget);
      expect(store.entries.single.fixVersion, '0.2.0');
    });

    testWidgets('路由 /settings/feedback/history 可进入我的反馈页', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final GoRouter router = createAppRouter(
        initialLocation: '/settings/feedback/history',
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            feedbackHistoryStoreProvider.overrideWithValue(
              _FakeFeedbackHistoryStore(),
            ),
            feedbackStatusSourceProvider.overrideWithValue(
              _FakeFeedbackStatusSource(),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('我的反馈'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('feedback-history-empty')),
        findsOneWidget,
      );
    });
  });
}

Future<void> _pumpPage(
  WidgetTester tester, {
  required _FakeFeedbackHistoryStore store,
  FeedbackStatusSource? source,
}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        feedbackHistoryStoreProvider.overrideWithValue(store),
        feedbackStatusSourceProvider.overrideWithValue(
          source ?? _FakeFeedbackStatusSource(),
        ),
      ],
      child: const MaterialApp(home: FeedbackHistoryPage()),
    ),
  );
  await tester.pumpAndSettle();
}

FeedbackHistoryEntry _entry({
  required String id,
  required FeedbackKind kind,
  required String description,
  FeedbackIssueState status = FeedbackIssueState.unknown,
  int? issueNumber,
  DateTime? createdAt,
  DateTime? lastCheckedAt,
  DateTime? issueUpdatedAt,
  String? fixVersion,
}) {
  return FeedbackHistoryEntry(
    feedbackId: id,
    kind: kind,
    description: description,
    createdAt: createdAt ?? DateTime.utc(2026, 12, 13, 5),
    status: status,
    issueNumber: issueNumber,
    lastCheckedAt: lastCheckedAt,
    issueUpdatedAt: issueUpdatedAt,
    fixVersion: fixVersion,
  );
}

class _FakeFeedbackHistoryStore implements FeedbackHistoryStore {
  _FakeFeedbackHistoryStore();

  final List<FeedbackHistoryEntry> entries = <FeedbackHistoryEntry>[];

  @override
  Future<List<FeedbackHistoryEntry>> load() async {
    final List<FeedbackHistoryEntry> copy = List<FeedbackHistoryEntry>.of(
      entries,
    );
    copy.sort(
      (FeedbackHistoryEntry a, FeedbackHistoryEntry b) =>
          b.createdAt.compareTo(a.createdAt),
    );
    return copy;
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

class _FakeFeedbackStatusSource implements FeedbackStatusSource {
  _FakeFeedbackStatusSource({
    this.results = const <String, FeedbackIssueStatus>{},
    this.error,
  });

  final Map<String, FeedbackIssueStatus> results;
  final Object? error;
  final List<String> lookups = <String>[];

  @override
  Future<FeedbackIssueStatus> lookup(String feedbackId) async {
    lookups.add(feedbackId);
    final Object? failure = error;
    if (failure != null) {
      throw failure;
    }
    return results[feedbackId] ?? FeedbackIssueStatus.notFound();
  }

  @override
  Future<List<FeedbackIssueStatus>> searchByFeedbackId(
    String feedbackId,
  ) async {
    lookups.add(feedbackId);
    final Object? failure = error;
    if (failure != null) {
      throw failure;
    }
    final FeedbackIssueStatus? result = results[feedbackId];
    return result == null
        ? const <FeedbackIssueStatus>[]
        : <FeedbackIssueStatus>[result];
  }

  @override
  Future<FeedbackIssueSearchPage> listPublicFeedback({
    int page = 1,
    int perPage = 20,
  }) async {
    return const FeedbackIssueSearchPage(
      items: <FeedbackIssueStatus>[],
      totalCount: 0,
    );
  }

  @override
  Future<List<String>> fetchIssueComments(int issueNumber) async {
    return const <String>[];
  }
}
