import 'dart:convert';
import 'dart:io';

import '../domain/release_info.dart';

/// GitHub Release 数据源异常。
class UpdateSourceException implements Exception {
  const UpdateSourceException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Release 数据源接口，便于测试注入固定数据。
abstract class ReleaseSource {
  Future<List<ReleaseInfo>> fetchReleases();

  /// 返回 release 校验和文件中的 `文件名 -> SHA-256` 映射；没有校验和文件时返回空表。
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release);
}

/// 通过 GitHub Releases API 读取发布信息。
class GitHubReleaseSource implements ReleaseSource {
  GitHubReleaseSource({
    this.repository = 'LuSrackhall/wang_pu_tong',
    HttpClient? httpClient,
  }) : _httpClient = httpClient ?? HttpClient();

  final String repository;
  final HttpClient _httpClient;

  static const String _apiRoot = 'https://api.github.com';

  @override
  Future<List<ReleaseInfo>> fetchReleases() async {
    final HttpClientResponse response = await _get(
      '/repos/$repository/releases?per_page=30',
    );
    final Object? decoded = jsonDecode(await _readBody(response));
    if (decoded is! List) {
      throw const UpdateSourceException('GitHub Releases 返回格式不是列表');
    }
    return decoded
        .whereType<Map<Object?, Object?>>()
        .map(
          (Map<Object?, Object?> release) =>
              ReleaseInfo.fromJson(release.cast<String, Object?>()),
        )
        .toList();
  }

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async {
    final ReleaseAsset? checksumAsset = _findChecksumAsset(release);
    if (checksumAsset == null) {
      return const <String, String>{};
    }
    final HttpClientResponse response = await _getUrl(
      checksumAsset.downloadUrl,
    );
    final String content = await _readBody(response);
    return parseChecksums(content);
  }

  /// 解析 `sha256sum` 格式文本（`<hash>  <name>` 或 `<hash> *<name>`）。
  static Map<String, String> parseChecksums(String content) {
    final Map<String, String> checksums = <String, String>{};
    for (final String line in content.split('\n')) {
      final String trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final List<String> parts = trimmed.split(RegExp(r'\s+'));
      if (parts.length < 2) {
        continue;
      }
      final String hash = parts.first;
      final String name = parts.last.replaceFirst(RegExp(r'^\*'), '');
      if (RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hash) && name.isNotEmpty) {
        checksums[name] = hash.toLowerCase();
      }
    }
    return checksums;
  }

  ReleaseAsset? _findChecksumAsset(ReleaseInfo release) {
    for (final ReleaseAsset asset in release.assets) {
      final String name = asset.name.toUpperCase();
      if (name == 'SHA256SUMS' || name.endsWith('SHA256SUMS-WINDOWS.TXT')) {
        return asset;
      }
    }
    return null;
  }

  Future<HttpClientResponse> _get(String path) {
    return _getUrl('$_apiRoot$path');
  }

  Future<HttpClientResponse> _getUrl(String url) async {
    final Uri uri = Uri.parse(url);
    final HttpClientRequest request = await _httpClient.getUrl(uri);
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/vnd.github+json',
    );
    request.headers.set(HttpHeaders.userAgentHeader, 'wang_pu_tong-updater');
    final HttpClientResponse response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw UpdateSourceException('请求 $url 失败：HTTP ${response.statusCode}');
    }
    return response;
  }

  Future<String> _readBody(HttpClientResponse response) {
    return response.transform(utf8.decoder).join();
  }
}
