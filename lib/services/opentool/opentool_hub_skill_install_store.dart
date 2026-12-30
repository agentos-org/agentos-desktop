import 'dart:convert';
import 'dart:io';

/// Persists Hub Skill "installed" UI state in the shared OpenTool settings file.
abstract final class OpenToolHubSkillInstallStore {
  static const _installsKey = 'hubSkillInstalls';

  /// Overrides [load]/[saveRecord] target in tests.
  static String? settingsPathOverride;

  static String recordKey(String namespace, String name, String version) =>
      '$namespace/$name/$version';

  static String get _settingsPath {
    final override = settingsPathOverride;
    if (override != null && override.isNotEmpty) return override;
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '';
    return '$home/.agentos/opentool_settings.json';
  }

  static Future<Map<String, String>> load() async {
    try {
      final file = File(_settingsPath);
      if (!await file.exists()) return {};
      final content = await file.readAsString();
      if (content.isEmpty) return {};
      final data = jsonDecode(content);
      if (data is! Map<String, dynamic>) return {};
      final installs = data[_installsKey];
      if (installs is! Map) return {};
      return installs.map(
        (key, value) => MapEntry('$key', value is String ? value : '$value'),
      );
    } catch (_) {
      return {};
    }
  }

  static Future<void> saveRecord({
    required String namespace,
    required String name,
    required String version,
    required String sha256,
  }) async {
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
          if (decoded is Map<String, dynamic>) {
            data = decoded;
          }
        }
      } catch (_) {}
    }
    final installs = data[_installsKey] is Map
        ? Map<String, dynamic>.from(data[_installsKey] as Map)
        : <String, dynamic>{};
    installs[recordKey(namespace, name, version)] = sha256;
    data[_installsKey] = installs;
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
  }
}
