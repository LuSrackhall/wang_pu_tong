import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../domain/feedback_status.dart';

/// 反馈状态查询异常；调用方展示缓存状态并提示稍后重试。
class FeedbackStatusException implements Exception {
  const FeedbackStatusException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 公开反馈 Issue 列表的一页结果。
class FeedbackIssueSearchPage {
  const FeedbackIssueSearchPage({
    required this.items,
    required this.totalCount,
  });

  final List<FeedbackIssueStatus> items;
  final int totalCount;
}

/// 反馈状态查询源接口，便于测试注入固定数据。
abstract class FeedbackStatusSource {
  Future<FeedbackIssueStatus> lookup(String feedbackId);

  /// 按反馈编号查询，返回全部匹配的公开反馈 Issue。
  Future<List<FeedbackIssueStatus>> searchByFeedbackId(String feedbackId);

  /// 公开反馈 Issue 列表（分页，`totalCount` 为 GitHub search 的 total_count）。
  Future<FeedbackIssueSearchPage> listPublicFeedback({
    int page = 1,
    int perPage = 20,
  });

  /// 读取 Issue 评论正文；取不到时返回 const []（软失败）。
  Future<List<String>> fetchIssueComments(int issueNumber);
}

/// 通过公开 GitHub Issues 搜索 API 查询反馈处理状态。
class GitHubFeedbackStatusSource implements FeedbackStatusSource {
  GitHubFeedbackStatusSource({
    this.repository = 'LuSrackhall/wang_pu_tong',
    this.apiRoot = 'https://api.github.com',
    this.requestTimeout = const Duration(seconds: 8),
    HttpClient? httpClient,
  }) : _httpClient = httpClient ?? HttpClient();

  final String repository;
  final String apiRoot;
  final Duration requestTimeout;
  final HttpClient _httpClient;

  static final RegExp _publicFeedbackTitlePattern = RegExp(
    r'^\[反馈\]\s+(WPT-FB-\d{8}-[0-9A-HJKMNP-TV-Z]{6})\b',
  );
  static const int _maxProgressNoteLength = 200;
  static const int _maxProgressNotes = 5;

  /// 仓库标签已双语改名，公开列表按完整标签名过滤。
  static const String publicFeedbackLabel = 'source:user-feedback｜用户反馈来源';

  @override
  Future<FeedbackIssueStatus> lookup(String feedbackId) async {
    final String trimmed = feedbackId.trim();
    if (trimmed.isEmpty) {
      throw const FeedbackStatusException('反馈编号不能为空');
    }
    try {
      return await _lookup(trimmed).timeout(requestTimeout);
    } on TimeoutException {
      throw const FeedbackStatusException('GitHub 状态查询超时');
    }
  }

  @override
  Future<List<FeedbackIssueStatus>> searchByFeedbackId(
    String feedbackId,
  ) async {
    final String trimmed = feedbackId.trim();
    if (trimmed.isEmpty) {
      throw const FeedbackStatusException('反馈编号不能为空');
    }
    try {
      return await _searchByFeedbackId(trimmed).timeout(requestTimeout);
    } on TimeoutException {
      throw const FeedbackStatusException('GitHub 状态查询超时');
    }
  }

  Future<List<FeedbackIssueStatus>> _searchByFeedbackId(
    String feedbackId,
  ) async {
    final Map<String, Object?> json = await _getSearchJson(<String, String>{
      'q': '"$feedbackId" repo:$repository',
      'per_page': '5',
    });
    return parseSearchResults(json, feedbackId: feedbackId);
  }

  @override
  Future<FeedbackIssueSearchPage> listPublicFeedback({
    int page = 1,
    int perPage = 20,
  }) async {
    try {
      return await _listPublicFeedback(
        page: page,
        perPage: perPage,
      ).timeout(requestTimeout);
    } on TimeoutException {
      throw const FeedbackStatusException('GitHub 状态查询超时');
    }
  }

  Future<FeedbackIssueSearchPage> _listPublicFeedback({
    required int page,
    required int perPage,
  }) async {
    final Map<String, Object?> json = await _getSearchJson(<String, String>{
      'q': 'repo:$repository label:"$publicFeedbackLabel"',
      'sort': 'updated',
      'order': 'desc',
      'per_page': '$perPage',
      'page': '$page',
    });
    return parsePublicFeedbackResponse(json);
  }

  @override
  Future<List<String>> fetchIssueComments(int issueNumber) async {
    try {
      final Object? decoded = await _getJsonValue(
        _apiUri(
          '/repos/$repository/issues/$issueNumber/comments',
          queryParameters: <String, String>{'per_page': '20'},
        ),
      ).timeout(requestTimeout);
      if (decoded is! List) {
        return const <String>[];
      }
      final List<String> comments = <String>[];
      for (final Object? entry in decoded) {
        if (entry is Map) {
          final String trimmed = (_stringOrNull(entry['body']) ?? '').trim();
          if (trimmed.isNotEmpty) {
            comments.add(trimmed);
          }
        }
      }
      return comments;
    } on Object {
      return const <String>[];
    }
  }

  Future<FeedbackIssueStatus> _lookup(String feedbackId) async {
    final Map<String, Object?> json = await _getSearchJson(<String, String>{
      'q': '"$feedbackId" repo:$repository',
      'per_page': '5',
    });
    return parseSearchResponse(json, feedbackId: feedbackId);
  }

  Uri _apiUri(String path, {Map<String, String>? queryParameters}) {
    final String root = apiRoot.replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$root$path').replace(queryParameters: queryParameters);
  }

  Future<Map<String, Object?>> _getSearchJson(
    Map<String, String> queryParameters,
  ) async {
    final Object? decoded = await _getJsonValue(
      _apiUri('/search/issues', queryParameters: queryParameters),
    );
    if (decoded is! Map) {
      throw const FeedbackStatusException('GitHub 状态响应格式不正确');
    }
    return decoded.cast<String, Object?>();
  }

  Future<Object?> _getJsonValue(Uri uri) async {
    final HttpClientRequest request;
    final HttpClientResponse response;
    try {
      request = await _httpClient.getUrl(uri);
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      request.headers.set(HttpHeaders.userAgentHeader, 'wang_pu_tong-feedback');
      response = await request.close();
    } on IOException catch (error) {
      throw FeedbackStatusException('无法连接 GitHub：$error');
    }
    if (response.statusCode != HttpStatus.ok) {
      throw FeedbackStatusException(
        'GitHub 状态查询失败：HTTP ${response.statusCode}',
      );
    }
    final String body = await response.transform(utf8.decoder).join();
    try {
      return jsonDecode(body);
    } on FormatException {
      throw const FeedbackStatusException('GitHub 状态响应不是有效 JSON');
    }
  }

  /// 解析 GitHub `search/issues` 响应；`items` 为空表示未录入。
  static FeedbackIssueStatus parseSearchResponse(
    Map<String, Object?> json, {
    required String feedbackId,
  }) {
    for (final Map<String, Object?> item in _items(json)) {
      final String title = _stringOrNull(item['title']) ?? '';
      final String body = _stringOrNull(item['body']) ?? '';
      if (title.contains(feedbackId) || body.contains(feedbackId)) {
        return _parseIssueStatus(item, fallbackFeedbackId: feedbackId);
      }
    }
    return FeedbackIssueStatus.notFound();
  }

  /// 解析按编号查询的 `search/issues` 响应，返回全部匹配项。
  static List<FeedbackIssueStatus> parseSearchResults(
    Map<String, Object?> json, {
    required String feedbackId,
  }) {
    final List<FeedbackIssueStatus> results = <FeedbackIssueStatus>[];
    for (final Map<String, Object?> item in _items(json)) {
      final String title = _stringOrNull(item['title']) ?? '';
      final String body = _stringOrNull(item['body']) ?? '';
      if (title.contains(feedbackId) || body.contains(feedbackId)) {
        results.add(_parseIssueStatus(item, fallbackFeedbackId: feedbackId));
      }
    }
    return results;
  }

  /// 解析公开反馈列表的 `search/issues` 响应：只保留 `[反馈] <编号>` 标题的 Issue。
  static FeedbackIssueSearchPage parsePublicFeedbackResponse(
    Map<String, Object?> json,
  ) {
    final List<FeedbackIssueStatus> items = <FeedbackIssueStatus>[];
    for (final Map<String, Object?> item in _items(json)) {
      final String? feedbackId = parseFeedbackIdFromTitle(
        _stringOrNull(item['title']),
      );
      if (feedbackId == null) {
        continue;
      }
      items.add(_parseIssueStatus(item, fallbackFeedbackId: feedbackId));
    }
    final Object? rawTotalCount = json['total_count'];
    return FeedbackIssueSearchPage(
      items: List<FeedbackIssueStatus>.unmodifiable(items),
      totalCount: rawTotalCount is int ? rawTotalCount : items.length,
    );
  }

  /// 从 `[反馈] <编号>` 标题解析反馈编号；不匹配返回 null。
  static String? parseFeedbackIdFromTitle(String? title) {
    if (title == null) {
      return null;
    }
    return _publicFeedbackTitlePattern.firstMatch(title)?.group(1);
  }

  /// 由 Issue 正文与评论正文构建处理进展：每条截断 200 字，最多 5 条。
  static List<String> buildProgressNotes({
    String? body,
    Iterable<String> comments = const <String>[],
  }) {
    final List<String> notes = <String>[];
    void addNote(String? raw) {
      if (notes.length >= _maxProgressNotes) {
        return;
      }
      final String text = (raw ?? '').trim();
      if (text.isEmpty) {
        return;
      }
      notes.add(
        text.length > _maxProgressNoteLength
            ? text.substring(0, _maxProgressNoteLength)
            : text,
      );
    }

    addNote(body);
    for (final String comment in comments) {
      addNote(comment);
    }
    return List<String>.unmodifiable(notes);
  }

  static List<Map<String, Object?>> _items(Map<String, Object?> json) {
    final Object? rawItems = json['items'];
    if (rawItems is! List) {
      return const <Map<String, Object?>>[];
    }
    final List<Map<String, Object?>> items = <Map<String, Object?>>[];
    for (final Object? item in rawItems) {
      if (item is Map) {
        items.add(item.cast<String, Object?>());
      }
    }
    return items;
  }

  static FeedbackIssueStatus _parseIssueStatus(
    Map<String, Object?> item, {
    String? fallbackFeedbackId,
  }) {
    final List<String> labels = <String>[];
    final Object? rawLabels = item['labels'];
    if (rawLabels is List) {
      for (final Object? label in rawLabels) {
        if (label is Map) {
          final String? name = _stringOrNull(label['name']);
          if (name != null) {
            labels.add(name.toLowerCase());
          }
        }
      }
    }
    final Object? rawNumber = item['number'];
    final Object? rawUpdatedAt = item['updated_at'];
    final Object? rawCreatedAt = item['created_at'];
    final String? title = _stringOrNull(item['title']);
    final String? body = _stringOrNull(item['body']);
    return FeedbackIssueStatus(
      state: mapIssueState(
        labels: labels,
        issueState: _stringOrNull(item['state']),
        stateReason: _stringOrNull(item['state_reason']),
      ),
      issueNumber: rawNumber is int ? rawNumber : null,
      htmlUrl: _stringOrNull(item['html_url']),
      title: title,
      labels: List<String>.unmodifiable(labels),
      updatedAt: rawUpdatedAt is String
          ? DateTime.tryParse(rawUpdatedAt)
          : null,
      fixVersion: parseFixVersion(body),
      body: _truncateText(body, _maxProgressNoteLength),
      progressNotes: buildProgressNotes(body: body),
      createdAt: rawCreatedAt is String
          ? DateTime.tryParse(rawCreatedAt)
          : null,
      feedbackId: parseFeedbackIdFromTitle(title) ?? fallbackFeedbackId,
    );
  }

  static String? _truncateText(String? text, int maxLength) {
    if (text == null) {
      return null;
    }
    final String trimmed = text.trim();
    if (trimmed.length <= maxLength) {
      return trimmed;
    }
    return trimmed.substring(0, maxLength);
  }

  /// 从 Issue 正文解析 `修复版本：x.y.z` 约定行；未命中返回 null。
  static String? parseFixVersion(String? body) {
    if (body == null || body.isEmpty) {
      return null;
    }
    final RegExpMatch? match = RegExp(
      r'修复版本\s*[:：]\s*([^\s，,。;；]+)',
    ).firstMatch(body);
    final String? value = match?.group(1)?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  /// 标签优先于 Issue 原生 state 的映射规则。
  static FeedbackIssueState mapIssueState({
    required Iterable<String> labels,
    String? issueState,
    String? stateReason,
  }) {
    final Set<String> normalized = <String>{
      for (final String label in labels) _labelSlug(label),
    };
    if (normalized.contains('status:accepted')) {
      return FeedbackIssueState.accepted;
    }
    if (normalized.contains('status:in-progress') ||
        normalized.contains('status:in_progress')) {
      return FeedbackIssueState.inProgress;
    }
    if (normalized.contains('status:fixed')) {
      return FeedbackIssueState.fixed;
    }
    if (normalized.contains('status:wontfix') ||
        normalized.contains('status:wont-fix')) {
      return FeedbackIssueState.closed;
    }
    return switch (issueState?.toLowerCase()) {
      'open' => FeedbackIssueState.accepted,
      'closed' =>
        stateReason?.toLowerCase() == 'completed'
            ? FeedbackIssueState.fixed
            : FeedbackIssueState.closed,
      _ => FeedbackIssueState.unknown,
    };
  }
}

// 双语标签形如「原 slug｜中文」，匹配时只取 ｜ 前的原 slug。
String _labelSlug(String label) {
  final String normalized = label.trim().toLowerCase();
  final int separator = normalized.indexOf('｜');
  return separator < 0 ? normalized : normalized.substring(0, separator);
}

String? _stringOrNull(Object? value) => value is String ? value : null;
