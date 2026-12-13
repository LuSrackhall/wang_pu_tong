import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/feedback_history_store.dart';
import '../data/feedback_status_source.dart';

/// 「我的反馈」本地历史存储；测试中可注入内存实现。
final feedbackHistoryStoreProvider = Provider<FeedbackHistoryStore>(
  (Ref ref) => FileFeedbackHistoryStore(),
);

/// 反馈状态查询源；测试中可注入固定数据。
final feedbackStatusSourceProvider = Provider<FeedbackStatusSource>(
  (Ref ref) => GitHubFeedbackStatusSource(),
);

/// 一次刷新操作的结果汇总。
final class FeedbackHistoryRefreshResult {
  const FeedbackHistoryRefreshResult({
    required this.total,
    required this.succeeded,
    required this.failed,
  });

  final int total;
  final int succeeded;
  final int failed;
}

/// 「我的反馈」页面状态：本地记录 + 进行中的刷新 + 最近一次刷新错误。
final class FeedbackHistoryState {
  const FeedbackHistoryState({
    required this.entries,
    this.refreshingIds = const <String>{},
    this.refreshingAll = false,
    this.lastRefreshError,
  });

  final List<FeedbackHistoryEntry> entries;
  final Set<String> refreshingIds;
  final bool refreshingAll;
  final String? lastRefreshError;

  FeedbackHistoryState copyWith({
    List<FeedbackHistoryEntry>? entries,
    Set<String>? refreshingIds,
    bool? refreshingAll,
    String? lastRefreshError,
    bool clearRefreshError = false,
  }) {
    return FeedbackHistoryState(
      entries: entries ?? this.entries,
      refreshingIds: refreshingIds ?? this.refreshingIds,
      refreshingAll: refreshingAll ?? this.refreshingAll,
      lastRefreshError: clearRefreshError
          ? null
          : (lastRefreshError ?? this.lastRefreshError),
    );
  }
}

/// 「我的反馈」控制器：加载本地记录并驱动单条/全部状态刷新。
///
/// 刷新失败时保留原记录与缓存状态，仅记录错误提示，不阻塞页面。
class FeedbackHistoryController extends AsyncNotifier<FeedbackHistoryState> {
  @override
  Future<FeedbackHistoryState> build() async {
    final FeedbackHistoryStore store = ref.watch(feedbackHistoryStoreProvider);
    return FeedbackHistoryState(entries: await store.load());
  }

  /// 刷新全部记录；逐条查询，失败的记录保留缓存状态。
  Future<FeedbackHistoryRefreshResult> refreshAll() async {
    final FeedbackHistoryState? current = state.value;
    if (current == null) {
      return const FeedbackHistoryRefreshResult(
        total: 0,
        succeeded: 0,
        failed: 0,
      );
    }
    if (current.refreshingAll) {
      return FeedbackHistoryRefreshResult(
        total: current.entries.length,
        succeeded: 0,
        failed: 0,
      );
    }
    state = AsyncData(
      current.copyWith(
        refreshingAll: true,
        refreshingIds: const <String>{},
        clearRefreshError: true,
      ),
    );
    final FeedbackStatusSource source = ref.read(feedbackStatusSourceProvider);
    final FeedbackHistoryStore store = ref.read(feedbackHistoryStoreProvider);
    final DateTime checkedAt = DateTime.now().toUtc();
    final List<FeedbackHistoryEntry> entries = <FeedbackHistoryEntry>[];
    var failed = 0;
    String? firstError;
    for (final FeedbackHistoryEntry entry in current.entries) {
      try {
        final status = await source.lookup(entry.feedbackId);
        final FeedbackHistoryEntry updated = entry.applyStatus(
          status,
          checkedAt: checkedAt,
        );
        await store.upsert(updated);
        entries.add(updated);
      } on Object catch (error) {
        failed += 1;
        firstError ??= error.toString();
        entries.add(entry);
      }
    }
    state = AsyncData(
      current.copyWith(
        entries: entries,
        refreshingAll: false,
        lastRefreshError: firstError,
        clearRefreshError: failed == 0,
      ),
    );
    return FeedbackHistoryRefreshResult(
      total: current.entries.length,
      succeeded: current.entries.length - failed,
      failed: failed,
    );
  }

  /// 刷新单条记录；返回是否刷新成功。
  Future<bool> refreshEntry(String feedbackId) async {
    final FeedbackHistoryState? current = state.value;
    if (current == null ||
        current.refreshingAll ||
        current.refreshingIds.contains(feedbackId)) {
      return false;
    }
    final Set<String> refreshingIds = <String>{
      ...current.refreshingIds,
      feedbackId,
    };
    state = AsyncData(
      current.copyWith(refreshingIds: refreshingIds, clearRefreshError: true),
    );
    try {
      final status = await ref
          .read(feedbackStatusSourceProvider)
          .lookup(feedbackId);
      final DateTime checkedAt = DateTime.now().toUtc();
      final FeedbackHistoryState latest = state.value ?? current;
      final List<FeedbackHistoryEntry> entries = <FeedbackHistoryEntry>[
        for (final FeedbackHistoryEntry entry in latest.entries)
          entry.feedbackId == feedbackId
              ? entry.applyStatus(status, checkedAt: checkedAt)
              : entry,
      ];
      final FeedbackHistoryEntry updated = entries.firstWhere(
        (FeedbackHistoryEntry entry) => entry.feedbackId == feedbackId,
      );
      await ref.read(feedbackHistoryStoreProvider).upsert(updated);
      state = AsyncData(
        latest.copyWith(
          entries: entries,
          refreshingIds: <String>{...latest.refreshingIds}..remove(feedbackId),
          clearRefreshError: true,
        ),
      );
      return true;
    } on Object catch (error) {
      final FeedbackHistoryState latest = state.value ?? current;
      state = AsyncData(
        latest.copyWith(
          refreshingIds: <String>{...latest.refreshingIds}..remove(feedbackId),
          lastRefreshError: error.toString(),
        ),
      );
      return false;
    }
  }
}

final feedbackHistoryControllerProvider =
    AsyncNotifierProvider<FeedbackHistoryController, FeedbackHistoryState>(
      FeedbackHistoryController.new,
      isAutoDispose: true,
    );
