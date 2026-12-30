class OpenToolHubMcpDescription {
  const OpenToolHubMcpDescription({this.en = '', this.zhCn = ''});

  final String en;
  final String zhCn;

  String localized({required bool useZhCn}) =>
      useZhCn && zhCn.isNotEmpty ? zhCn : en;

  factory OpenToolHubMcpDescription.fromJson(Object? json) {
    if (json is! Map) {
      return const OpenToolHubMcpDescription();
    }
    final map = json.cast<String, dynamic>();
    return OpenToolHubMcpDescription(
      en: _string(map, const ['en']),
      zhCn: _string(map, const ['zh-CN']),
    );
  }
}

class OpenToolHubMcpSummary {
  const OpenToolHubMcpSummary({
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
  final OpenToolHubMcpDescription description;
  final String author;
  final String sourceUrl;

  String get identity => '$namespace/$name';

  factory OpenToolHubMcpSummary.fromJson(Map<String, dynamic> json) =>
      OpenToolHubMcpSummary(
        namespace: _string(json, const ['namespace']),
        name: _string(json, const ['name']),
        title: _string(json, const ['title']),
        description: OpenToolHubMcpDescription.fromJson(json['description']),
        author: _string(json, const ['author']),
        sourceUrl: _string(json, const ['sourceUrl']),
      );
}

class OpenToolHubMcpVerification {
  const OpenToolHubMcpVerification({
    this.lastVerifiedAt = '',
    this.cursorVersion = '',
    this.platform = '',
    this.session = '',
    this.result = '',
    this.revision = 0,
    this.configSha256 = '',
  });

  final String lastVerifiedAt;
  final String cursorVersion;
  final String platform;
  final String session;
  final String result;
  final int revision;
  final String configSha256;

  factory OpenToolHubMcpVerification.fromJson(Map<String, dynamic> json) =>
      OpenToolHubMcpVerification(
        lastVerifiedAt: _string(json, const ['lastVerifiedAt']),
        cursorVersion: _string(json, const ['cursorVersion']),
        platform: _string(json, const ['platform']),
        session: _string(json, const ['session']),
        result: _string(json, const ['result']),
        revision: _int(json, const ['revision']),
        configSha256: _string(json, const ['configSha256']),
      );
}

class OpenToolHubMcpCodexVerification {
  const OpenToolHubMcpCodexVerification({
    this.lastVerifiedAt = '',
    this.codexVersion = '',
    this.platform = '',
    this.session = '',
    this.result = '',
    this.revision = 0,
    this.configSha256 = '',
  });

  final String lastVerifiedAt;
  final String codexVersion;
  final String platform;
  final String session;
  final String result;
  final int revision;
  final String configSha256;

  factory OpenToolHubMcpCodexVerification.fromJson(Map<String, dynamic> json) =>
      OpenToolHubMcpCodexVerification(
        lastVerifiedAt: _string(json, const ['lastVerifiedAt']),
        codexVersion: _string(json, const ['codexVersion']),
        platform: _string(json, const ['platform']),
        session: _string(json, const ['session']),
        result: _string(json, const ['result']),
        revision: _int(json, const ['revision']),
        configSha256: _string(json, const ['configSha256']),
      );
}

class OpenToolHubMcpRemote {
  const OpenToolHubMcpRemote({
    this.type = '',
    this.url = '',
    this.auth = '',
    this.instructionsUrl = '',
    this.headerInputs = const {},
    this.verification,
    this.verificationCodex,
  });

  final String type;
  final String url;
  final String auth;
  final String instructionsUrl;
  final Map<String, String> headerInputs;
  final OpenToolHubMcpVerification? verification;
  final OpenToolHubMcpCodexVerification? verificationCodex;

  factory OpenToolHubMcpRemote.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headerInputs'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        if (entry.key is String && entry.value is String) {
          headers[entry.key as String] = (entry.value as String).trim();
        }
      }
    }
    final verification = json['verification'];
    final codex = json['verificationCodex'];
    return OpenToolHubMcpRemote(
      type: _string(json, const ['type']),
      url: _string(json, const ['url']),
      auth: _string(json, const ['auth']),
      instructionsUrl: _string(json, const ['instructionsUrl']),
      headerInputs: headers,
      verification: verification is Map
          ? OpenToolHubMcpVerification.fromJson(
              verification.cast<String, dynamic>(),
            )
          : null,
      verificationCodex: codex is Map
          ? OpenToolHubMcpCodexVerification.fromJson(
              codex.cast<String, dynamic>(),
            )
          : null,
    );
  }
}

class OpenToolHubMcpPackage {
  const OpenToolHubMcpPackage({
    this.registryType = '',
    this.identifier = '',
    this.version = '',
    this.transportType = '',
    this.args = const [],
    this.nodeVersion = '',
    this.environmentVariables = const [],
    this.auth = '',
    this.instructionsUrl = '',
    this.verification,
    this.verificationCodex,
  });

  final String registryType;
  final String identifier;
  final String version;
  final String transportType;
  final List<String> args;
  final String nodeVersion;
  final List<String> environmentVariables;
  final String auth;
  final String instructionsUrl;
  final OpenToolHubMcpVerification? verification;
  final OpenToolHubMcpCodexVerification? verificationCodex;

  String get npmLaunchArg => identifier.isEmpty ? '' : '$identifier@$version';

  factory OpenToolHubMcpPackage.fromJson(Map<String, dynamic> json) {
    final transport = json['transport'];
    final verification = json['verification'];
    final codex = json['verificationCodex'];
    return OpenToolHubMcpPackage(
      registryType: _string(json, const ['registryType']),
      identifier: _string(json, const ['identifier']),
      version: _string(json, const ['version']),
      transportType: transport is Map
          ? _string(transport.cast<String, dynamic>(), const ['type'])
          : '',
      args: _strings(json['args']),
      nodeVersion: _string(json, const ['nodeVersion']),
      environmentVariables: _strings(json['environmentVariables']),
      auth: _string(json, const ['auth']),
      instructionsUrl: _string(json, const ['instructionsUrl']),
      verification: verification is Map
          ? OpenToolHubMcpVerification.fromJson(
              verification.cast<String, dynamic>(),
            )
          : null,
      verificationCodex: codex is Map
          ? OpenToolHubMcpCodexVerification.fromJson(
              codex.cast<String, dynamic>(),
            )
          : null,
    );
  }
}

class OpenToolHubMcpConfigSnippets {
  const OpenToolHubMcpConfigSnippets({this.http, this.stdio});

  final String? http;
  final String? stdio;

  bool get isEmpty =>
      (http == null || http!.trim().isEmpty) &&
      (stdio == null || stdio!.trim().isEmpty);

  factory OpenToolHubMcpConfigSnippets.fromJson(Object? json) {
    if (json is! Map) return const OpenToolHubMcpConfigSnippets();
    final map = json.cast<String, dynamic>();
    return OpenToolHubMcpConfigSnippets(
      http: _optionalString(map['http']),
      stdio: _optionalString(map['stdio']),
    );
  }
}

class OpenToolHubMcp extends OpenToolHubMcpSummary {
  const OpenToolHubMcp({
    required super.namespace,
    required super.name,
    required super.title,
    required super.description,
    super.author,
    super.sourceUrl,
    this.configRevision = 0,
    this.registryName = '',
    this.registryVersion = '',
    this.withdrawn = false,
    this.remotes = const [],
    this.packages = const [],
    this.cursorConfigs = const OpenToolHubMcpConfigSnippets(),
    this.codexConfigs = const OpenToolHubMcpConfigSnippets(),
  });

  final int configRevision;
  final String registryName;
  final String registryVersion;
  final bool withdrawn;
  final List<OpenToolHubMcpRemote> remotes;
  final List<OpenToolHubMcpPackage> packages;
  final OpenToolHubMcpConfigSnippets cursorConfigs;
  final OpenToolHubMcpConfigSnippets codexConfigs;

  OpenToolHubMcpRemote? get httpRemote =>
      remotes.isNotEmpty ? remotes.first : null;

  OpenToolHubMcpPackage? get stdioPackage =>
      packages.isNotEmpty ? packages.first : null;

  bool get hasHttp => httpRemote != null;

  bool get hasStdio => stdioPackage != null;

  String? cursorConfigFor({required String kind}) {
    return switch (kind) {
      'http' => cursorConfigs.http,
      'stdio' => cursorConfigs.stdio,
      _ => null,
    };
  }

  String? codexConfigFor({required String kind}) {
    return switch (kind) {
      'http' => codexConfigs.http,
      'stdio' => codexConfigs.stdio,
      _ => null,
    };
  }

  factory OpenToolHubMcp.fromJson(Map<String, dynamic> json) {
    final summary = OpenToolHubMcpSummary.fromJson(json);
    final rawRemotes = json['remotes'];
    final remotes = rawRemotes is List
        ? rawRemotes
              .whereType<Map>()
              .map(
                (item) =>
                    OpenToolHubMcpRemote.fromJson(item.cast<String, dynamic>()),
              )
              .toList()
        : const <OpenToolHubMcpRemote>[];
    final rawPackages = json['packages'];
    final packages = rawPackages is List
        ? rawPackages
              .whereType<Map>()
              .map(
                (item) => OpenToolHubMcpPackage.fromJson(
                  item.cast<String, dynamic>(),
                ),
              )
              .toList()
        : const <OpenToolHubMcpPackage>[];
    return OpenToolHubMcp(
      namespace: summary.namespace,
      name: summary.name,
      title: summary.title,
      description: summary.description,
      author: summary.author,
      sourceUrl: summary.sourceUrl,
      configRevision: _int(json, const ['configRevision']),
      registryName: _string(json, const ['registryName']),
      registryVersion: _string(json, const ['registryVersion']),
      withdrawn: json['withdrawn'] == true,
      remotes: remotes,
      packages: packages,
      cursorConfigs: OpenToolHubMcpConfigSnippets.fromJson(
        json['cursorConfigs'],
      ),
      codexConfigs: OpenToolHubMcpConfigSnippets.fromJson(json['codexConfigs']),
    );
  }
}

class OpenToolHubMcpList {
  const OpenToolHubMcpList({required this.items});

  final List<OpenToolHubMcpSummary> items;

  factory OpenToolHubMcpList.fromJson(Map<String, dynamic> json) {
    if (json['items'] is! List) {
      throw const FormatException('Invalid Hub MCP list response');
    }
    final items = (json['items'] as List)
        .whereType<Map>()
        .map(
          (item) =>
              OpenToolHubMcpSummary.fromJson(item.cast<String, dynamic>()),
        )
        .where((item) => item.namespace.isNotEmpty && item.name.isNotEmpty)
        .toList();
    return OpenToolHubMcpList(items: items);
  }
}

String? _optionalString(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

List<String> _strings(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<String>()
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();
}

int _int(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is int) return value;
    if (value is num) return value.toInt();
  }
  return 0;
}

String _string(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return '';
}
