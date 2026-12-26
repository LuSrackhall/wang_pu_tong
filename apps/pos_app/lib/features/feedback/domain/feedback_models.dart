import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:ledger_core/ledger_core.dart';

/// 诊断包 schema 版本；字段结构变化时递增，便于分诊时识别。
const int feedbackDiagnosticsSchemaVersion = 1;

/// 反馈图片附件允许的扩展名（小写，不含点）。
const List<String> kFeedbackImageExtensions = <String>[
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'bmp',
  'heic',
];

/// 反馈编号使用的 Crockford Base32 字符集（去除易混淆的 I/L/O/U）。
const String _feedbackIdAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

/// 生成 `WPT-FB-YYYYMMDD-XXXXXX` 格式的反馈编号。
String generateFeedbackId({DateTime? now, Random? random}) {
  final DateTime time = now ?? DateTime.now();
  final Random source = random ?? Random.secure();
  final String date =
      '${time.year.toString().padLeft(4, '0')}'
      '${time.month.toString().padLeft(2, '0')}'
      '${time.day.toString().padLeft(2, '0')}';
  final StringBuffer suffix = StringBuffer();
  for (var index = 0; index < 6; index++) {
    suffix.write(
      _feedbackIdAlphabet[source.nextInt(_feedbackIdAlphabet.length)],
    );
  }
  return 'WPT-FB-$date-$suffix';
}

/// store_id/device_id 的脱敏短哈希：SHA-256 前 12 位十六进制。
String? shortIdentifierHash(String? raw) {
  final String? value = raw?.trim();
  if (value == null || value.isEmpty) {
    return null;
  }
  return sha256.convert(utf8.encode(value)).toString().substring(0, 12);
}

/// 反馈类型。
enum FeedbackKind {
  issue('issue', '问题'),
  suggestion('suggestion', '建议'),
  consultation('consultation', '使用咨询'),
  other('other', '其他');

  const FeedbackKind(this.wireName, this.label);

  final String wireName;
  final String label;

  static FeedbackKind? tryParse(String? raw) {
    final String value = raw?.trim() ?? '';
    for (final FeedbackKind kind in values) {
      if (kind.wireName == value) {
        return kind;
      }
    }
    return null;
  }
}

/// 反馈图片附件：只记录本地文件引用，不读取图片内容。
class FeedbackAttachment {
  const FeedbackAttachment({
    required this.path,
    required this.name,
    this.mimeType,
  });

  final String path;
  final String name;
  final String? mimeType;
}

/// 用户填写的反馈草稿。
class FeedbackDraft {
  const FeedbackDraft({
    required this.kind,
    required this.description,
    this.contact,
    this.includeDiagnostics = true,
    this.attachments = const <FeedbackAttachment>[],
  });

  /// 单次反馈最多可附加的图片数量。
  static const int maxAttachments = 3;

  final FeedbackKind kind;
  final String description;
  final String? contact;

  /// 是否随反馈附带自动诊断信息，默认附带。
  final bool includeDiagnostics;

  final List<FeedbackAttachment> attachments;
}

/// 反馈草稿附件的持久化元数据。
class FeedbackDraftAttachment {
  const FeedbackDraftAttachment({
    required this.name,
    required this.cachedFileName,
    required this.sizeBytes,
    required this.createdAt,
    this.mimeType,
  });

  final String name;
  final String? mimeType;
  final String cachedFileName;
  final int sizeBytes;
  final DateTime createdAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'mimeType': mimeType,
    'cachedFileName': cachedFileName,
    'sizeBytes': sizeBytes,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  static FeedbackDraftAttachment? tryFromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    final Map<String, Object?> map = Map<String, Object?>.from(json);
    final Object? name = map['name'];
    final Object? cachedFileName = map['cachedFileName'];
    final Object? sizeBytes = map['sizeBytes'];
    final Object? createdAt = map['createdAt'];
    if (name is! String || name.isEmpty) {
      return null;
    }
    if (cachedFileName is! String || cachedFileName.isEmpty) {
      return null;
    }
    if (sizeBytes is! int) {
      return null;
    }
    final DateTime? parsedCreatedAt = createdAt is String
        ? DateTime.tryParse(createdAt)
        : null;
    if (parsedCreatedAt == null) {
      return null;
    }
    final Object? mimeType = map['mimeType'];
    return FeedbackDraftAttachment(
      name: name,
      mimeType: mimeType is String ? mimeType : null,
      cachedFileName: cachedFileName,
      sizeBytes: sizeBytes,
      createdAt: parsedCreatedAt,
    );
  }
}

/// 持久化的反馈草稿记录。
class FeedbackDraftRecord {
  const FeedbackDraftRecord({
    required this.feedbackId,
    required this.kind,
    required this.description,
    this.contact,
    this.includeDiagnostics = true,
    required this.createdAt,
    required this.updatedAt,
    this.attachments = const <FeedbackDraftAttachment>[],
  });

  final String feedbackId;
  final FeedbackKind kind;
  final String description;
  final String? contact;
  final bool includeDiagnostics;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<FeedbackDraftAttachment> attachments;

  FeedbackDraftRecord copyWith({
    String? feedbackId,
    FeedbackKind? kind,
    String? description,
    String? contact,
    bool? includeDiagnostics,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<FeedbackDraftAttachment>? attachments,
  }) {
    return FeedbackDraftRecord(
      feedbackId: feedbackId ?? this.feedbackId,
      kind: kind ?? this.kind,
      description: description ?? this.description,
      contact: contact ?? this.contact,
      includeDiagnostics: includeDiagnostics ?? this.includeDiagnostics,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      attachments: attachments ?? this.attachments,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schema_version': 1,
    'feedbackId': feedbackId,
    'kind': kind.wireName,
    'description': description,
    'contact': contact,
    'includeDiagnostics': includeDiagnostics,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'attachments': <Map<String, Object?>>[
      for (final FeedbackDraftAttachment attachment in attachments)
        attachment.toJson(),
    ],
  };

  static FeedbackDraftRecord? tryFromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    final Map<String, Object?> map = Map<String, Object?>.from(json);
    final Object? feedbackId = map['feedbackId'];
    final Object? kindRaw = map['kind'];
    final Object? description = map['description'];
    final Object? createdAt = map['createdAt'];
    final Object? updatedAt = map['updatedAt'];
    if (feedbackId is! String || feedbackId.trim().isEmpty) {
      return null;
    }
    final FeedbackKind? kind = kindRaw is String
        ? FeedbackKind.tryParse(kindRaw)
        : null;
    if (kind == null) {
      return null;
    }
    if (description is! String) {
      return null;
    }
    final DateTime? parsedCreatedAt = createdAt is String
        ? DateTime.tryParse(createdAt)
        : null;
    final DateTime? parsedUpdatedAt = updatedAt is String
        ? DateTime.tryParse(updatedAt)
        : null;
    if (parsedCreatedAt == null || parsedUpdatedAt == null) {
      return null;
    }
    final Object? rawAttachments = map['attachments'];
    final List<FeedbackDraftAttachment> attachments =
        <FeedbackDraftAttachment>[];
    if (rawAttachments is List) {
      for (final Object? item in rawAttachments) {
        final FeedbackDraftAttachment? attachment =
            FeedbackDraftAttachment.tryFromJson(item);
        if (attachment != null) {
          attachments.add(attachment);
        }
      }
    }
    final Object? rawContact = map['contact'];
    final Object? rawIncludeDiagnostics = map['includeDiagnostics'];
    return FeedbackDraftRecord(
      feedbackId: feedbackId,
      kind: kind,
      description: description,
      contact: rawContact is String ? rawContact : null,
      includeDiagnostics: rawIncludeDiagnostics is bool
          ? rawIncludeDiagnostics
          : true,
      createdAt: parsedCreatedAt,
      updatedAt: parsedUpdatedAt,
      attachments: List<FeedbackDraftAttachment>.unmodifiable(attachments),
    );
  }

  FeedbackDraft toFeedbackDraft(List<FeedbackAttachment> resolvedAttachments) {
    final String trimmedContact = (contact ?? '').trim();
    return FeedbackDraft(
      kind: kind,
      description: description.trim(),
      contact: trimmedContact.isEmpty ? null : trimmedContact,
      includeDiagnostics: includeDiagnostics,
      attachments: List<FeedbackAttachment>.unmodifiable(
        resolvedAttachments.take(FeedbackDraft.maxAttachments),
      ),
    );
  }
}

/// 同步子系统摘要。
class FeedbackSyncSummary {
  const FeedbackSyncSummary({
    required this.lastSuccessfulSyncAt,
    required this.consecutiveFailureCount,
    required this.missingEventCount,
  });

  final DateTime? lastSuccessfulSyncAt;
  final int consecutiveFailureCount;
  final int missingEventCount;
}

/// 账本子系统摘要。
class FeedbackLedgerStats {
  const FeedbackLedgerStats({
    required this.eventCount,
    required this.lastEventAt,
  });

  final int eventCount;
  final DateTime? lastEventAt;
}

/// 反馈诊断信息：只包含白名单字段，不读取销售、商品与顾客数据。
class FeedbackDiagnostics {
  const FeedbackDiagnostics({
    required this.generatedAt,
    required this.appVersion,
    required this.buildCommit,
    required this.buildTimestamp,
    required this.platform,
    required this.osVersion,
    required this.processorCount,
    required this.deviceModel,
    required this.storeIdHash,
    required this.deviceIdHash,
    required this.topology,
    required this.role,
    required this.pairedDeviceCount,
    required this.lastSuccessfulSyncAt,
    required this.syncFailureCount,
    required this.syncGapEventCount,
    required this.eventCount,
    required this.lastEventAt,
    required this.recentLogs,
  });

  /// 日志最多保留的条数。
  static const int maxLogEntries = 100;

  /// 单条堆栈最多保留的字符数。
  static const int maxStackTraceLength = 4096;

  final DateTime generatedAt;
  final String appVersion;
  final String? buildCommit;
  final String? buildTimestamp;
  final String platform;
  final String osVersion;
  final int? processorCount;
  final String? deviceModel;

  /// 店铺 ID 的 SHA-256 前 12 位；不保存原始 ID。
  final String? storeIdHash;

  /// 设备 ID 的 SHA-256 前 12 位；不保存原始 ID。
  final String? deviceIdHash;

  final StoreTopology? topology;
  final StoreRole? role;
  final int? pairedDeviceCount;
  final DateTime? lastSuccessfulSyncAt;
  final int? syncFailureCount;
  final int? syncGapEventCount;
  final int? eventCount;
  final DateTime? lastEventAt;
  final List<String> recentLogs;

  String get topologyLabel {
    return switch (topology) {
      StoreTopology.standalone => '单机档',
      StoreTopology.peer => '同店多机档',
      StoreTopology.hub => '主收银机档',
      StoreTopology.cloudRelay => '云中继档（预留）',
      null => '未知',
    };
  }

  String get roleLabel {
    return switch (role) {
      StoreRole.terminal => '收银机',
      StoreRole.storeHost => '主收银机',
      null => '未知',
    };
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schema_version': feedbackDiagnosticsSchemaVersion,
    'generated_at': generatedAt.toUtc().toIso8601String(),
    'app_version': appVersion,
    'build_commit': buildCommit,
    'build_timestamp': buildTimestamp,
    'platform': platform,
    'os_version': osVersion,
    'processor_count': processorCount,
    'device_model': deviceModel,
    'store_id_hash': storeIdHash,
    'device_id_hash': deviceIdHash,
    'topology': topology?.wireName,
    'role': role?.wireName,
    'paired_device_count': pairedDeviceCount,
    'last_successful_sync_at': lastSuccessfulSyncAt?.toUtc().toIso8601String(),
    'sync_failure_count': syncFailureCount,
    'sync_gap_event_count': syncGapEventCount,
    'event_count': eventCount,
    'last_event_at': lastEventAt?.toUtc().toIso8601String(),
    'recent_logs': recentLogs,
  };

  /// Markdown 表格行，顺序固定便于人工分诊。
  List<MapEntry<String, String>> get markdownRows => <MapEntry<String, String>>[
    MapEntry<String, String>('生成时间', _formatTime(generatedAt)),
    MapEntry<String, String>('应用版本', appVersion),
    MapEntry<String, String>('构建提交', buildCommit ?? '未知'),
    MapEntry<String, String>('构建时间', _formatBuildTimestamp(buildTimestamp)),
    MapEntry<String, String>('平台', platform),
    MapEntry<String, String>('系统版本', osVersion),
    MapEntry<String, String>('处理器数量', processorCount?.toString() ?? '未知'),
    MapEntry<String, String>('设备型号', deviceModel ?? '未知'),
    MapEntry<String, String>('店铺 ID（哈希）', storeIdHash ?? '未知'),
    MapEntry<String, String>('设备 ID（哈希）', deviceIdHash ?? '未知'),
    MapEntry<String, String>('店铺拓扑', topologyLabel),
    MapEntry<String, String>('设备角色', roleLabel),
    MapEntry<String, String>('已配对设备数', pairedDeviceCount?.toString() ?? '未知'),
    MapEntry<String, String>(
      '最近成功同步时间',
      _formatTime(lastSuccessfulSyncAt, unknown: '未知'),
    ),
    MapEntry<String, String>('连续同步失败次数', syncFailureCount?.toString() ?? '未知'),
    MapEntry<String, String>('同步缺口事件数', syncGapEventCount?.toString() ?? '未知'),
    MapEntry<String, String>('店铺数据事件总数', eventCount?.toString() ?? '未知'),
    MapEntry<String, String>('最后事件时间', _formatTime(lastEventAt, unknown: '未知')),
  ];
}

/// 一次反馈提交的完整内容：用户草稿与可选诊断信息。
class FeedbackPackage {
  FeedbackPackage({
    required this.draft,
    this.diagnostics,
    String? feedbackId,
    DateTime? createdAt,
  }) : feedbackId = feedbackId ?? generateFeedbackId(),
       createdAt = (createdAt ?? DateTime.now()).toUtc();

  final FeedbackDraft draft;
  final FeedbackDiagnostics? diagnostics;

  /// 反馈全链路追溯锚点；格式见 [generateFeedbackId]。
  final String feedbackId;

  /// 反馈创建时间，写入 Markdown frontmatter 供机器读取。
  final DateTime createdAt;

  /// 生成可直接粘贴进 GitHub Issue 的 Markdown 反馈包。
  String toMarkdown() => _renderMarkdown(includeContact: true);

  /// 生成公开 Issue 使用的 Markdown，自动去除联系方式。
  String toIssueMarkdown() => _renderMarkdown(includeContact: false);

  String _renderMarkdown({required bool includeContact}) {
    final FeedbackDiagnostics? diagnostics = this.diagnostics;
    final StringBuffer buffer = StringBuffer()
      ..writeln('---')
      ..writeln('feedback_id: $feedbackId')
      ..writeln('feedback_kind: ${draft.kind.wireName}')
      ..writeln('created_at: ${createdAt.toUtc().toIso8601String()}')
      ..writeln('app_version: ${diagnostics?.appVersion ?? 'unknown'}')
      ..writeln('platform: ${diagnostics?.platform ?? 'unknown'}')
      ..writeln('---')
      ..writeln()
      ..writeln('# 旺铺通意见反馈')
      ..writeln()
      ..writeln('## 反馈内容')
      ..writeln()
      ..writeln('- 反馈编号：$feedbackId')
      ..writeln('- 类型：${draft.kind.label}')
      ..writeln('- 描述：${_tableCell(draft.description)}');
    final String? contact = draft.contact?.trim();
    if (includeContact && contact != null && contact.isNotEmpty) {
      buffer.writeln('- 联系方式：${_tableCell(contact)}');
    }

    buffer
      ..writeln()
      ..writeln('## 图片附件')
      ..writeln();
    if (draft.attachments.isEmpty) {
      buffer.writeln('（无附件）');
    } else {
      for (var index = 0; index < draft.attachments.length; index++) {
        final FeedbackAttachment attachment = draft.attachments[index];
        buffer.writeln('- 图片 ${index + 1}：${_tableCell(attachment.name)}');
      }
    }

    buffer
      ..writeln()
      ..writeln('## 诊断信息')
      ..writeln();
    if (diagnostics == null) {
      buffer.writeln('未包含诊断信息。');
      return buffer.toString();
    }
    buffer
      ..writeln('| 字段 | 值 |')
      ..writeln('| --- | --- |');
    for (final MapEntry<String, String> row in diagnostics.markdownRows) {
      buffer.writeln('| ${row.key} | ${_tableCell(row.value)} |');
    }

    buffer
      ..writeln()
      ..writeln('## 最近日志（最多 ${FeedbackDiagnostics.maxLogEntries} 条）')
      ..writeln();
    if (diagnostics.recentLogs.isEmpty) {
      buffer.writeln('（无日志）');
    } else {
      for (final String log in diagnostics.recentLogs) {
        buffer
          ..writeln('```')
          ..writeln(log)
          ..writeln('```');
      }
    }
    return buffer.toString();
  }
}

String _formatTime(DateTime? time, {String unknown = '未知'}) {
  return time == null ? unknown : time.toUtc().toIso8601String();
}

String _formatBuildTimestamp(String? raw) {
  final String? value = raw?.trim();
  if (value == null || value.isEmpty) {
    return '未知';
  }
  final int? seconds = int.tryParse(value);
  if (seconds == null) {
    return value;
  }
  return DateTime.fromMillisecondsSinceEpoch(
    seconds * 1000,
    isUtc: true,
  ).toIso8601String();
}

String _tableCell(String value) {
  return value.replaceAll('|', '\\|').replaceAll('\n', ' ');
}
