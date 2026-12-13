import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

/// 反馈导出服务 Provider；测试中可注入内存实现。
final feedbackExportServiceProvider = Provider<FeedbackExportService>(
  (Ref ref) => const SystemFeedbackExportService(),
);

/// 系统分享结果；`unavailable` 时调用方回退到剪贴板。
enum FeedbackShareResult { shared, unavailable }

/// 反馈导出能力抽象：复制、系统分享与保存 Markdown。
abstract class FeedbackExportService {
  Future<void> copyText(String text);

  Future<FeedbackShareResult> shareText(String text, {String? subject});

  /// 保存 Markdown 并返回最终路径；用户取消时返回 null。
  Future<String?> saveMarkdown(String suggestedName, String content);
}

/// 基于剪贴板、share_plus 与 file_selector 的生产实现。
class SystemFeedbackExportService implements FeedbackExportService {
  const SystemFeedbackExportService();

  @override
  Future<void> copyText(String text) {
    return Clipboard.setData(ClipboardData(text: text));
  }

  @override
  Future<FeedbackShareResult> shareText(String text, {String? subject}) async {
    try {
      final ShareResult result = await SharePlus.instance.share(
        ShareParams(text: text, subject: subject),
      );
      return result.status == ShareResultStatus.unavailable
          ? FeedbackShareResult.unavailable
          : FeedbackShareResult.shared;
    } on Object {
      return FeedbackShareResult.unavailable;
    }
  }

  @override
  Future<String?> saveMarkdown(String suggestedName, String content) async {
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
    return location.path;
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
