import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../domain/feedback_models.dart';

/// 构建期注入的中继配置；未注入时为空字符串，视为未配置。
abstract final class FeedbackRelayConfig {
  /// 中继根地址，如 `https://feedback.example.workers.dev`。
  static const String endpoint = String.fromEnvironment(
    'GC_FEEDBACK_RELAY_URL',
  );

  /// 调用中继的低权限令牌；服务端 GitHub 凭据不进入 App。
  static const String token = String.fromEnvironment('GC_FEEDBACK_RELAY_TOKEN');
}

/// 在线提交结果：中继创建的 Issue 编号与链接。
class FeedbackRelayResult {
  const FeedbackRelayResult({
    required this.issueNumber,
    required this.issueUrl,
  });

  final int issueNumber;
  final String issueUrl;
}

/// 在线提交异常；[message] 可直接展示给用户。
class FeedbackRelayException implements Exception {
  const FeedbackRelayException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// 在线提交接口，便于测试注入固定结果。
abstract class FeedbackRelayClient {
  /// 未配置端点时为 false，反馈页据此隐藏「在线提交」。
  bool get isAvailable;

  /// 提交反馈包；失败抛出 [FeedbackRelayException]。
  Future<FeedbackRelayResult> submit(FeedbackPackage package);
}

/// 通过反馈中继 Worker 在线提交，由其使用服务端 GitHub 凭据创建 Issue。
///
/// 载荷只包含公开字段：反馈编号、类型、描述、脱敏诊断信息与图片附件；
/// 联系方式不会发送。图片由中继上传为公开 GitHub Release 附件并嵌入 Issue，
/// 需要回访的用户继续使用手动分享渠道。
class HttpFeedbackRelayClient implements FeedbackRelayClient {
  HttpFeedbackRelayClient({
    required String endpoint,
    this.token = '',
    this.requestTimeout = const Duration(seconds: 30),
    HttpClient? httpClient,
  }) : endpoint = endpoint.trim(),
       _httpClient = httpClient ?? HttpClient();

  factory HttpFeedbackRelayClient.fromEnvironment() {
    return HttpFeedbackRelayClient(
      endpoint: FeedbackRelayConfig.endpoint,
      token: FeedbackRelayConfig.token,
    );
  }

  final String endpoint;
  final String token;
  final Duration requestTimeout;
  final HttpClient _httpClient;

  @override
  bool get isAvailable => endpoint.isNotEmpty;

  @override
  Future<FeedbackRelayResult> submit(FeedbackPackage package) async {
    if (!isAvailable) {
      throw const FeedbackRelayException(
        '未配置反馈中继地址',
        code: 'relay_not_configured',
      );
    }
    try {
      return await _submit(package).timeout(requestTimeout);
    } on TimeoutException {
      throw const FeedbackRelayException('在线提交超时，请检查网络后重试', code: 'timeout');
    }
  }

  Future<FeedbackRelayResult> _submit(FeedbackPackage package) async {
    final Map<String, Object?> payload = await buildPayload(package);
    final HttpClientRequest request;
    final HttpClientResponse response;
    try {
      request = await _httpClient.postUrl(_submitUri);
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      request.write(jsonEncode(payload));
      response = await request.close();
    } on IOException catch (error) {
      throw FeedbackRelayException('无法连接反馈中继：$error', code: 'network_error');
    }
    final String body = await response.transform(utf8.decoder).join();
    final Object? decoded = _tryDecode(body);
    if (response.statusCode == HttpStatus.created) {
      return parseSuccess(decoded);
    }
    throw mapError(response.statusCode, decoded);
  }

  Uri get _submitUri {
    final String root = endpoint.replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$root/v1/feedback');
  }

  /// 在线提交载荷：公开字段与图片附件，不含联系方式。
  ///
  /// 图片以 base64 交给中继，由其上传为公开 GitHub Release 附件。
  /// 读取失败或超出限额时抛出 [FeedbackRelayException]，由调用方引导用户
  /// 改用「发送反馈」或「导出反馈包」。
  static Future<Map<String, Object?>> buildPayload(
    FeedbackPackage package,
  ) async {
    final FeedbackDiagnostics? diagnostics = package.diagnostics;
    return <String, Object?>{
      'feedback_id': package.feedbackId,
      'kind': package.draft.kind.wireName,
      'created_at': package.createdAt.toUtc().toIso8601String(),
      'description': package.draft.description,
      'app_version': diagnostics?.appVersion,
      'platform': diagnostics?.platform,
      'diagnostics': diagnostics == null
          ? null
          : _budgetedDiagnosticsJson(diagnostics),
      'images': await _encodeImages(package.draft.attachments),
    };
  }

  /// 单次在线提交最多图片数，与反馈草稿上限一致。
  static const int maxImages = 3;

  /// 单张图片字节上限；与中继一致，超出则明确报错。
  static const int maxImageBytes = 4 * 1024 * 1024;

  /// 图片总字节上限；与中继一致，超出则明确报错。
  static const int maxTotalImageBytes = 8 * 1024 * 1024;

  static Future<List<Map<String, Object?>>> _encodeImages(
    List<FeedbackAttachment> attachments,
  ) async {
    if (attachments.isEmpty) {
      return const <Map<String, Object?>>[];
    }
    if (attachments.length > maxImages) {
      throw const FeedbackRelayException(
        '在线提交最多携带 $maxImages 张图片，请减少图片后重试',
        code: 'too_many_images',
      );
    }
    final List<Map<String, Object?>> images = <Map<String, Object?>>[];
    int totalBytes = 0;
    for (final FeedbackAttachment attachment in attachments) {
      final File file = File(attachment.path);
      final int length;
      try {
        length = await file.length();
      } on FileSystemException catch (error) {
        throw FeedbackRelayException(
          '无法读取图片「${attachment.name}」：$error',
          code: 'image_read_failed',
        );
      }
      if (length > maxImageBytes) {
        throw FeedbackRelayException(
          '图片「${attachment.name}」超过 ${maxImageBytes ~/ (1024 * 1024)} MB，无法在线提交',
          code: 'image_too_large',
        );
      }
      totalBytes += length;
      if (totalBytes > maxTotalImageBytes) {
        throw const FeedbackRelayException(
          '图片总大小超过 ${maxTotalImageBytes ~/ (1024 * 1024)} MB，无法在线提交',
          code: 'images_too_large',
        );
      }
      final List<int> bytes;
      try {
        bytes = await file.readAsBytes();
      } on FileSystemException catch (error) {
        throw FeedbackRelayException(
          '无法读取图片「${attachment.name}」：$error',
          code: 'image_read_failed',
        );
      }
      images.add(<String, Object?>{
        'name': attachment.name,
        'mime_type': _imageMimeType(attachment),
        'data_base64': base64Encode(bytes),
      });
    }
    return images;
  }

  static String _imageMimeType(FeedbackAttachment attachment) {
    final String? declared = attachment.mimeType?.trim();
    if (declared != null && declared.isNotEmpty) {
      return declared;
    }
    final String name = attachment.name.toLowerCase();
    if (name.endsWith('.png')) {
      return 'image/png';
    }
    if (name.endsWith('.jpg') || name.endsWith('.jpeg')) {
      return 'image/jpeg';
    }
    if (name.endsWith('.gif')) {
      return 'image/gif';
    }
    if (name.endsWith('.webp')) {
      return 'image/webp';
    }
    if (name.endsWith('.bmp')) {
      return 'image/bmp';
    }
    if (name.endsWith('.heic')) {
      return 'image/heic';
    }
    return 'application/octet-stream';
  }

  /// 诊断日志字符预算；从最新一条向前累加，超出预算的旧日志丢弃。
  static const int relayLogBudgetChars = 24 * 1024;

  static Map<String, Object?> _budgetedDiagnosticsJson(
    FeedbackDiagnostics diagnostics,
  ) {
    final Map<String, Object?> json = Map<String, Object?>.of(
      diagnostics.toJson(),
    );
    final List<String> logs = diagnostics.recentLogs;
    if (logs.isEmpty) {
      return json;
    }
    final List<String> kept = <String>[];
    int used = 0;
    for (final String log in logs.reversed) {
      if (used + log.length > relayLogBudgetChars) {
        break;
      }
      used += log.length;
      kept.add(log);
    }
    json['recent_logs'] = kept.reversed.toList(growable: false);
    return json;
  }

  /// 解析成功响应；缺少合法的 `issue_number`/`issue_url` 视为非法响应。
  static FeedbackRelayResult parseSuccess(Object? decoded) {
    if (decoded is Map) {
      final Object? number = decoded['issue_number'];
      final Object? url = decoded['issue_url'];
      if (number is int && url is String && url.trim().isNotEmpty) {
        return FeedbackRelayResult(issueNumber: number, issueUrl: url.trim());
      }
    }
    throw const FeedbackRelayException('反馈中继响应格式不正确', code: 'invalid_response');
  }

  /// 将中继错误码映射为可展示的中文提示。
  static FeedbackRelayException mapError(int statusCode, Object? decoded) {
    final String? code = decoded is Map && decoded['error'] is String
        ? decoded['error'] as String
        : null;
    final String message = switch (code) {
      'payload_too_large' => '反馈内容过大，无法在线提交',
      'invalid_feedback_id' => '反馈编号无效，无法在线提交',
      'invalid_kind' => '反馈类型无效，无法在线提交',
      'missing_description' => '反馈描述不能为空',
      'description_too_long' => '反馈描述过长，无法在线提交',
      'contact_too_long' => '反馈内容过长，无法在线提交',
      'invalid_json' || 'invalid_body' => '反馈内容格式不正确',
      'relay_not_configured' => '反馈中继服务尚未配置',
      'github_create_failed' => '反馈中继创建 Issue 失败',
      'image_upload_failed' => '图片上传失败，请改用「发送反馈」或「导出反馈包」提交',
      'too_many_images' => '图片数量超过上限，无法在线提交',
      'invalid_images' => '图片数据无效，无法在线提交',
      'image_too_large' => '单张图片过大，无法在线提交',
      'images_too_large' => '图片总大小过大，无法在线提交',
      _ => '在线提交失败：HTTP $statusCode',
    };
    return FeedbackRelayException(message, code: code);
  }

  static Object? _tryDecode(String body) {
    final String trimmed = body.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    try {
      return jsonDecode(trimmed);
    } on FormatException {
      return null;
    }
  }
}
