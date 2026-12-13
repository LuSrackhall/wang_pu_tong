import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../domain/feedback_models.dart';

/// 反馈导出服务 Provider；测试中可注入内存实现。
final feedbackExportServiceProvider = Provider<FeedbackExportService>(
  (Ref ref) => const SystemFeedbackExportService(),
);

/// 系统分享结果；`unavailable` 时调用方回退到剪贴板。
enum FeedbackShareResult { shared, unavailable }

/// 反馈导出能力抽象：选择图片、复制、系统分享与导出反馈包。
abstract class FeedbackExportService {
  /// 当前平台是否支持保存反馈包到用户指定位置。
  bool get canSavePackage;

  Future<void> copyText(String text);

  Future<FeedbackShareResult> shareText(
    String text, {
    String? subject,
    List<FeedbackAttachment> attachments = const <FeedbackAttachment>[],
  });

  /// 保存 Markdown 反馈包，并在同一目录写入附件副本；用户取消时返回 null。
  Future<String?> savePackage(
    String suggestedName,
    String content, {
    List<FeedbackAttachment> attachments = const <FeedbackAttachment>[],
  });

  /// 从相册/文件选择器选择图片；不支持或取消时返回空列表。
  Future<List<FeedbackAttachment>> pickImages({
    int maxCount = FeedbackDraft.maxAttachments,
  });
}

/// 基于剪贴板、share_plus 与 file_selector 的生产实现。
class SystemFeedbackExportService implements FeedbackExportService {
  const SystemFeedbackExportService();

  static const XTypeGroup _imageTypeGroup = XTypeGroup(
    label: '图片',
    extensions: <String>['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic'],
  );

  @override
  bool get canSavePackage =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  @override
  Future<void> copyText(String text) {
    return Clipboard.setData(ClipboardData(text: text));
  }

  @override
  Future<FeedbackShareResult> shareText(
    String text, {
    String? subject,
    List<FeedbackAttachment> attachments = const <FeedbackAttachment>[],
  }) async {
    try {
      final List<XFile> files = <XFile>[
        for (final FeedbackAttachment attachment in attachments)
          XFile(
            attachment.path,
            name: attachment.name,
            mimeType: attachment.mimeType,
          ),
      ];
      final ShareResult result = await SharePlus.instance.share(
        ShareParams(
          text: text,
          subject: subject,
          files: files.isEmpty ? null : files,
        ),
      );
      return result.status == ShareResultStatus.unavailable
          ? FeedbackShareResult.unavailable
          : FeedbackShareResult.shared;
    } on Object {
      return FeedbackShareResult.unavailable;
    }
  }

  @override
  Future<String?> savePackage(
    String suggestedName,
    String content, {
    List<FeedbackAttachment> attachments = const <FeedbackAttachment>[],
  }) async {
    final FileSaveLocation? location = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: <XTypeGroup>[
        const XTypeGroup(label: 'Markdown', extensions: <String>['md']),
      ],
    );
    if (location == null) {
      return null;
    }
    final XFile file = XFile.fromData(
      utf8.encode(content),
      name: suggestedName,
      mimeType: 'text/markdown',
    );
    await file.saveTo(location.path);

    if (attachments.isNotEmpty) {
      final Directory directory = File(location.path).parent;
      final Set<String> usedNames = <String>{
        for (final FileSystemEntity entity in directory.listSync())
          if (entity is File) entity.uri.pathSegments.last,
      };
      for (final FeedbackAttachment attachment in attachments) {
        final File source = File(attachment.path);
        if (!await source.exists()) {
          continue;
        }
        final String targetName = _dedupeFileName(attachment.name, usedNames);
        await source.copy(
          '${directory.path}${Platform.pathSeparator}$targetName',
        );
      }
    }
    return location.path;
  }

  @override
  Future<List<FeedbackAttachment>> pickImages({
    int maxCount = FeedbackDraft.maxAttachments,
  }) async {
    final List<XFile> files = await openFiles(
      acceptedTypeGroups: <XTypeGroup>[_imageTypeGroup],
    );
    return <FeedbackAttachment>[
      for (final XFile file in files.take(maxCount))
        FeedbackAttachment(
          path: file.path,
          name: file.name,
          mimeType: file.mimeType,
        ),
    ];
  }
}

String _dedupeFileName(String rawName, Set<String> usedNames) {
  final String trimmed = rawName.trim();
  final String baseName = trimmed.isEmpty
      ? 'attachment'
      : trimmed.split(RegExp(r'[/\\]')).last;
  if (usedNames.add(baseName)) {
    return baseName;
  }
  final int dot = baseName.lastIndexOf('.');
  final String stem = dot > 0 ? baseName.substring(0, dot) : baseName;
  final String extension = dot > 0 ? baseName.substring(dot) : '';
  var index = 2;
  while (true) {
    final String candidate = '$stem-$index$extension';
    if (usedNames.add(candidate)) {
      return candidate;
    }
    index += 1;
  }
}

/// 反馈 Markdown 的默认文件名，例如 wanputong-feedback-2026-12-13T04-00-00-000Z.md。
String feedbackMarkdownFileName(DateTime time) {
  final String stamp = time.toUtc().toIso8601String().replaceAll(
    RegExp('[:.]'),
    '-',
  );
  return 'wanputong-feedback-$stamp.md';
}
