import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../domain/feedback_models.dart';
import '../domain/feedback_status.dart';

/// 「我的反馈」中的一条本地记录。
class FeedbackHistoryEntry {
  const FeedbackHistoryEntry({
    required this.feedbackId,
    required this.kind,
    required this.description,
    required this.createdAt,
    this.contact,
    this.issueNumber,
    this.issueUrl,
    this.status = FeedbackIssueState.unknown,
    this.lastCheckedAt,
    this.issueUpdatedAt,
    this.fixVersion,
  });

  factory FeedbackHistoryEntry.fromPackage(FeedbackPackage package) {
    return FeedbackHistoryEntry(
      feedbackId: package.feedbackId,
      kind: package.draft.kind,
      description: package.draft.description,
      contact: package.draft.contact,
      createdAt: package.createdAt,
    );
  }

  final String feedbackId;
  final FeedbackKind kind;
  final String description;
  final String? contact;
  final DateTime createdAt;
  final int? issueNumber;
  final String? issueUrl;
  final FeedbackIssueState status;
  final DateTime? lastCheckedAt;

  /// 对应 Issue 在 GitHub 上的最后更新时间；未录入或未知时为 null。
  final DateTime? issueUpdatedAt;

  /// 对应 Issue 正文回写的修复版本；未回写时为 null。
  final String? fixVersion;

  /// 列表展示用的单行摘要，最长 80 个字符。
  String get summary {
    final String normalized = description
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (normalized.length <= 80) {
      return normalized;
    }
    return '${normalized.substring(0, 80)}…';
  }

  FeedbackHistoryEntry copyWith({
    int? issueNumber,
    String? issueUrl,
    FeedbackIssueState? status,
    DateTime? lastCheckedAt,
    DateTime? issueUpdatedAt,
    String? fixVersion,
  }) {
    return FeedbackHistoryEntry(
      feedbackId: feedbackId,
      kind: kind,
      description: description,
      contact: contact,
      createdAt: createdAt,
      issueNumber: issueNumber ?? this.issueNumber,
      issueUrl: issueUrl ?? this.issueUrl,
      status: status ?? this.status,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      issueUpdatedAt: issueUpdatedAt ?? this.issueUpdatedAt,
      fixVersion: fixVersion ?? this.fixVersion,
    );
  }

  /// 用最新查询结果替换状态快照；未录入时清空 Issue 编号与链接。
  FeedbackHistoryEntry applyStatus(
    FeedbackIssueStatus status, {
    required DateTime checkedAt,
  }) {
    return FeedbackHistoryEntry(
      feedbackId: feedbackId,
      kind: kind,
      description: description,
      contact: contact,
      createdAt: createdAt,
      issueNumber: status.issueNumber,
      issueUrl: status.htmlUrl,
      status: status.state,
      lastCheckedAt: checkedAt,
      issueUpdatedAt: status.updatedAt,
      fixVersion: status.fixVersion,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'feedback_id': feedbackId,
    'kind': kind.wireName,
    'description': description,
    'contact': contact,
    'created_at': createdAt.toUtc().toIso8601String(),
    'issue_number': issueNumber,
    'issue_url': issueUrl,
    'status': status.wireName,
    'last_checked_at': lastCheckedAt?.toUtc().toIso8601String(),
    'issue_updated_at': issueUpdatedAt?.toUtc().toIso8601String(),
    'fix_version': fixVersion,
  };

  /// 解析单条记录；关键字段缺失或非法时返回 null。
  static FeedbackHistoryEntry? tryFromJson(Map<String, Object?> json) {
    final Object? rawFeedbackId = json['feedback_id'];
    final Object? rawDescription = json['description'];
    final Object? rawCreatedAt = json['created_at'];
    if (rawFeedbackId is! String || rawFeedbackId.trim().isEmpty) {
      return null;
    }
    if (rawDescription is! String || rawCreatedAt is! String) {
      return null;
    }
    final DateTime? createdAt = DateTime.tryParse(rawCreatedAt);
    if (createdAt == null) {
      return null;
    }
    final Object? rawIssueNumber = json['issue_number'];
    final Object? rawIssueUrl = json['issue_url'];
    final Object? rawLastCheckedAt = json['last_checked_at'];
    final Object? rawIssueUpdatedAt = json['issue_updated_at'];
    final Object? rawFixVersion = json['fix_version'];
    final Object? rawKind = json['kind'];
    final Object? rawStatus = json['status'];
    final Object? rawContact = json['contact'];
    return FeedbackHistoryEntry(
      feedbackId: rawFeedbackId,
      kind:
          FeedbackKind.tryParse(rawKind is String ? rawKind : null) ??
          FeedbackKind.other,
      description: rawDescription,
      contact: rawContact is String ? rawContact : null,
      createdAt: createdAt,
      issueNumber: rawIssueNumber is int ? rawIssueNumber : null,
      issueUrl: rawIssueUrl is String ? rawIssueUrl : null,
      status:
          FeedbackIssueState.tryParse(rawStatus is String ? rawStatus : null) ??
          FeedbackIssueState.unknown,
      lastCheckedAt: rawLastCheckedAt is String
          ? DateTime.tryParse(rawLastCheckedAt)
          : null,
      issueUpdatedAt: rawIssueUpdatedAt is String
          ? DateTime.tryParse(rawIssueUpdatedAt)
          : null,
      fixVersion: rawFixVersion is String && rawFixVersion.trim().isNotEmpty
          ? rawFixVersion.trim()
          : null,
    );
  }
}

/// 「我的反馈」本地存储接口，便于测试注入内存实现。
abstract class FeedbackHistoryStore {
  /// 按创建时间倒序返回记录，最多 [FileFeedbackHistoryStore.maxEntries] 条。
  Future<List<FeedbackHistoryEntry>> load();

  /// 按反馈编号 upsert；超过上限时丢弃最旧记录。
  Future<void> upsert(FeedbackHistoryEntry entry);
}

/// 以应用支持目录下的 JSON 文件持久化「我的反馈」记录。
class FileFeedbackHistoryStore implements FeedbackHistoryStore {
  FileFeedbackHistoryStore({
    Future<Directory> Function()? directoryProvider,
    this.maxEntries = 100,
  }) : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  /// 相对应用支持目录的存储路径。
  static const String relativePath = 'feedback/history.json';

  /// 默认最多保留的记录数。
  static const int defaultMaxEntries = 100;

  final Future<Directory> Function() _directoryProvider;
  final int maxEntries;

  Future<File> _file() async {
    final Directory directory = await _directoryProvider();
    final File file = File('${directory.path}/$relativePath');
    await file.parent.create(recursive: true);
    return file;
  }

  @override
  Future<List<FeedbackHistoryEntry>> load() async {
    final File file = await _file();
    if (!await file.exists()) {
      return const <FeedbackHistoryEntry>[];
    }
    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) {
        return const <FeedbackHistoryEntry>[];
      }
      final List<FeedbackHistoryEntry> entries = <FeedbackHistoryEntry>[];
      for (final Object? item in decoded) {
        if (item is! Map) {
          continue;
        }
        final FeedbackHistoryEntry? entry = FeedbackHistoryEntry.tryFromJson(
          item.cast<String, Object?>(),
        );
        if (entry != null) {
          entries.add(entry);
        }
      }
      entries.sort(
        (FeedbackHistoryEntry a, FeedbackHistoryEntry b) =>
            b.createdAt.compareTo(a.createdAt),
      );
      return entries.take(maxEntries).toList(growable: false);
    } on FormatException {
      return const <FeedbackHistoryEntry>[];
    } on FileSystemException {
      return const <FeedbackHistoryEntry>[];
    }
  }

  @override
  Future<void> upsert(FeedbackHistoryEntry entry) async {
    final List<FeedbackHistoryEntry> entries = (await load()).toList();
    entries.removeWhere(
      (FeedbackHistoryEntry existing) =>
          existing.feedbackId == entry.feedbackId,
    );
    entries.add(entry);
    entries.sort(
      (FeedbackHistoryEntry a, FeedbackHistoryEntry b) =>
          b.createdAt.compareTo(a.createdAt),
    );
    final List<FeedbackHistoryEntry> kept = entries
        .take(maxEntries)
        .toList(growable: false);
    final File file = await _file();
    final String content = const JsonEncoder.withIndent('  ').convert(
      <Map<String, Object?>>[
        for (final FeedbackHistoryEntry item in kept) item.toJson(),
      ],
    );
    await file.writeAsString(content, flush: true);
  }
}
