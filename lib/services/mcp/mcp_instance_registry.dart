import 'dart:convert';
import 'dart:io';

import '../opentool/opentool_hub_mcp_models.dart';

/// Metadata for a Hub MCP registered on this machine. Secret values are not
/// stored here; see [McpInstanceSecrets].
class McpHubInstance {
  const McpHubInstance({
    required this.id,
    required this.hubRef,
    required this.connectionKind,
    required this.configRevision,
    this.secretNames = const [],
  });

  final String id;
  final String hubRef;
  final String connectionKind;
  final int configRevision;
  final List<String> secretNames;

  Map<String, dynamic> toJson() => {
    'id': id,
    'hubRef': hubRef,
    'connectionKind': connectionKind,
    'configRevision': configRevision,
    'secretNames': secretNames,
  };

  factory McpHubInstance.fromJson(Map<String, dynamic> json) => McpHubInstance(
    id: _string(json, 'id'),
    hubRef: _string(json, 'hubRef'),
    connectionKind: _string(json, 'connectionKind'),
    configRevision: _int(json, 'configRevision'),
    secretNames: _strings(json['secretNames']),
  );
}

abstract final class McpInstanceRegistry {
  static const _instancesKey = 'hubMcpInstances';

  static String? settingsPathOverride;

  static String stableInstanceId(String hubRef, String connectionKind) =>
      '${hubRef.replaceAll('/', '--')}--$connectionKind';

  static List<String> requiredSecretNames(OpenToolHubMcp mcp, String kind) {
    switch (kind) {
      case 'http':
        final remote = mcp.httpRemote;
        if (remote == null) return const [];
        if (remote.auth != 'api-key') return const [];
        final names = remote.headerInputs.values.toList()..sort();
        return names;
      case 'stdio':
        final pkg = mcp.stdioPackage;
        if (pkg == null) return const [];
        return List<String>.from(pkg.environmentVariables);
      default:
        return const [];
    }
  }

  static bool supportsKind(OpenToolHubMcp mcp, String kind) {
    return switch (kind) {
      'http' => mcp.hasHttp,
      'stdio' => mcp.hasStdio,
      _ => false,
    };
  }

  static String get _settingsPath {
    final override = settingsPathOverride;
    if (override != null && override.isNotEmpty) return override;
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '';
    return '$home/.agentos/opentool_settings.json';
  }

  static Future<List<McpHubInstance>> load() async {
    try {
      final file = File(_settingsPath);
      if (!await file.exists()) return const [];
      final content = await file.readAsString();
      if (content.isEmpty) return const [];
      final data = jsonDecode(content);
      if (data is! Map<String, dynamic>) return const [];
      final raw = data[_instancesKey];
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((item) => McpHubInstance.fromJson(item.cast<String, dynamic>()))
          .where((item) => item.id.isNotEmpty && item.hubRef.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveAll(List<McpHubInstance> instances) async {
    final file = File(_settingsPath);
    final dir = file.parent;
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    Map<String, dynamic> data = {};
    if (await file.exists()) {
      try {
        final content = await file.readAsString();
        if (content.isNotEmpty) {
          final decoded = jsonDecode(content);
          if (decoded is Map<String, dynamic>) data = decoded;
        }
      } catch (_) {}
    }
    data[_instancesKey] = instances.map((item) => item.toJson()).toList();
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
  }

  static Future<McpHubInstance> upsert({
    required String hubRef,
    required String connectionKind,
    required int configRevision,
    required List<String> secretNames,
  }) async {
    final id = stableInstanceId(hubRef, connectionKind);
    final instances = List<McpHubInstance>.from(await load());
    final next = McpHubInstance(
      id: id,
      hubRef: hubRef,
      connectionKind: connectionKind,
      configRevision: configRevision,
      secretNames: List.unmodifiable(secretNames),
    );
    final index = instances.indexWhere((item) => item.id == id);
    if (index >= 0) {
      instances[index] = next;
    } else {
      instances.add(next);
    }
    await saveAll(instances);
    return next;
  }

  static Future<void> remove(String id) async {
    final instances = List<McpHubInstance>.from(await load());
    instances.removeWhere((item) => item.id == id);
    await saveAll(instances);
  }
}

String _string(Map<String, dynamic> json, String key) {
  final value = json[key];
  return value is String ? value.trim() : '';
}

int _int(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is int) return value;
  if (value is num) return value.toInt();
  return 0;
}

List<String> _strings(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<String>()
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
}
