import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/feedback_history_store.dart';
import '../data/feedback_status_source.dart';
import '../domain/feedback_models.dart';
import '../domain/feedback_status.dart';
import 'feedback_history_controller.dart';

/// 反馈编号输入校验正则：8 位日期 + 6 位 Crockford Base32 后缀。
final RegExp feedbackRecoveryIdPattern = RegExp(
  r'^WPT-FB-\d{8}-[0-9A-HJKMNP-TV-Z]{6}$',
);

/// 规范化反馈编号：去掉首尾空白并转大写。
String normalizeFeedbackRecoveryId(String raw) => raw.trim().toUpperCase();

/// 「找回我的反馈」页状态：按编号查询与公开反馈列表两部分。
final class FeedbackRecoveryState {
  const FeedbackRecoveryState({
    this.listItems = const <FeedbackIssueStatus>[],
    this.listTotalCount = 0,
    this.listPage = 0,
    this.listLoading = false,
    this.listLoadingMore = false,
    this.listHasMore = false,
    this.listError,
    this.listLoadMoreError,
    this.querying = false,
    this.hasQueried = false,
    this.queryFeedbackId,
    this.queryResults = const <FeedbackIssueStatus>[],
    this.queryError,
    this.addedFeedbackIds = const <String>{},
    this.addingFeedbackIds = const <String>{},
  });

  final List<FeedbackIssueStatus> listItems;
  final int listTotalCount;
  final int listPage;
  final bool listLoading;
  final bool listLoadingMore;
  final bool listHasMore;
  final String? listError;
  final String? listLoadMoreError;

  final bool querying;
  final bool hasQueried;
  final String? queryFeedbackId;
  final List<FeedbackIssueStatus> queryResults;
  final String? queryError;

  /// 已加入「我的反馈」本地列表的反馈编号。
  final Set<String> addedFeedbackIds;

  /// 正在写入「我的反馈」本地列表的反馈编号。
  final Set<String> addingFeedbackIds;

  FeedbackRecoveryState copyWith({
    List<FeedbackIssueStatus>? listItems,
    int? listTotalCount,
    int? listPage,
    bool? listLoading,
    bool? listLoadingMore,
    bool? listHasMore,
    String? listError,
    bool clearListError = false,
    String? listLoadMoreError,
    bool clearListLoadMoreError = false,
    bool? querying,
    bool? hasQueried,
    String? queryFeedbackId,
    List<FeedbackIssueStatus>? queryResults,
    String? queryError,
    bool clearQueryError = false,
    Set<String>? addedFeedbackIds,
    Set<String>? addingFeedbackIds,
  }) {
    return FeedbackRecoveryState(
      listItems: listItems ?? this.listItems,
      listTotalCount: listTotalCount ?? this.listTotalCount,
      listPage: listPage ?? this.listPage,
      listLoading: listLoading ?? this.listLoading,
      listLoadingMore: listLoadingMore ?? this.listLoadingMore,
      listHasMore: listHasMore ?? this.listHasMore,
      listError: clearListError ? null : (listError ?? this.listError),
      listLoadMoreError: clearListLoadMoreError
          ? null
          : (listLoadMoreError ?? this.listLoadMoreError),
      querying: querying ?? this.querying,
      hasQueried: hasQueried ?? this.hasQueried,
      queryFeedbackId: queryFeedbackId ?? this.queryFeedbackId,
      queryResults: queryResults ?? this.queryResults,
      queryError: clearQueryError ? null : (queryError ?? this.queryError),
      addedFeedbackIds: addedFeedbackIds ?? this.addedFeedbackIds,
      addingFeedbackIds: addingFeedbackIds ?? this.addingFeedbackIds,
    );
  }
}

/// 「找回我的反馈」控制器：按反馈编号查询与公开反馈列表分页加载。
class FeedbackRecoveryController extends AsyncNotifier<FeedbackRecoveryState> {
  static const int _pageSize = 20;
  static const int _maxProgressNotes = 5;
  static const int _maxProgressNoteLength = 200;

  final Map<int, List<String>> _commentsCache = <int, List<String>>{};

  @override
  Future<FeedbackRecoveryState> build() async {
    Set<String> addedFeedbackIds = const <String>{};
    try {
      final FeedbackHistoryStore store = ref.watch(
        feedbackHistoryStoreProvider,
      );
      final List<FeedbackHistoryEntry> entries = await store.load();
      addedFeedbackIds = <String>{
        for (final FeedbackHistoryEntry entry in entries) entry.feedbackId,
      };
    } on Object {
      // 本地历史缺失或损坏不影响「找回我的反馈」入口。
    }
    return _loadFirstPage(
      FeedbackRecoveryState(
        listLoading: true,
        addedFeedbackIds: addedFeedbackIds,
      ),
    );
  }

  Future<FeedbackRecoveryState> _loadFirstPage(
    FeedbackRecoveryState current,
  ) async {
    try {
      final FeedbackIssueSearchPage page = await ref
          .read(feedbackStatusSourceProvider)
          .listPublicFeedback(page: 1, perPage: _pageSize);
      final List<FeedbackIssueStatus> items = _dedupeStatuses(page.items);
      return current.copyWith(
        listItems: items,
        listTotalCount: page.totalCount,
        listPage: 1,
        listLoading: false,
        listHasMore:
            page.items.length >= _pageSize && items.length < page.totalCount,
        clearListError: true,
      );
    } on Object catch (error) {
      return current.copyWith(listLoading: false, listError: error.toString());
    }
  }

  /// 重新加载公开反馈列表第一页（用于加载失败后的重试）。
  Future<void> reloadPublicFeedback() async {
    final FeedbackRecoveryState? current = state.value;
    if (current == null) {
      return;
    }
    state = AsyncData(
      current.copyWith(
        listLoading: true,
        listItems: const <FeedbackIssueStatus>[],
        listPage: 0,
        listTotalCount: 0,
        listHasMore: false,
        clearListError: true,
        clearListLoadMoreError: true,
      ),
    );
    final FeedbackRecoveryState loaded = await _loadFirstPage(state.value!);
    state = AsyncData(loaded);
  }

  /// 加载公开反馈列表下一页，按 issueNumber 去重并追加。
  Future<void> loadMorePublicFeedback() async {
    final FeedbackRecoveryState? current = state.value;
    if (current == null || current.listLoadingMore || !current.listHasMore) {
      return;
    }
    state = AsyncData(
      current.copyWith(listLoadingMore: true, clearListLoadMoreError: true),
    );
    try {
      final FeedbackIssueSearchPage page = await ref
          .read(feedbackStatusSourceProvider)
          .listPublicFeedback(page: current.listPage + 1, perPage: _pageSize);
      final FeedbackRecoveryState latest = state.value ?? current;
      final List<FeedbackIssueStatus> merged = _dedupeStatuses(
        page.items,
        existing: latest.listItems,
      );
      state = AsyncData(
        latest.copyWith(
          listItems: merged,
          listTotalCount: page.totalCount,
          listPage: latest.listPage + 1,
          listLoadingMore: false,
          listHasMore:
              page.items.length >= _pageSize && merged.length < page.totalCount,
        ),
      );
    } on Object catch (error) {
      final FeedbackRecoveryState latest = state.value ?? current;
      state = AsyncData(
        latest.copyWith(
          listLoadingMore: false,
          listLoadMoreError: error.toString(),
        ),
      );
    }
  }

  /// 按反馈编号查询公开反馈 Issue；调用前应已通过输入校验。
  Future<void> searchByFeedbackId(String feedbackId) async {
    final String normalized = normalizeFeedbackRecoveryId(feedbackId);
    final FeedbackRecoveryState? current = state.value;
    if (current == null || !feedbackRecoveryIdPattern.hasMatch(normalized)) {
      return;
    }
    state = AsyncData(
      current.copyWith(
        querying: true,
        hasQueried: false,
        queryFeedbackId: normalized,
        queryResults: const <FeedbackIssueStatus>[],
        clearQueryError: true,
      ),
    );
    try {
      final List<FeedbackIssueStatus> results = await ref
          .read(feedbackStatusSourceProvider)
          .searchByFeedbackId(normalized);
      final FeedbackRecoveryState latest = state.value ?? current;
      if (latest.queryFeedbackId != normalized) {
        return;
      }
      state = AsyncData(
        latest.copyWith(
          querying: false,
          hasQueried: true,
          queryResults: results,
        ),
      );
    } on Object catch (error) {
      final FeedbackRecoveryState latest = state.value ?? current;
      if (latest.queryFeedbackId != normalized) {
        return;
      }
      state = AsyncData(
        latest.copyWith(
          querying: false,
          hasQueried: true,
          queryError: error.toString(),
        ),
      );
    }
  }

  /// 重试最近一次按编号查询。
  Future<void> retrySearch() async {
    final String? feedbackId = state.value?.queryFeedbackId;
    if (feedbackId != null) {
      await searchByFeedbackId(feedbackId);
    }
  }

  /// 读取 Issue 评论正文（软失败返回 const []，并做内存缓存）。
  Future<List<String>> loadComments(int issueNumber) async {
    final List<String>? cached = _commentsCache[issueNumber];
    if (cached != null) {
      return cached;
    }
    try {
      final List<String> comments = await ref
          .read(feedbackStatusSourceProvider)
          .fetchIssueComments(issueNumber);
      _commentsCache[issueNumber] = comments;
      return comments;
    } on Object {
      return const <String>[];
    }
  }

  /// 把找回结果「加入我的反馈」本地列表。
  Future<bool> addToMyFeedback(FeedbackIssueStatus status) async {
    final FeedbackRecoveryState? current = state.value;
    final String? feedbackId = status.feedbackId;
    if (current == null || feedbackId == null || feedbackId.isEmpty) {
      return false;
    }
    if (current.addedFeedbackIds.contains(feedbackId)) {
      return true;
    }
    state = AsyncData(
      current.copyWith(
        addingFeedbackIds: <String>{...current.addingFeedbackIds, feedbackId},
      ),
    );
    try {
      final DateTime now = DateTime.now().toUtc();
      final FeedbackHistoryEntry entry = FeedbackHistoryEntry(
        feedbackId: feedbackId,
        kind: _inferFeedbackKind(status),
        description: _descriptionForStatus(status),
        createdAt: status.createdAt ?? now,
        issueNumber: status.issueNumber,
        issueUrl: status.htmlUrl,
        status: status.state,
        lastCheckedAt: now,
        issueUpdatedAt: status.updatedAt,
        fixVersion: status.fixVersion,
      );
      await ref.read(feedbackHistoryStoreProvider).upsert(entry);
      final FeedbackRecoveryState latest = state.value ?? current;
      state = AsyncData(
        latest.copyWith(
          addedFeedbackIds: <String>{...latest.addedFeedbackIds, feedbackId},
          addingFeedbackIds: <String>{...latest.addingFeedbackIds}
            ..remove(feedbackId),
        ),
      );
      ref.invalidate(feedbackHistoryControllerProvider);
      return true;
    } on Object {
      final FeedbackRecoveryState latest = state.value ?? current;
      state = AsyncData(
        latest.copyWith(
          addingFeedbackIds: <String>{...latest.addingFeedbackIds}
            ..remove(feedbackId),
        ),
      );
      return false;
    }
  }

  /// 合并 Issue 正文与评论的处理进展：每条截断 200 字、最多 5 条。
  List<String> mergeProgressNotes(
    FeedbackIssueStatus status,
    List<String> comments,
  ) {
    final List<String> merged = <String>[];
    void addNote(String raw) {
      if (merged.length >= _maxProgressNotes) {
        return;
      }
      final String text = raw.trim();
      if (text.isEmpty || merged.contains(text)) {
        return;
      }
      merged.add(
        text.length > _maxProgressNoteLength
            ? text.substring(0, _maxProgressNoteLength)
            : text,
      );
    }

    for (final String note in status.progressNotes) {
      addNote(note);
    }
    for (final String note in GitHubFeedbackStatusSource.buildProgressNotes(
      body: status.body,
      comments: comments,
    )) {
      addNote(note);
    }
    return List<String>.unmodifiable(merged);
  }

  FeedbackKind _inferFeedbackKind(FeedbackIssueStatus status) {
    final String body = status.body ?? '';
    for (final FeedbackKind kind in FeedbackKind.values) {
      if (RegExp(
        '类型\\s*[：:]\\s*${RegExp.escape(kind.label)}(?:\\s|\$)',
      ).hasMatch(body)) {
        return kind;
      }
    }
    final RegExpMatch? wireMatch = RegExp(
      r'feedback_kind\s*:\s*([a-z]+)',
    ).firstMatch(body);
    final FeedbackKind? fromWire = FeedbackKind.tryParse(wireMatch?.group(1));
    if (fromWire != null) {
      return fromWire;
    }
    final Set<String> labels = <String>{
      for (final String label in status.labels) label.toLowerCase(),
    };
    if (labels.contains('enhancement')) {
      return FeedbackKind.suggestion;
    }
    if (labels.contains('bug')) {
      return FeedbackKind.issue;
    }
    return FeedbackKind.other;
  }

  String _descriptionForStatus(FeedbackIssueStatus status) {
    final String title = (status.title ?? '').trim();
    final RegExpMatch? match = RegExp(
      r'^\[反馈\]\s*WPT-FB-\d{8}-[0-9A-HJKMNP-TV-Z]{6}\s*(.*)$',
    ).firstMatch(title);
    final String summary = match?.group(1)?.trim() ?? '';
    if (summary.isNotEmpty) {
      return summary;
    }
    if (title.isNotEmpty) {
      return title;
    }
    return status.feedbackId ?? '';
  }

  List<FeedbackIssueStatus> _dedupeStatuses(
    Iterable<FeedbackIssueStatus> incoming, {
    Iterable<FeedbackIssueStatus> existing = const <FeedbackIssueStatus>[],
  }) {
    final Set<String> seen = <String>{
      for (final FeedbackIssueStatus item in existing) _statusKey(item),
    };
    final List<FeedbackIssueStatus> result = <FeedbackIssueStatus>[...existing];
    for (final FeedbackIssueStatus item in incoming) {
      final String key = _statusKey(item);
      if (seen.add(key)) {
        result.add(item);
      }
    }
    return List<FeedbackIssueStatus>.unmodifiable(result);
  }

  String _statusKey(FeedbackIssueStatus status) {
    if (status.issueNumber != null) {
      return 'issue:${status.issueNumber}';
    }
    if (status.feedbackId != null) {
      return 'feedback:${status.feedbackId}';
    }
    if (status.htmlUrl != null) {
      return 'url:${status.htmlUrl}';
    }
    return 'title:${status.title ?? ''}';
  }
}

final feedbackRecoveryControllerProvider =
    AsyncNotifierProvider<FeedbackRecoveryController, FeedbackRecoveryState>(
      FeedbackRecoveryController.new,
      isAutoDispose: true,
    );
