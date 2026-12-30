import 'dart:convert';
import 'dart:io';

import 'package:agentos_runtime/agentos_runtime.dart' show RuntimeEnv;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../edition/current_edition.dart';

/// Persist the root address of the Agent Store catalog API.
///
/// Custom server addresses are saved **separately** for debug / release; the public [baseUrl] always corresponds to the current build environment.
class AppsCatalogConfig {
  AppsCatalogConfig._();

  static final AppsCatalogConfig instance = AppsCatalogConfig._();

  static String get _defaultApiBaseUrlDebug =>
      editionCatalogApiBaseUrlDebug ?? 'https://agentos-gray.agent-os.net';
  static String get _defaultApiBaseUrlRelease =>
      editionCatalogApiBaseUrlRelease ?? 'https://www.agent-os.net';

  /// Default API root address of the current build environment
  static String get defaultApiBaseUrl =>
      kDebugMode ? _defaultApiBaseUrlDebug : _defaultApiBaseUrlRelease;

  /// Default compatible with old callers (equivalent to [defaultApiBaseUrl])
  static String get defaultBaseUrl => defaultApiBaseUrl;

  String _baseUrlApiDebug = _defaultApiBaseUrlDebug;
  String _baseUrlApiRelease = _defaultApiBaseUrlRelease;
  String? _filePath;

  /// API root address of the current build environment
  String get baseUrlApi =>
      kDebugMode ? _baseUrlApiDebug : _baseUrlApiRelease;

  /// Server root address currently in effect
  String get baseUrl => baseUrlApi;

  /// Normalize the server root address: no trailing `/`; an empty string falls back to [fallback].
  static String normalizeBaseUrl(String input, {String? fallback}) {
    var u = input.trim();
    if (u.isEmpty) return fallback ?? defaultApiBaseUrl;
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  void _setBaseUrlApiForCurrentEnv(String url) {
    final normalized = normalizeBaseUrl(
      url.isEmpty ? defaultApiBaseUrl : url,
      fallback: defaultApiBaseUrl,
    );
    if (kDebugMode) {
      _baseUrlApiDebug = normalized;
    } else {
      _baseUrlApiRelease = normalized;
    }
  }

  Future<void> initialize() async {
    if (_filePath != null) return;
    final appDir = await getApplicationSupportDirectory();
    _filePath = path.join(
      RuntimeEnv.isBound ? RuntimeEnv.dataDir : appDir.path,
      'apps_catalog_server.json',
    );
    await _load();
  }

  Future<void> _load() async {
    _baseUrlApiDebug = _defaultApiBaseUrlDebug;
    _baseUrlApiRelease = _defaultApiBaseUrlRelease;

    final file = File(_filePath!);
    if (!await file.exists()) return;

    try {
      final map = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final apiDebug = map['baseUrlApiDebug'] as String?;
      final apiRelease = map['baseUrlApiRelease'] as String?;

      if (apiDebug != null && apiDebug.isNotEmpty) {
        _baseUrlApiDebug = normalizeBaseUrl(
          apiDebug,
          fallback: _defaultApiBaseUrlDebug,
        );
      }
      if (apiRelease != null && apiRelease.isNotEmpty) {
        _baseUrlApiRelease = normalizeBaseUrl(
          apiRelease,
          fallback: _defaultApiBaseUrlRelease,
        );
      }
    } catch (_) {
      _baseUrlApiDebug = _defaultApiBaseUrlDebug;
      _baseUrlApiRelease = _defaultApiBaseUrlRelease;
    }
  }

  Future<void> setBaseUrlApi(String url) async {
    await initialize();
    _setBaseUrlApiForCurrentEnv(url);
    await _write();
  }

  /// Save the API server address of the **current build environment**.
  Future<void> saveSettings({required String baseUrlApi}) async {
    await initialize();
    _setBaseUrlApiForCurrentEnv(baseUrlApi);
    await _write();
  }

  Future<void> _write() async {
    final file = File(_filePath!);
    await file.writeAsString(
      jsonEncode({
        'baseUrlApiDebug': _baseUrlApiDebug,
        'baseUrlApiRelease': _baseUrlApiRelease,
      }),
    );
  }
}
