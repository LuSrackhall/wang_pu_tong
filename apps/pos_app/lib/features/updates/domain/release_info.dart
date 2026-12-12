/// GitHub Release 中的单个下载资产。
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    this.size,
  });

  final String name;
  final String downloadUrl;
  final int? size;

  factory ReleaseAsset.fromJson(Map<String, Object?> json) {
    return ReleaseAsset(
      name: json['name'] as String? ?? '',
      downloadUrl: json['browser_download_url'] as String? ?? '',
      size: (json['size'] as num?)?.toInt(),
    );
  }
}

/// GitHub Release 摘要。
class ReleaseInfo {
  const ReleaseInfo({
    required this.tagName,
    required this.name,
    required this.prerelease,
    required this.publishedAt,
    required this.body,
    required this.assets,
  });

  final String tagName;
  final String name;
  final bool prerelease;
  final DateTime publishedAt;
  final String body;
  final List<ReleaseAsset> assets;

  bool get isEdge => tagName.startsWith('edge-');

  bool get isStableSemver => RegExp(r'^v\d+\.\d+\.\d+').hasMatch(tagName);

  /// 去掉 `v` 前缀与构建/预发布后缀后的版本号，例如 `v0.1.0` -> `0.1.0`。
  String get version {
    final String withoutPrefix = tagName.replaceFirst(RegExp(r'^v'), '');
    return withoutPrefix.split('+').first.split('-').first;
  }

  factory ReleaseInfo.fromJson(Map<String, Object?> json) {
    final Object? rawAssets = json['assets'];
    final List<ReleaseAsset> assets = rawAssets is List
        ? rawAssets
              .whereType<Map<Object?, Object?>>()
              .map(
                (Map<Object?, Object?> asset) =>
                    ReleaseAsset.fromJson(asset.cast<String, Object?>()),
              )
              .toList()
        : const <ReleaseAsset>[];
    return ReleaseInfo(
      tagName: json['tag_name'] as String? ?? '',
      name: json['name'] as String? ?? '',
      prerelease: json['prerelease'] as bool? ?? false,
      publishedAt:
          DateTime.tryParse(
            json['published_at'] as String? ??
                json['created_at'] as String? ??
                '',
          )?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      body: json['body'] as String? ?? '',
      assets: assets,
    );
  }
}
