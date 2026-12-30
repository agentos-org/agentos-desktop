import 'dart:ffi';
import 'dart:io';

class OpenToolHubCategory {
  const OpenToolHubCategory({
    required this.slug,
    required this.name,
    required this.description,
    required this.sortOrder,
  });

  final String slug;
  final String name;
  final String description;
  final int sortOrder;

  factory OpenToolHubCategory.fromJson(Map<String, dynamic> json) =>
      OpenToolHubCategory(
        slug: _string(json, const ['slug']),
        name: _string(json, const ['name']),
        description: _string(json, const ['description']),
        sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      );
}

class OpenToolHubCategoryList {
  const OpenToolHubCategoryList({required this.items});

  final List<OpenToolHubCategory> items;

  factory OpenToolHubCategoryList.fromJson(Map<String, dynamic> json) {
    if (json['items'] is! List) {
      throw const FormatException('Invalid Hub category response');
    }
    final items =
        (json['items'] as List)
            .whereType<Map>()
            .map(
              (item) =>
                  OpenToolHubCategory.fromJson(item.cast<String, dynamic>()),
            )
            .where((item) => item.slug.isNotEmpty && item.name.isNotEmpty)
            .toList()
          ..sort((left, right) => left.sortOrder.compareTo(right.sortOrder));
    return OpenToolHubCategoryList(items: items);
  }
}

class OpenToolHubCatalog {
  const OpenToolHubCatalog({
    required this.items,
    required this.page,
    required this.pageSize,
    required this.total,
  });

  final List<OpenToolHubTool> items;
  final int page;
  final int pageSize;
  final int total;

  factory OpenToolHubCatalog.fromJson(Map<String, dynamic> json) {
    final pagination = json['pagination'];
    if (json['items'] is! List || pagination is! Map<String, dynamic>) {
      throw const FormatException('Invalid Hub catalog response');
    }
    final registry = _string(json, const ['registry']);
    return OpenToolHubCatalog(
      items: (json['items'] as List).whereType<Map>().map((item) {
        final tool = OpenToolHubTool.fromJson(item.cast<String, dynamic>());
        return tool.registry.isEmpty && registry.isNotEmpty
            ? tool.copyWith(registry: registry)
            : tool;
      }).toList(),
      page: (pagination['page'] as num?)?.toInt() ?? 1,
      pageSize: (pagination['pageSize'] as num?)?.toInt() ?? 20,
      total: (pagination['total'] as num?)?.toInt() ?? 0,
    );
  }
}

class OpenToolHubPlatform {
  const OpenToolHubPlatform({
    required this.os,
    required this.arch,
    required this.abi,
  });

  final String os;
  final String arch;
  final String abi;

  static OpenToolHubPlatform? current() {
    final os = Platform.isMacOS
        ? 'macos'
        : Platform.isWindows
        ? 'windows'
        : Platform.isLinux
        ? 'linux'
        : '';
    if (os.isEmpty) return null;

    final currentAbi = Abi.current();
    final arch = switch (currentAbi) {
      Abi.macosArm64 || Abi.windowsArm64 || Abi.linuxArm64 => 'arm64',
      Abi.macosX64 || Abi.windowsX64 || Abi.linuxX64 => 'x64',
      _ => '',
    };
    if (arch.isEmpty) return null;
    return OpenToolHubPlatform(os: os, arch: arch, abi: '');
  }

  bool matches(OpenToolHubPlatform other) =>
      os == other.os && arch == other.arch;

  String get label =>
      [os, arch, abi].where((part) => part.isNotEmpty).join('/');

  factory OpenToolHubPlatform.fromJson(Map<String, dynamic> json) =>
      OpenToolHubPlatform(
        os: _string(json, const ['os']),
        arch: _string(json, const ['arch']),
        abi: _string(json, const ['abi']),
      );
}

class OpenToolHubArtifact {
  const OpenToolHubArtifact({required this.platform, required this.digest});

  final OpenToolHubPlatform platform;
  final String digest;

  factory OpenToolHubArtifact.fromJson(Map<String, dynamic> json) =>
      OpenToolHubArtifact(
        platform: OpenToolHubPlatform.fromJson(json),
        digest: _string(json, const ['digest', 'artifactDigest']),
      );
}

class OpenToolHubVersion {
  const OpenToolHubVersion({
    required this.version,
    this.status = 'published',
    this.releaseNotes = '',
    this.artifacts = const [],
  });

  final String version;
  final String status;
  final String releaseNotes;
  final List<OpenToolHubArtifact> artifacts;

  bool get isPublished => status == 'published';
  bool get isDeprecated => status == 'deprecated';
  bool get isYanked => status == 'yanked';
  bool get isPullable => isPublished || isDeprecated;
  Set<String> get artifactDigests => artifacts
      .map((artifact) => artifact.digest)
      .where((digest) => digest.isNotEmpty)
      .toSet();
  List<OpenToolHubPlatform> get platforms {
    final seen = <String>{};
    return artifacts
        .map((artifact) => artifact.platform)
        .where(
          (platform) => platform.label.isNotEmpty && seen.add(platform.label),
        )
        .toList();
  }

  factory OpenToolHubVersion.fromJson(Map<String, dynamic> json) {
    final rawArtifacts = json['artifacts'];
    return OpenToolHubVersion(
      version: _string(json, const ['version']),
      status: _string(json, const ['status']),
      releaseNotes: _string(json, const ['releaseNotes']),
      artifacts: rawArtifacts is List
          ? rawArtifacts
                .whereType<Map>()
                .map(
                  (artifact) => OpenToolHubArtifact.fromJson(
                    artifact.cast<String, dynamic>(),
                  ),
                )
                .toList()
          : const [],
    );
  }
}

class OpenToolHubTool {
  const OpenToolHubTool({
    this.registry = '',
    required this.namespace,
    required this.name,
    this.displayName = '',
    this.summary = '',
    required this.description,
    this.iconUrl = '',
    this.categories = const [],
    this.recommendedVersion = '',
    this.platforms = const [],
    required this.versions,
  });

  final String registry;
  final String namespace;
  final String name;
  final String displayName;
  final String summary;
  final String description;
  final String iconUrl;
  final List<String> categories;
  final String recommendedVersion;
  final List<OpenToolHubPlatform> platforms;
  final List<OpenToolHubVersion> versions;

  String get identity => '$namespace/$name';
  String get title => displayName.isEmpty ? name : displayName;
  String get category => categories.join(', ');
  String? get latestVersion => recommendedVersion.isNotEmpty
      ? recommendedVersion
      : versions.firstOrNull?.version;
  OpenToolHubVersion? versionFor(String version) =>
      versions.where((item) => item.version == version).firstOrNull;
  Set<String> artifactDigestsFor(String version) =>
      versionFor(version)?.artifactDigests ?? const {};

  OpenToolHubTool copyWith({String? registry}) => OpenToolHubTool(
    registry: registry ?? this.registry,
    namespace: namespace,
    name: name,
    displayName: displayName,
    summary: summary,
    description: description,
    iconUrl: iconUrl,
    categories: categories,
    recommendedVersion: recommendedVersion,
    platforms: platforms,
    versions: versions,
  );

  factory OpenToolHubTool.fromJson(Map<String, dynamic> json) {
    final rawVersions = json['versions'];
    final versions = <OpenToolHubVersion>[];
    if (rawVersions is List) {
      for (final item in rawVersions) {
        if (item is String && item.isNotEmpty) {
          versions.add(OpenToolHubVersion(version: item));
        } else if (item is Map) {
          final parsed = OpenToolHubVersion.fromJson(
            item.cast<String, dynamic>(),
          );
          if (parsed.version.isNotEmpty) versions.add(parsed);
        }
      }
    }
    final rawPlatforms = json['platforms'];
    return OpenToolHubTool(
      registry: _string(json, const ['registry']),
      namespace: _string(json, const ['namespace', 'owner']),
      name: _string(json, const ['name']),
      displayName: _string(json, const ['displayName']),
      summary: _string(json, const ['summary']),
      description: _string(json, const ['description', 'summary']),
      iconUrl: _string(json, const ['iconUrl']),
      categories: _strings(json['categories'], fallback: json['category']),
      recommendedVersion: _string(json, const [
        'recommendedVersion',
        'latestVersion',
        'version',
      ]),
      platforms: rawPlatforms is List
          ? rawPlatforms
                .whereType<Map>()
                .map(
                  (platform) => OpenToolHubPlatform.fromJson(
                    platform.cast<String, dynamic>(),
                  ),
                )
                .toList()
          : const [],
      versions: versions,
    );
  }
}

extension<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

List<String> _strings(Object? value, {Object? fallback}) {
  if (value is List) {
    return value
        .whereType<String>()
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
  }
  final single = value is String ? value : fallback;
  return single is String && single.trim().isNotEmpty
      ? [single.trim()]
      : const [];
}

String _string(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return '';
}
