class OpenToolHubSkillDescription {
  const OpenToolHubSkillDescription({this.en = '', this.zhCn = ''});

  final String en;
  final String zhCn;

  String localized({required bool useZhCn}) =>
      useZhCn && zhCn.isNotEmpty ? zhCn : en;

  factory OpenToolHubSkillDescription.fromJson(Object? json) {
    if (json is! Map) {
      return const OpenToolHubSkillDescription();
    }
    final map = json.cast<String, dynamic>();
    return OpenToolHubSkillDescription(
      en: _string(map, const ['en']),
      zhCn: _string(map, const ['zh-CN']),
    );
  }
}

class OpenToolHubSkillSummary {
  const OpenToolHubSkillSummary({
    required this.namespace,
    required this.name,
    required this.title,
    required this.description,
    this.author = '',
    this.sourceUrl = '',
  });

  final String namespace;
  final String name;
  final String title;
  final OpenToolHubSkillDescription description;
  final String author;
  final String sourceUrl;

  String get identity => '$namespace/$name';

  factory OpenToolHubSkillSummary.fromJson(Map<String, dynamic> json) =>
      OpenToolHubSkillSummary(
        namespace: _string(json, const ['namespace']),
        name: _string(json, const ['name']),
        title: _string(json, const ['title']),
        description: OpenToolHubSkillDescription.fromJson(json['description']),
        author: _string(json, const ['author']),
        sourceUrl: _string(json, const ['sourceUrl']),
      );
}

class OpenToolHubSkillSource {
  const OpenToolHubSkillSource({
    this.url = '',
    this.license = '',
    this.version = '',
    this.commit = '',
    this.directory = '',
  });

  final String url;
  final String license;
  final String version;
  final String commit;
  final String directory;

  factory OpenToolHubSkillSource.fromJson(Map<String, dynamic> json) =>
      OpenToolHubSkillSource(
        url: _string(json, const ['url']),
        license: _string(json, const ['license']),
        version: _string(json, const ['version']),
        commit: _string(json, const ['commit']),
        directory: _string(json, const ['directory']),
      );
}

class OpenToolHubSkillInstallVerification {
  const OpenToolHubSkillInstallVerification({
    this.lastVerifiedAt = '',
    this.cursorVersion = '',
    this.platform = '',
    this.session = '',
    this.result = '',
    this.sha256 = '',
    this.installerVersion = '',
    this.nonInteractiveArgs = const [],
  });

  final String lastVerifiedAt;
  final String cursorVersion;
  final String platform;
  final String session;
  final String result;
  final String sha256;
  final String installerVersion;
  final List<String> nonInteractiveArgs;

  factory OpenToolHubSkillInstallVerification.fromJson(
    Map<String, dynamic> json,
  ) => OpenToolHubSkillInstallVerification(
    lastVerifiedAt: _string(json, const ['lastVerifiedAt']),
    cursorVersion: _string(json, const ['cursorVersion']),
    platform: _string(json, const ['platform']),
    session: _string(json, const ['session']),
    result: _string(json, const ['result']),
    sha256: _string(json, const ['sha256']),
    installerVersion: _string(json, const ['installerVersion']),
    nonInteractiveArgs: _strings(json['nonInteractiveArgs']),
  );
}

class OpenToolHubSkillRelease {
  const OpenToolHubSkillRelease({
    required this.version,
    this.sha256 = '',
    required this.source,
    this.markdown = '',
    this.hasScripts = false,
    this.compatibility = '',
    this.downloadUrl = '',
    this.installCommand = '',
    this.installArgv = const [],
    this.installVerification,
  });

  final String version;
  final String sha256;
  final OpenToolHubSkillSource source;
  final String markdown;
  final bool hasScripts;
  final String compatibility;
  final String downloadUrl;
  final String installCommand;
  final List<String> installArgv;
  final OpenToolHubSkillInstallVerification? installVerification;

  bool get hasInstallArgv => installArgv.isNotEmpty;

  factory OpenToolHubSkillRelease.fromJson(Map<String, dynamic> json) {
    final verification = json['installVerification'];
    return OpenToolHubSkillRelease(
      version: _string(json, const ['version']),
      sha256: _string(json, const ['sha256']),
      source: json['source'] is Map
          ? OpenToolHubSkillSource.fromJson(
              (json['source'] as Map).cast<String, dynamic>(),
            )
          : const OpenToolHubSkillSource(),
      markdown: _string(json, const ['markdown']),
      hasScripts: json['hasScripts'] == true,
      compatibility: _string(json, const ['compatibility']),
      downloadUrl: _string(json, const ['downloadUrl']),
      installCommand: _string(json, const ['installCommand']),
      installArgv: _strings(json['installArgv']),
      installVerification: verification is Map
          ? OpenToolHubSkillInstallVerification.fromJson(
              verification.cast<String, dynamic>(),
            )
          : null,
    );
  }
}

class OpenToolHubSkill extends OpenToolHubSkillSummary {
  const OpenToolHubSkill({
    required super.namespace,
    required super.name,
    required super.title,
    required super.description,
    super.author,
    super.sourceUrl,
    this.skillName = '',
    this.versions = const [],
  });

  final String skillName;
  final List<OpenToolHubSkillRelease> versions;

  OpenToolHubSkillRelease? releaseFor(String version) {
    for (final item in versions) {
      if (item.version == version) return item;
    }
    return null;
  }

  String? get latestVersion =>
      versions.isNotEmpty ? versions.first.version : null;

  factory OpenToolHubSkill.fromJson(Map<String, dynamic> json) {
    final rawVersions = json['versions'];
    final versions = rawVersions is List
        ? rawVersions
              .whereType<Map>()
              .map(
                (item) => OpenToolHubSkillRelease.fromJson(
                  item.cast<String, dynamic>(),
                ),
              )
              .where((item) => item.version.isNotEmpty)
              .toList()
        : const <OpenToolHubSkillRelease>[];
    final summary = OpenToolHubSkillSummary.fromJson(json);
    return OpenToolHubSkill(
      namespace: summary.namespace,
      name: summary.name,
      title: summary.title,
      description: summary.description,
      author: summary.author,
      sourceUrl: summary.sourceUrl,
      skillName: _string(json, const ['skillName']),
      versions: versions,
    );
  }
}

class OpenToolHubSkillList {
  const OpenToolHubSkillList({required this.items});

  final List<OpenToolHubSkillSummary> items;

  factory OpenToolHubSkillList.fromJson(Map<String, dynamic> json) {
    if (json['items'] is! List) {
      throw const FormatException('Invalid Hub skill list response');
    }
    final items = (json['items'] as List)
        .whereType<Map>()
        .map(
          (item) =>
              OpenToolHubSkillSummary.fromJson(item.cast<String, dynamic>()),
        )
        .where((item) => item.namespace.isNotEmpty && item.name.isNotEmpty)
        .toList();
    return OpenToolHubSkillList(items: items);
  }
}

List<String> _strings(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<String>()
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();
}

String _string(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return '';
}
