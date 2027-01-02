import 'dart:convert';
import 'dart:io';

import '../domain/release_info.dart';
import 'github_release_source.dart';

/// 通过 Cloudflare Worker 更新中转读取 edge 更新清单与校验和。
class RelayReleaseSource implements ReleaseSource {
  RelayReleaseSource({required String baseUrl, HttpClient? httpClient})
    : _baseUri = Uri.parse(_normalizeBaseUrl(baseUrl)),
      _httpClient = httpClient ?? HttpClient();

  final Uri _baseUri;
  final HttpClient _httpClient;
  final Map<String, Map<String, String>> _checksumsByTag =
      <String, Map<String, String>>{};

  static String _normalizeBaseUrl(String baseUrl) {
    String normalized = baseUrl.trim();
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  @override
  Future<List<ReleaseInfo>> fetchReleases() async {
    final _RelayManifest manifest = await _fetchManifest();
    return <ReleaseInfo>[manifest.release];
  }

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async {
    final Map<String, String>? cached = _checksumsByTag[release.tagName];
    if (cached != null) {
      return cached;
    }
    final _RelayManifest manifest = await _fetchManifest();
    return manifest.checksums;
  }

  Future<_RelayManifest> _fetchManifest() async {
    final Uri uri = _baseUri.replace(
      path: '${_baseUri.path}/v1/android/latest',
      queryParameters: <String, String>{'channel': 'edge'},
    );
    final HttpClientRequest request = await _httpClient.getUrl(uri);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.userAgentHeader, 'wang_pu_tong-updater');
    final HttpClientResponse response = await request.close();
    final String body = await response.transform(utf8.decoder).join();
    if (response.statusCode != HttpStatus.ok) {
      throw UpdateSourceException('请求更新中转失败：HTTP ${response.statusCode}');
    }
    final Object? decoded = jsonDecode(body);
    if (decoded is! Map<Object?, Object?>) {
      throw const UpdateSourceException('更新中转 manifest 格式不是对象');
    }
    final Map<String, Object?> manifestJson = decoded.cast<String, Object?>();
    final String tagName = manifestJson['tag_name'] as String? ?? '';
    if (tagName.isEmpty) {
      throw const UpdateSourceException('更新中转 manifest 缺少 tag_name');
    }
    final DateTime publishedAt =
        DateTime.tryParse(
          manifestJson['published_at'] as String? ?? '',
        )?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final List<ReleaseAsset> assets = <ReleaseAsset>[];
    final Map<String, String> checksums = <String, String>{};
    final Object? rawAssets = manifestJson['assets'];
    if (rawAssets is List) {
      for (final Object? item in rawAssets) {
        if (item is! Map<Object?, Object?>) {
          continue;
        }
        final Map<String, Object?> assetJson = item.cast<String, Object?>();
        final String name = assetJson['name'] as String? ?? '';
        final String downloadUrl = assetJson['download_url'] as String? ?? '';
        if (name.isEmpty || downloadUrl.isEmpty) {
          continue;
        }
        assets.add(
          ReleaseAsset(
            name: name,
            downloadUrl: downloadUrl,
            size: (assetJson['size'] as num?)?.toInt(),
          ),
        );
        final String sha256 = (assetJson['sha256'] as String? ?? '')
            .toLowerCase();
        if (sha256.isNotEmpty) {
          checksums[name] = sha256;
        }
      }
    }
    final Map<String, String> frozenChecksums =
        Map<String, String>.unmodifiable(checksums);
    _checksumsByTag[tagName] = frozenChecksums;
    return _RelayManifest(
      release: ReleaseInfo(
        tagName: tagName,
        name: manifestJson['name'] as String? ?? tagName,
        prerelease: manifestJson['prerelease'] as bool? ?? true,
        publishedAt: publishedAt,
        body: manifestJson['body'] as String? ?? '',
        assets: List<ReleaseAsset>.unmodifiable(assets),
      ),
      checksums: frozenChecksums,
    );
  }
}

class _RelayManifest {
  const _RelayManifest({required this.release, required this.checksums});

  final ReleaseInfo release;
  final Map<String, String> checksums;
}
