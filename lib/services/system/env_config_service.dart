import 'dart:convert';
import 'dart:io';

import 'package:agentos_runtime/agentos_runtime.dart' show RuntimeEnv;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../shared/logging/app_logger.dart';

/// Server configuration service
///
/// Manages the global server address. A hard-coded address is used by default, with user-defined overrides supported.
/// The checked state and address of the custom server are persisted through a JSON file on disk.
class EnvConfigService {
  EnvConfigService._internal();

  static final EnvConfigService instance = EnvConfigService._internal();

  static final Logger _logger = AppLogger.getLogger('EnvConfigService');

  static const String _defaultServerAddress = 'https://www.agent-os.net';
  static const String _diskFileName = 'server_config.json';
  static const String _definedHubOrigin = 'https://www.opentool-hub.com';

  String? _diskFilePath;

  bool _useCustomServer = false;
  String _customServerAddress = '';
  String? _diskHubOrigin;
  Uri? _opentoolHubUrl;

  /// Server address currently in effect
  String get serverAddress {
    if (_useCustomServer && _customServerAddress.isNotEmpty) {
      return _customServerAddress;
    }
    return _defaultServerAddress;
  }

  /// Default server address
  String get defaultServerAddress => _defaultServerAddress;

  /// Whether a custom server is used
  bool get useCustomServer => _useCustomServer;

  /// Custom server address (may be empty)
  String get customServerAddress => _customServerAddress;

  /// OpenTool Hub API origin currently in effect.
  Uri? get opentoolHubUrl => _opentoolHubUrl;

  /// Initialize: load the configuration from disk
  Future<void> initialize() async {
    final dataDir = RuntimeEnv.isBound
        ? RuntimeEnv.dataDir
        : (await getApplicationSupportDirectory()).path;
    _diskFilePath = path.join(dataDir, _diskFileName);
    await _loadFromDisk();
    _opentoolHubUrl = _resolveHubOrigin();
    _logger.info('Server config loaded, current address: $serverAddress');
  }

  /// Set whether to use a custom server, and persist it
  Future<void> setUseCustomServer(bool value) async {
    _useCustomServer = value;
    await _writeToDisk();
    _logger.info('Custom server toggled: $value, current address: $serverAddress');
  }

  /// Set the custom server address, and persist it
  Future<void> setCustomServerAddress(String address) async {
    _customServerAddress = address;
    await _writeToDisk();
    _logger.info('Custom server address updated: $address');
  }

  Future<void> _loadFromDisk() async {
    try {
      final file = File(_diskFilePath!);
      if (!await file.exists()) return;

      final content = await file.readAsString();
      final json = jsonDecode(content) as Map<String, dynamic>;
      _useCustomServer = json['useCustomServer'] as bool? ?? false;
      _customServerAddress = json['customServerAddress'] as String? ?? '';
      _diskHubOrigin = json['opentoolHubUrl'] as String?;
    } catch (e) {
      _logger.warning('Failed to load server config from disk: $e');
    }
  }

  Future<void> _writeToDisk() async {
    try {
      final file = File(_diskFilePath!);
      final jsonStr = const JsonEncoder.withIndent('  ').convert({
        'useCustomServer': _useCustomServer,
        'customServerAddress': _customServerAddress,
        if (_diskHubOrigin != null) 'opentoolHubUrl': _diskHubOrigin,
      });
      await file.writeAsString(jsonStr);
    } catch (e) {
      _logger.warning('Failed to write server config to disk: $e');
    }
  }

  Uri? _resolveHubOrigin() {
    final candidates = <String?>[_diskHubOrigin, _definedHubOrigin];
    for (final candidate in candidates) {
      if (candidate == null || candidate.trim().isEmpty) continue;
      final parsed = validateHubOrigin(candidate);
      if (parsed != null) return parsed;
      _logger.warning('Ignoring invalid OpenTool Hub origin config');
    }
    return null;
  }

  /// Only HTTP(S) origins are accepted; remote addresses must use HTTPS.
  static Uri? validateHubOrigin(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    final host = uri.host.toLowerCase();
    final loopback =
        host == 'localhost' || host == '127.0.0.1' || host == '::1';
    if (uri.scheme == 'http' && !loopback) return null;
    final defaultPort = uri.scheme == 'https' ? 443 : 80;
    return Uri(
      scheme: uri.scheme.toLowerCase(),
      host: host,
      port: uri.hasPort && uri.port != defaultPort ? uri.port : null,
    );
  }
}
