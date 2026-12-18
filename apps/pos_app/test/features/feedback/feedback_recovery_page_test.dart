// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/feedback/application/feedback_history_controller.dart';
import 'package:pos_app/features/feedback/data/feedback_history_store.dart';
import 'package:pos_app/features/feedback/data/feedback_status_source.dart';
import 'package:pos_app/features/feedback/domain/feedback_models.dart';
import 'package:pos_app/features/feedback/domain/feedback_status.dart';
import 'package:pos_app/features/feedback/feedback_history_page.dart';
import 'package:pos_app/features/feedback/feedback_recovery_page.dart';

const String _feedbackId = 'WPT-FB-20261219-A12345';

void main() {
  group('FeedbackRecoveryPage', () {
    testWidgets('初始加载公开反馈列表并按 [反馈] <编号> 展示条目', (WidgetTester tester) async {
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        publicPages: <int, FeedbackIssueSearchPage>{
          1: FeedbackIssueSearchPage(
            items: <FeedbackIssueStatus>[_listStatus(1), _listStatus(2)],
            totalCount: 2,
          ),
        },
      );
      await _pumpRecoveryPage(tester, source: source);

      expect(source.listPagesRequested, <int>[1]);
      expect(find.text('[反馈] WPT-FB-20261219-A00001 摘要 1'), findsOneWidget);
      expect(find.text('[反馈] WPT-FB-20261219-A00002 摘要 2'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey<String>(
            'feedback-recovery-list-item-WPT-FB-20261219-A00001',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('公开列表满页时展示加载更多并追加下一页条目', (WidgetTester tester) async {
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        publicPages: <int, FeedbackIssueSearchPage>{
          1: FeedbackIssueSearchPage(
            items: <FeedbackIssueStatus>[
              for (int index = 1; index <= 20; index++) _listStatus(index),
            ],
            totalCount: 25,
          ),
          2: FeedbackIssueSearchPage(
            items: <FeedbackIssueStatus>[
              for (int index = 21; index <= 25; index++) _listStatus(index),
            ],
            totalCount: 25,
          ),
        },
      );
      await _pumpRecoveryPage(tester, source: source);

      final Finder loadMore = find.byKey(
        const ValueKey<String>('feedback-recovery-load-more'),
      );
      await tester.scrollUntilVisible(
        loadMore,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(loadMore);
      await tester.pumpAndSettle();

      expect(source.listPagesRequested, <int>[1, 2]);
      expect(find.text('[反馈] WPT-FB-20261219-A00021 摘要 21'), findsOneWidget);
      expect(loadMore, findsNothing);
    });

    testWidgets('按反馈编号查询成功并展示状态、进展、修复版本、链接、更新时间', (WidgetTester tester) async {
      final FeedbackIssueStatus status = _recoveryStatus();
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        searchResults: <FeedbackIssueStatus>[status],
      );
      await _pumpRecoveryPage(tester, source: source);

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-recovery-input')),
        '  wpt-fb-20261219-a12345  ',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-recovery-search')),
      );
      await tester.pumpAndSettle();

      expect(source.searchQueries, <String>[_feedbackId]);
      expect(
        find.byKey(
          const ValueKey<String>('feedback-recovery-result-$_feedbackId'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('feedback-recovery-status-$_feedbackId'),
        ),
        findsOneWidget,
      );
      expect(find.text('已修复'), findsOneWidget);
      expect(find.text('已定位问题'), findsOneWidget);
      expect(find.text('修复版本：0.2.0'), findsOneWidget);
      expect(
        find.text('https://github.com/LuSrackhall/wang_pu_tong/issues/42'),
        findsOneWidget,
      );
      final Finder updated = find.byKey(
        const ValueKey<String>('feedback-recovery-updated-$_feedbackId'),
      );
      expect(updated, findsOneWidget);
      expect((tester.widget<Text>(updated)).data, startsWith('更新时间：'));
    });

    testWidgets('按反馈编号查询无结果时展示「未找到」', (WidgetTester tester) async {
      await _pumpRecoveryPage(tester, source: _FakeFeedbackStatusSource());

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-recovery-input')),
        _feedbackId,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-recovery-search')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('feedback-recovery-not-found')),
        findsOneWidget,
      );
      expect(find.text('未找到相关反馈'), findsOneWidget);
    });

    testWidgets('反馈编号格式非法时展示校验错误且不发请求', (WidgetTester tester) async {
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource();
      await _pumpRecoveryPage(tester, source: source);

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-recovery-input')),
        'WPT-FB-2026-ABC',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-recovery-search')),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('feedback-recovery-validation')),
        findsOneWidget,
      );
      expect(find.textContaining('请输入正确的反馈编号'), findsOneWidget);
      expect(source.searchQueries, isEmpty);
    });

    testWidgets('按反馈编号查询失败显示错误提示，点击重试后成功', (WidgetTester tester) async {
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        searchResults: <FeedbackIssueStatus>[_recoveryStatus()],
        searchFailuresRemaining: 1,
      );
      await _pumpRecoveryPage(tester, source: source);

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-recovery-input')),
        _feedbackId,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-recovery-search')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('feedback-recovery-error')),
        findsOneWidget,
      );
      expect(find.textContaining('查询失败'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-recovery-error-retry')),
      );
      await tester.pumpAndSettle();

      expect(source.searchQueries.length, 2);
      expect(
        find.byKey(
          const ValueKey<String>('feedback-recovery-result-$_feedbackId'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('公开列表加载失败可重试，加载更多失败保留已加载条目', (WidgetTester tester) async {
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        publicPages: <int, FeedbackIssueSearchPage>{
          1: FeedbackIssueSearchPage(
            items: <FeedbackIssueStatus>[
              for (int index = 1; index <= 20; index++) _listStatus(index),
            ],
            totalCount: 25,
          ),
        },
        listFailuresRemaining: 1,
        loadMoreFailuresRemaining: 1,
      );
      await _pumpRecoveryPage(tester, source: source);

      expect(
        find.byKey(const ValueKey<String>('feedback-recovery-list-error')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-recovery-list-retry')),
      );
      await tester.pumpAndSettle();

      final Finder loadMore = find.byKey(
        const ValueKey<String>('feedback-recovery-load-more'),
      );
      await tester.scrollUntilVisible(
        loadMore,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(loadMore);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('feedback-recovery-load-more-error')),
        findsOneWidget,
      );
      expect(find.text('[反馈] WPT-FB-20261219-A00001 摘要 1'), findsOneWidget);
    });

    testWidgets('Issue 评论获取失败不阻塞结果与处理进展展示', (WidgetTester tester) async {
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        searchResults: <FeedbackIssueStatus>[_recoveryStatus()],
        commentFailures: true,
      );
      await _pumpRecoveryPage(tester, source: source);

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-recovery-input')),
        _feedbackId,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-recovery-search')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey<String>('feedback-recovery-result-$_feedbackId'),
        ),
        findsOneWidget,
      );
      expect(find.text('已定位问题'), findsOneWidget);
      expect(source.commentIssueNumbers, contains(42));
    });

    testWidgets('「加入我的反馈」写入 store 并可在「我的反馈」列表继续跟踪', (
      WidgetTester tester,
    ) async {
      final _FakeFeedbackHistoryStore store = _FakeFeedbackHistoryStore();
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        searchResults: <FeedbackIssueStatus>[_recoveryStatus()],
      );
      await _pumpRecoveryPage(tester, store: store, source: source);

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-recovery-input')),
        _feedbackId,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-recovery-search')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(
          const ValueKey<String>('feedback-recovery-add-$_feedbackId'),
        ),
      );
      await tester.pumpAndSettle();

      expect(store.entries, hasLength(1));
      final FeedbackHistoryEntry entry = store.entries.single;
      expect(entry.feedbackId, _feedbackId);
      expect(entry.kind, FeedbackKind.suggestion);
      expect(entry.description, '收银页闪退');
      expect(entry.status, FeedbackIssueState.fixed);
      expect(entry.issueNumber, 42);
      expect(entry.fixVersion, '0.2.0');
      expect(find.text('已加入我的反馈'), findsOneWidget);
      expect(find.text('已在我的反馈'), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            feedbackHistoryStoreProvider.overrideWithValue(store),
            feedbackStatusSourceProvider.overrideWithValue(source),
          ],
          child: const MaterialApp(home: FeedbackHistoryPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey<String>('feedback-history-entry-$_feedbackId'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('无本地历史（store 为空）时仍可查询并看到处理进展', (WidgetTester tester) async {
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        searchResults: <FeedbackIssueStatus>[_recoveryStatus()],
      );
      await _pumpRecoveryPage(
        tester,
        store: _FakeFeedbackHistoryStore(),
        source: source,
      );

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-recovery-input')),
        _feedbackId,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-recovery-search')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey<String>('feedback-recovery-result-$_feedbackId'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('本地历史损坏（load 抛错）时仍可查询', (WidgetTester tester) async {
      final _FakeFeedbackStatusSource source = _FakeFeedbackStatusSource(
        searchResults: <FeedbackIssueStatus>[_recoveryStatus()],
      );
      await _pumpRecoveryPage(
        tester,
        store: _FakeFeedbackHistoryStore(
          loadError: const FormatException('history.json 损坏'),
        ),
        source: source,
      );

      await tester.enterText(
        find.byKey(const ValueKey<String>('feedback-recovery-input')),
        _feedbackId,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('feedback-recovery-search')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey<String>('feedback-recovery-result-$_feedbackId'),
        ),
        findsOneWidget,
      );
    });
  });
}

Future<void> _pumpRecoveryPage(
  WidgetTester tester, {
  _FakeFeedbackHistoryStore? store,
  required _FakeFeedbackStatusSource source,
}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        feedbackHistoryStoreProvider.overrideWithValue(
          store ?? _FakeFeedbackHistoryStore(),
        ),
        feedbackStatusSourceProvider.overrideWithValue(source),
      ],
      child: const MaterialApp(home: FeedbackRecoveryPage()),
    ),
  );
  await tester.pumpAndSettle();
}

FeedbackIssueStatus _recoveryStatus() {
  return FeedbackIssueStatus(
    state: FeedbackIssueState.fixed,
    issueNumber: 42,
    htmlUrl: 'https://github.com/LuSrackhall/wang_pu_tong/issues/42',
    title: '[反馈] $_feedbackId 收银页闪退',
    labels: const <String>['source:user-feedback', 'status:fixed'],
    updatedAt: DateTime.utc(2026, 12, 19, 4, 30),
    fixVersion: '0.2.0',
    body: '类型：建议\n反馈编号：$_feedbackId',
    progressNotes: const <String>['已定位问题'],
    createdAt: DateTime.utc(2026, 12, 19, 3),
    feedbackId: _feedbackId,
  );
}

FeedbackIssueStatus _listStatus(int index) {
  final String suffix = 'A${index.toString().padLeft(5, '0')}';
  final String feedbackId = 'WPT-FB-20261219-$suffix';
  return FeedbackIssueStatus(
    state: FeedbackIssueState.accepted,
    issueNumber: 1000 + index,
    title: '[反馈] $feedbackId 摘要 $index',
    updatedAt: DateTime.utc(2026, 12, 19, 1),
    feedbackId: feedbackId,
  );
}

class _FakeFeedbackHistoryStore implements FeedbackHistoryStore {
  _FakeFeedbackHistoryStore({this.loadError});

  final List<FeedbackHistoryEntry> entries = <FeedbackHistoryEntry>[];
  final Object? loadError;

  @override
  Future<List<FeedbackHistoryEntry>> load() async {
    final Object? error = loadError;
    if (error != null) {
      throw error;
    }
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

class _FakeFeedbackStatusSource implements FeedbackStatusSource {
  _FakeFeedbackStatusSource({
    List<FeedbackIssueStatus> searchResults = const <FeedbackIssueStatus>[],
    Map<int, FeedbackIssueSearchPage> publicPages =
        const <int, FeedbackIssueSearchPage>{},
    this.searchFailuresRemaining = 0,
    this.listFailuresRemaining = 0,
    this.loadMoreFailuresRemaining = 0,
    this.commentFailures = false,
  }) : _searchResults = searchResults,
       _publicPages = publicPages;

  final List<FeedbackIssueStatus> _searchResults;
  final Map<int, FeedbackIssueSearchPage> _publicPages;
  int searchFailuresRemaining;
  int listFailuresRemaining;
  int loadMoreFailuresRemaining;
  final bool commentFailures;

  final List<String> searchQueries = <String>[];
  final List<int> listPagesRequested = <int>[];
  final List<int> commentIssueNumbers = <int>[];

  @override
  Future<FeedbackIssueStatus> lookup(String feedbackId) async {
    return FeedbackIssueStatus.notFound();
  }

  @override
  Future<List<FeedbackIssueStatus>> searchByFeedbackId(
    String feedbackId,
  ) async {
    searchQueries.add(feedbackId);
    if (searchFailuresRemaining > 0) {
      searchFailuresRemaining -= 1;
      throw const FeedbackStatusException('网络不可用');
    }
    return _searchResults;
  }

  @override
  Future<FeedbackIssueSearchPage> listPublicFeedback({
    int page = 1,
    int perPage = 20,
  }) async {
    listPagesRequested.add(page);
    if (listFailuresRemaining > 0) {
      listFailuresRemaining -= 1;
      throw const FeedbackStatusException('公开列表不可用');
    }
    if (page > 1 && loadMoreFailuresRemaining > 0) {
      loadMoreFailuresRemaining -= 1;
      throw const FeedbackStatusException('加载更多不可用');
    }
    return _publicPages[page] ??
        const FeedbackIssueSearchPage(
          items: <FeedbackIssueStatus>[],
          totalCount: 0,
        );
  }

  @override
  Future<List<String>> fetchIssueComments(int issueNumber) async {
    commentIssueNumbers.add(issueNumber);
    if (commentFailures) {
      throw const FeedbackStatusException('评论不可用');
    }
    return const <String>[];
  }
}
