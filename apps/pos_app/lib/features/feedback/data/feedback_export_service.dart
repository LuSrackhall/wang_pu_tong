import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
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

/// 反馈导出能力抽象：选择图片、复制、系统分享 ZIP 反馈包与导出 ZIP 反馈包。
abstract class FeedbackExportService {
  /// 当前平台是否支持保存反馈包到用户指定位置。
  bool get canSavePackage;

  /// 仅复制文字；图片无法进入剪贴板。
  Future<void> copyText(String text);

  /// 生成 ZIP 反馈包（feedback.md + attachments）并作为单一文件分享。
  Future<FeedbackShareResult> sharePackage(
    String suggestedName,
    String content, {
    String? subject,
    String? shareText,
    List<FeedbackAttachment> attachments = const <FeedbackAttachment>[],
  });

  /// 保存 ZIP 反馈包；用户取消时返回 null。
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
  Future<FeedbackShareResult> sharePackage(
    String suggestedName,
    String content, {
    String? subject,
    String? shareText,
    List<FeedbackAttachment> attachments = const <FeedbackAttachment>[],
  }) async {
    final Uint8List bytes = await buildFeedbackZipBytes(
      markdown: content,
      attachments: attachments,
    );
    try {
      final Directory tempDirectory = await Directory.systemTemp.createTemp(
        'wanputong-feedback-',
      );
      final File zipFile = File(
        '${tempDirectory.path}${Platform.pathSeparator}$suggestedName',
      );
      await zipFile.writeAsBytes(bytes, flush: true);
      final ShareResult result = await SharePlus.instance.share(
        ShareParams(
          text: shareText ?? '旺铺通意见反馈包，详情见 ZIP 内 feedback.md',
          subject: subject,
          files: <XFile>[
            XFile(
              zipFile.path,
              name: suggestedName,
              mimeType: 'application/zip',
            ),
          ],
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
        const XTypeGroup(label: 'ZIP 反馈包', extensions: <String>['zip']),
      ],
    );
    if (location == null) {
      return null;
    }
    final Uint8List bytes = await buildFeedbackZipBytes(
      markdown: content,
      attachments: attachments,
    );
    final XFile file = XFile.fromData(
      bytes,
      name: suggestedName,
      mimeType: 'application/zip',
    );
    await file.saveTo(location.path);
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

/// 构建 ZIP 反馈包：`feedback.md` 位于根目录，图片位于 `attachments/`。
Future<Uint8List> buildFeedbackZipBytes({
  required String markdown,
  required List<FeedbackAttachment> attachments,
}) async {
  final Archive archive = Archive();
  final List<int> markdownBytes = utf8.encode(markdown);
  archive.addFile(
    ArchiveFile('feedback.md', markdownBytes.length, markdownBytes),
  );
  for (var index = 0; index < attachments.length; index++) {
    final FeedbackAttachment attachment = attachments[index];
    final File source = File(attachment.path);
    if (!await source.exists()) {
      throw FileSystemException('图片文件不存在', attachment.path);
    }
    final List<int> bytes = await source.readAsBytes();
    final String entryName =
        'attachments/${index + 1}-${_safeZipEntryName(attachment.name)}';
    archive.addFile(ArchiveFile(entryName, bytes.length, bytes));
  }
  final List<int>? encoded = ZipEncoder().encode(archive);
  return Uint8List.fromList(encoded ?? const <int>[]);
}

String _safeZipEntryName(String rawName) {
  final String baseName = rawName
      .trim()
      .split(RegExp(r'[/\\]'))
      .lastWhere((String segment) => segment.isNotEmpty, orElse: () => 'image');
  final String withoutTraversal = baseName == '.' || baseName == '..'
      ? 'image'
      : baseName;
  return withoutTraversal.isEmpty ? 'image' : withoutTraversal;
}

/// ZIP 反馈包的默认文件名，例如 wanputong-feedback-2026-12-13T04-00-00-000Z.zip。
String feedbackZipFileName(DateTime time) {
  final String stamp = time.toUtc().toIso8601String().replaceAll(
    RegExp('[:.]'),
    '-',
  );
  return 'wanputong-feedback-$stamp.zip';
}
