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

/// 反馈状态查询源接口，便于测试注入固定数据。
abstract class FeedbackStatusSource {
  Future<FeedbackIssueStatus> lookup(String feedbackId);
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

  Future<FeedbackIssueStatus> _lookup(String feedbackId) async {
    final String root = apiRoot.replaceFirst(RegExp(r'/+$'), '');
    final Uri uri = Uri.parse('$root/search/issues').replace(
      queryParameters: <String, String>{
        'q': '"$feedbackId" repo:$repository',
        'per_page': '5',
      },
    );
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
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw const FeedbackStatusException('GitHub 状态响应不是有效 JSON');
    }
    if (decoded is! Map) {
      throw const FeedbackStatusException('GitHub 状态响应格式不正确');
    }
    return parseSearchResponse(
      decoded.cast<String, Object?>(),
      feedbackId: feedbackId,
    );
  }

  /// 解析 GitHub `search/issues` 响应；`items` 为空表示未录入。
  static FeedbackIssueStatus parseSearchResponse(
    Map<String, Object?> json, {
    required String feedbackId,
  }) {
    final Object? rawItems = json['items'];
    if (rawItems is! List || rawItems.isEmpty) {
      return FeedbackIssueStatus.notFound();
    }
    final List<Map<String, Object?>> items = <Map<String, Object?>>[];
    for (final Object? item in rawItems) {
      if (item is Map) {
        items.add(item.cast<String, Object?>());
      }
    }
    if (items.isEmpty) {
      return FeedbackIssueStatus.notFound();
    }
    Map<String, Object?>? selected;
    for (final Map<String, Object?> item in items) {
      final String title = _stringOrNull(item['title']) ?? '';
      final String body = _stringOrNull(item['body']) ?? '';
      if (title.contains(feedbackId) || body.contains(feedbackId)) {
        selected = item;
        break;
      }
    }
    if (selected == null) {
      return FeedbackIssueStatus.notFound();
    }

    final List<String> labels = <String>[];
    final Object? rawLabels = selected['labels'];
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
    final Object? rawNumber = selected['number'];
    final Object? rawUpdatedAt = selected['updated_at'];
    return FeedbackIssueStatus(
      state: mapIssueState(
        labels: labels,
        issueState: _stringOrNull(selected['state']),
        stateReason: _stringOrNull(selected['state_reason']),
      ),
      issueNumber: rawNumber is int ? rawNumber : null,
      htmlUrl: _stringOrNull(selected['html_url']),
      title: _stringOrNull(selected['title']),
      labels: List<String>.unmodifiable(labels),
      updatedAt: rawUpdatedAt is String
          ? DateTime.tryParse(rawUpdatedAt)
          : null,
      fixVersion: parseFixVersion(_stringOrNull(selected['body'])),
    );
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
