import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/feedback_models.dart';

/// 草稿缓存操作的用户可见错误。
class FeedbackDraftCacheException implements Exception {
  const FeedbackDraftCacheException(this.userMessage);

  final String userMessage;

  @override
  String toString() => userMessage;
}

/// 一次附件缓存操作的结果：持久化元数据与页面可用的附件对象。
class CachedFeedbackAttachment {
  const CachedFeedbackAttachment({
    required this.meta,
    required this.attachment,
  });

  final FeedbackDraftAttachment meta;
  final FeedbackAttachment attachment;
}

/// 反馈草稿的本地存储接口。
abstract class FeedbackDraftStore {
  Future<List<FeedbackDraftRecord>> list();

  Future<FeedbackDraftRecord?> load(String feedbackId);

  Future<FeedbackDraftRecord?> active();

  Future<String?> activeId();

  Future<void> setActive(String feedbackId);

  Future<void> upsert(FeedbackDraftRecord record);

  Future<void> delete(String feedbackId);

  Future<CachedFeedbackAttachment> cacheAttachment(
    String feedbackId,
    FeedbackAttachment source,
  );

  Future<void> removeAttachment(String feedbackId, String cachedFileName);

  Future<Directory> getDraftAttachmentDirectory(String feedbackId);
}

/// 内存实现，供 widget 测试默认注入。
class InMemoryFeedbackDraftStore implements FeedbackDraftStore {
  final Map<String, FeedbackDraftRecord> _records =
      <String, FeedbackDraftRecord>{};
  String? _activeId;

  String? get currentActiveId => _activeId;

  List<FeedbackDraftRecord> get snapshot =>
      List<FeedbackDraftRecord>.unmodifiable(_sorted());

  List<FeedbackDraftRecord> _sorted() {
    final List<FeedbackDraftRecord> records = _records.values.toList(
      growable: false,
    );
    records.sort(
      (FeedbackDraftRecord a, FeedbackDraftRecord b) =>
          b.updatedAt.compareTo(a.updatedAt),
    );
    return records;
  }

  @override
  Future<List<FeedbackDraftRecord>> list() async => _sorted();

  @override
  Future<FeedbackDraftRecord?> load(String feedbackId) async =>
      _records[feedbackId];

  @override
  Future<FeedbackDraftRecord?> active() async {
    final String? id = _activeId;
    return id == null ? null : _records[id];
  }

  @override
  Future<String?> activeId() async => _activeId;

  @override
  Future<void> setActive(String feedbackId) async {
    if (_records.containsKey(feedbackId)) {
      _activeId = feedbackId;
    }
  }

  @override
  Future<void> upsert(FeedbackDraftRecord record) async {
    _records[record.feedbackId] = record;
    _trimToMaxDrafts();
    _activeId = _records.containsKey(record.feedbackId)
        ? record.feedbackId
        : _latestRecordId();
  }

  void _trimToMaxDrafts() {
    if (_records.length <= FileFeedbackDraftStore.maxDrafts) {
      return;
    }
    final List<FeedbackDraftRecord> oldest = _records.values.toList()
      ..sort(
        (FeedbackDraftRecord a, FeedbackDraftRecord b) =>
            a.updatedAt.compareTo(b.updatedAt),
      );
    final int excess = _records.length - FileFeedbackDraftStore.maxDrafts;
    for (final FeedbackDraftRecord record in oldest.take(excess)) {
      _records.remove(record.feedbackId);
    }
  }

  String? _latestRecordId() {
    if (_records.isEmpty) {
      return null;
    }
    FeedbackDraftRecord? latest;
    for (final FeedbackDraftRecord record in _records.values) {
      if (latest == null || record.updatedAt.isAfter(latest.updatedAt)) {
        latest = record;
      }
    }
    return latest?.feedbackId;
  }

  @override
  Future<void> delete(String feedbackId) async {
    _records.remove(feedbackId);
    if (_activeId == feedbackId) {
      _activeId = _latestRecordId();
    }
  }

  @override
  Future<CachedFeedbackAttachment> cacheAttachment(
    String feedbackId,
    FeedbackAttachment source,
  ) async {
    final String extension = _feedbackImageExtension(source);
    if (!kFeedbackImageExtensions.contains(extension)) {
      throw const FeedbackDraftCacheException('仅支持 JPG/PNG 等常见图片格式');
    }
    final File sourceFile = File(source.path);
    final int size = sourceFile.existsSync() ? sourceFile.lengthSync() : 0;
    if (size > FileFeedbackDraftStore.maxAttachmentBytes) {
      throw const FeedbackDraftCacheException('单张图片不能超过 10 MB');
    }
    final DateTime now = DateTime.now().toUtc();
    final FeedbackDraftRecord record =
        _records[feedbackId] ??
        FeedbackDraftRecord(
          feedbackId: feedbackId,
          kind: FeedbackKind.issue,
          description: '',
          createdAt: now,
          updatedAt: now,
        );
    final FeedbackDraftAttachment meta = FeedbackDraftAttachment(
      name: source.name,
      mimeType: source.mimeType,
      cachedFileName: 'mem_${record.attachments.length}_${source.name}',
      sizeBytes: size,
      createdAt: now,
    );
    _records[feedbackId] = record.copyWith(
      attachments: <FeedbackDraftAttachment>[...record.attachments, meta],
    );
    return CachedFeedbackAttachment(meta: meta, attachment: source);
  }

  @override
  Future<void> removeAttachment(
    String feedbackId,
    String cachedFileName,
  ) async {
    final FeedbackDraftRecord? record = _records[feedbackId];
    if (record == null) {
      return;
    }
    final List<FeedbackDraftAttachment> kept = record.attachments
        .where(
          (FeedbackDraftAttachment attachment) =>
              attachment.cachedFileName != cachedFileName,
        )
        .toList(growable: false);
    if (kept.length == record.attachments.length) {
      return;
    }
    _records[feedbackId] = record.copyWith(attachments: kept);
  }

  @override
  Future<Directory> getDraftAttachmentDirectory(String feedbackId) async {
    return Directory(
      '${Directory.systemTemp.path}/feedback_draft_attachments/$feedbackId',
    );
  }
}

class _DraftState {
  _DraftState({required this.activeId, required this.records});

  String? activeId;
  final Map<String, FeedbackDraftRecord> records;
}

/// 以应用支持目录下的 `feedback/drafts.json` 持久化反馈草稿。
class FileFeedbackDraftStore implements FeedbackDraftStore {
  FileFeedbackDraftStore({
    Future<Directory> Function()? directoryProvider,
    DateTime Function()? clock,
  }) : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory,
       _clock = clock ?? DateTime.now;

  static const String relativePath = 'feedback/drafts.json';
  static const String attachmentsRelativePath = 'feedback/draft_attachments';
  static const int maxDrafts = 20;
  static const int maxAttachmentBytes = 10 * 1024 * 1024;
  static const int maxCacheBytes = 50 * 1024 * 1024;
  static const int expiryDays = 30;
  static const String activeDraftIdKey = 'active_feedback_id';

  static final RegExp _feedbackIdPattern = RegExp(r'^[A-Za-z0-9-]{1,64}$');

  final Future<Directory> Function() _directoryProvider;
  final DateTime Function() _clock;

  bool _lastLoadDroppedMissingAttachments = false;
  bool get lastLoadDroppedMissingAttachments =>
      _lastLoadDroppedMissingAttachments;

  Future<void> _writeQueue = Future<void>.value();
  int _cachedFileSequence = 0;

  bool _isValidFeedbackId(String feedbackId) {
    return !feedbackId.contains('..') &&
        _feedbackIdPattern.hasMatch(feedbackId);
  }

  Directory _attachmentDirectory(Directory base, String feedbackId) {
    return Directory('${base.path}/$attachmentsRelativePath/$feedbackId');
  }

  Future<T> _enqueue<T>(Future<T> Function() body) {
    final Completer<T> completer = Completer<T>();
    _writeQueue = _writeQueue.then<void>((void _) async {
      try {
        completer.complete(await body());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  _DraftState _emptyState() {
    return _DraftState(
      activeId: null,
      records: <String, FeedbackDraftRecord>{},
    );
  }

  Future<_DraftState> _readState() async {
    try {
      final Directory directory = await _directoryProvider();
      final File file = File('${directory.path}/$relativePath');
      if (!await file.exists()) {
        return _emptyState();
      }
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        return _emptyState();
      }
      final Map<String, Object?> map = Map<String, Object?>.from(decoded);
      final Map<String, FeedbackDraftRecord> records =
          <String, FeedbackDraftRecord>{};
      final Object? rawDrafts = map['drafts'];
      if (rawDrafts is List) {
        for (final Object? item in rawDrafts) {
          final FeedbackDraftRecord? record = FeedbackDraftRecord.tryFromJson(
            item,
          );
          if (record != null) {
            records[record.feedbackId] = record;
          }
        }
      }
      final Object? rawActiveId = map[activeDraftIdKey];
      return _DraftState(
        activeId: rawActiveId is String ? rawActiveId : null,
        records: records,
      );
    } on FormatException {
      return _emptyState();
    } on FileSystemException {
      return _emptyState();
    } on MissingPluginException {
      return _emptyState();
    }
  }

  Future<void> _writeState(_DraftState state) async {
    final Directory directory = await _directoryProvider();
    final Directory feedbackDirectory = Directory('${directory.path}/feedback');
    await feedbackDirectory.create(recursive: true);
    final List<FeedbackDraftRecord> ordered = state.records.values.toList()
      ..sort(
        (FeedbackDraftRecord a, FeedbackDraftRecord b) =>
            b.updatedAt.compareTo(a.updatedAt),
      );
    final Map<String, Object?> payload = <String, Object?>{
      'schema_version': 1,
      activeDraftIdKey: state.activeId,
      'drafts': <Map<String, Object?>>[
        for (final FeedbackDraftRecord record in ordered) record.toJson(),
      ],
    };
    final String content = const JsonEncoder.withIndent('  ').convert(payload);
    final File file = File('${directory.path}/$relativePath');
    // 独立临时文件名 + rename 重试：避免跨实例并发写共享 .tmp 或 Windows 文件占用冲突。
    final File tempFile = File('${file.path}.${_tempSuffix()}.tmp');
    try {
      await tempFile.writeAsString(content, flush: true);
      for (int attempt = 0; ; attempt++) {
        try {
          await tempFile.rename(file.path);
          return;
        } on FileSystemException {
          if (attempt >= 9) {
            rethrow;
          }
          await Future<void>.delayed(
            Duration(milliseconds: 20 * (attempt + 1)),
          );
        }
      }
    } on Object {
      await _deleteFileQuietly(tempFile);
      rethrow;
    }
  }

  static final math.Random _random = math.Random();
  static int _tempSequence = 0;

  String _tempSuffix() {
    _tempSequence++;
    return '${DateTime.now().microsecondsSinceEpoch}_${_tempSequence}_${_random.nextInt(1 << 32)}';
  }

  String? _latestRecordId(Map<String, FeedbackDraftRecord> records) {
    String? latestId;
    DateTime? latestAt;
    for (final MapEntry<String, FeedbackDraftRecord> entry in records.entries) {
      if (latestAt == null || entry.value.updatedAt.isAfter(latestAt)) {
        latestAt = entry.value.updatedAt;
        latestId = entry.key;
      }
    }
    return latestId;
  }

  Future<void> _deleteDirectoryQuietly(Directory directory) async {
    try {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    } on FileSystemException {
      // 清理失败不阻断元数据更新。
    }
  }

  Future<void> _deleteFileQuietly(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // 清理失败不阻断元数据更新。
    }
  }

  int _directoryTotalBytes(Directory directory) {
    if (!directory.existsSync()) {
      return 0;
    }
    int total = 0;
    try {
      for (final FileSystemEntity entity in directory.listSync(
        recursive: true,
      )) {
        if (entity is File) {
          total += entity.lengthSync();
        }
      }
    } on FileSystemException {
      return total;
    }
    return total;
  }

  Future<bool> _cleanupExpiredAndMissing(_DraftState state) async {
    final Directory directory = await _directoryProvider();
    final DateTime now = _clock().toUtc();
    final DateTime cutoff = now.subtract(const Duration(days: expiryDays));
    bool changed = false;
    _lastLoadDroppedMissingAttachments = false;
    final List<String> expiredIds = <String>[
      for (final MapEntry<String, FeedbackDraftRecord> entry
          in state.records.entries)
        if (entry.value.updatedAt.toUtc().isBefore(cutoff)) entry.key,
    ];
    for (final String id in expiredIds) {
      state.records.remove(id);
      await _deleteDirectoryQuietly(_attachmentDirectory(directory, id));
      changed = true;
    }
    for (final String id in state.records.keys.toList()) {
      final FeedbackDraftRecord record = state.records[id]!;
      final List<FeedbackDraftAttachment> kept = <FeedbackDraftAttachment>[];
      bool dropped = false;
      for (final FeedbackDraftAttachment attachment in record.attachments) {
        final File cachedFile = File(
          '${_attachmentDirectory(directory, id).path}/${attachment.cachedFileName}',
        );
        if (cachedFile.existsSync()) {
          kept.add(attachment);
        } else {
          dropped = true;
        }
      }
      if (dropped) {
        _lastLoadDroppedMissingAttachments = true;
        state.records[id] = record.copyWith(attachments: kept);
        changed = true;
      }
    }
    final String? activeId = state.activeId;
    if (activeId != null && !state.records.containsKey(activeId)) {
      state.activeId = _latestRecordId(state.records);
      changed = true;
    }
    return changed;
  }

  @override
  Future<List<FeedbackDraftRecord>> list() {
    return _enqueue(() async {
      final _DraftState state = await _readState();
      if (await _cleanupExpiredAndMissing(state)) {
        await _writeState(state);
      }
      final List<FeedbackDraftRecord> records = state.records.values.toList(
        growable: false,
      );
      records.sort(
        (FeedbackDraftRecord a, FeedbackDraftRecord b) =>
            b.updatedAt.compareTo(a.updatedAt),
      );
      return records;
    });
  }

  @override
  Future<FeedbackDraftRecord?> load(String feedbackId) {
    return _enqueue(() async {
      final _DraftState state = await _readState();
      if (await _cleanupExpiredAndMissing(state)) {
        await _writeState(state);
      }
      return state.records[feedbackId];
    });
  }

  @override
  Future<FeedbackDraftRecord?> active() {
    return _enqueue(() async {
      final _DraftState state = await _readState();
      if (await _cleanupExpiredAndMissing(state)) {
        await _writeState(state);
      }
      final String? id = state.activeId;
      return id == null ? null : state.records[id];
    });
  }

  @override
  Future<String?> activeId() {
    return _enqueue(() async {
      final _DraftState state = await _readState();
      if (await _cleanupExpiredAndMissing(state)) {
        await _writeState(state);
      }
      return state.activeId;
    });
  }

  @override
  Future<void> setActive(String feedbackId) {
    return _enqueue(() async {
      final _DraftState state = await _readState();
      await _cleanupExpiredAndMissing(state);
      if (state.records.containsKey(feedbackId)) {
        state.activeId = feedbackId;
      }
      await _writeState(state);
    });
  }

  @override
  Future<void> upsert(FeedbackDraftRecord record) {
    return _enqueue(() async {
      final Directory directory = await _directoryProvider();
      final _DraftState state = await _readState();
      await _cleanupExpiredAndMissing(state);
      state.records[record.feedbackId] = record;
      if (state.records.length > maxDrafts) {
        final List<FeedbackDraftRecord> oldest = state.records.values.toList()
          ..sort(
            (FeedbackDraftRecord a, FeedbackDraftRecord b) =>
                a.updatedAt.compareTo(b.updatedAt),
          );
        final int excess = state.records.length - maxDrafts;
        for (final FeedbackDraftRecord victim in oldest.take(excess)) {
          state.records.remove(victim.feedbackId);
          await _deleteDirectoryQuietly(
            _attachmentDirectory(directory, victim.feedbackId),
          );
        }
      }
      state.activeId = state.records.containsKey(record.feedbackId)
          ? record.feedbackId
          : _latestRecordId(state.records);
      await _writeState(state);
    });
  }

  @override
  Future<void> delete(String feedbackId) {
    return _enqueue(() async {
      final Directory directory = await _directoryProvider();
      final _DraftState state = await _readState();
      await _cleanupExpiredAndMissing(state);
      state.records.remove(feedbackId);
      await _deleteDirectoryQuietly(
        _attachmentDirectory(directory, feedbackId),
      );
      if (state.activeId == feedbackId) {
        state.activeId = _latestRecordId(state.records);
      }
      await _writeState(state);
    });
  }

  @override
  Future<CachedFeedbackAttachment> cacheAttachment(
    String feedbackId,
    FeedbackAttachment source,
  ) {
    return _enqueue(() async {
      if (!_isValidFeedbackId(feedbackId)) {
        throw const FeedbackDraftCacheException('仅支持 JPG/PNG 等常见图片格式');
      }
      final String extension = _feedbackImageExtension(source);
      if (!kFeedbackImageExtensions.contains(extension)) {
        throw const FeedbackDraftCacheException('仅支持 JPG/PNG 等常见图片格式');
      }
      final File sourceFile = File(source.path);
      if (!await sourceFile.exists()) {
        throw const FeedbackDraftCacheException('图片缓存失败，请重试');
      }
      final int size = await sourceFile.length();
      if (size > maxAttachmentBytes) {
        throw const FeedbackDraftCacheException('单张图片不能超过 10 MB');
      }
      final Directory directory = await _directoryProvider();
      final _DraftState state = await _readState();
      await _cleanupExpiredAndMissing(state);
      final DateTime now = _clock().toUtc();
      final FeedbackDraftRecord record =
          state.records[feedbackId] ??
          FeedbackDraftRecord(
            feedbackId: feedbackId,
            kind: FeedbackKind.issue,
            description: '',
            createdAt: now,
            updatedAt: now,
          );
      state.records[feedbackId] = record;

      int totalBytes = _directoryTotalBytes(
        Directory('${directory.path}/$attachmentsRelativePath'),
      );
      if (totalBytes + size > maxCacheBytes) {
        while (totalBytes + size > maxCacheBytes) {
          final List<FeedbackDraftRecord> candidates =
              state.records.values
                  .where(
                    (FeedbackDraftRecord candidate) =>
                        candidate.feedbackId != feedbackId &&
                        candidate.attachments.isNotEmpty,
                  )
                  .toList()
                ..sort(
                  (FeedbackDraftRecord a, FeedbackDraftRecord b) =>
                      a.updatedAt.compareTo(b.updatedAt),
                );
          if (candidates.isEmpty) {
            break;
          }
          final FeedbackDraftRecord candidate = candidates.first;
          final FeedbackDraftAttachment victim = candidate.attachments.first;
          await _deleteFileQuietly(
            File(
              '${_attachmentDirectory(directory, candidate.feedbackId).path}/${victim.cachedFileName}',
            ),
          );
          state.records[candidate.feedbackId] = candidate.copyWith(
            attachments: candidate.attachments.sublist(1),
          );
          totalBytes -= victim.sizeBytes;
          if (totalBytes < 0) {
            totalBytes = 0;
          }
        }
        if (totalBytes + size > maxCacheBytes) {
          await _writeState(state);
          throw const FeedbackDraftCacheException(
            '草稿缓存空间不足（上限 50 MB），请减少图片后重试',
          );
        }
      }

      final String cachedFileName =
          '${now.microsecondsSinceEpoch}_${_cachedFileSequence++}.$extension';
      final Directory attachmentDirectory = _attachmentDirectory(
        directory,
        feedbackId,
      );
      await attachmentDirectory.create(recursive: true);
      final File target = File('${attachmentDirectory.path}/$cachedFileName');
      await target.writeAsBytes(await sourceFile.readAsBytes(), flush: true);
      final FeedbackDraftAttachment meta = FeedbackDraftAttachment(
        name: source.name,
        mimeType: source.mimeType,
        cachedFileName: cachedFileName,
        sizeBytes: size,
        createdAt: now,
      );
      state.records[feedbackId] = record.copyWith(
        attachments: <FeedbackDraftAttachment>[...record.attachments, meta],
      );
      await _writeState(state);
      return CachedFeedbackAttachment(
        meta: meta,
        attachment: FeedbackAttachment(
          path: target.path,
          name: source.name,
          mimeType: source.mimeType,
        ),
      );
    });
  }

  @override
  Future<void> removeAttachment(String feedbackId, String cachedFileName) {
    return _enqueue(() async {
      final Directory directory = await _directoryProvider();
      final _DraftState state = await _readState();
      await _cleanupExpiredAndMissing(state);
      final FeedbackDraftRecord? record = state.records[feedbackId];
      if (record == null) {
        return;
      }
      final List<FeedbackDraftAttachment> kept = record.attachments
          .where(
            (FeedbackDraftAttachment attachment) =>
                attachment.cachedFileName != cachedFileName,
          )
          .toList(growable: false);
      if (kept.length == record.attachments.length) {
        return;
      }
      await _deleteFileQuietly(
        File(
          '${_attachmentDirectory(directory, feedbackId).path}/$cachedFileName',
        ),
      );
      state.records[feedbackId] = record.copyWith(attachments: kept);
      await _writeState(state);
    });
  }

  @override
  Future<Directory> getDraftAttachmentDirectory(String feedbackId) async {
    if (!_isValidFeedbackId(feedbackId)) {
      throw const FeedbackDraftCacheException('仅支持 JPG/PNG 等常见图片格式');
    }
    final Directory directory = await _directoryProvider();
    final Directory result = _attachmentDirectory(directory, feedbackId);
    await result.create(recursive: true);
    return result;
  }
}

String _feedbackImageExtension(FeedbackAttachment source) {
  final String name = source.name;
  final int nameDot = name.lastIndexOf('.');
  if (nameDot >= 0 && nameDot < name.length - 1) {
    return name.substring(nameDot + 1).toLowerCase();
  }
  final String path = source.path;
  final int pathDot = path.lastIndexOf('.');
  if (pathDot >= 0 && pathDot < path.length - 1) {
    return path.substring(pathDot + 1).toLowerCase();
  }
  return '';
}
