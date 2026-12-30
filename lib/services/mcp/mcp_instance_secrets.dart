import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Persists MCP instance secret values outside AppData JSON.
abstract final class McpInstanceSecrets {
  static McpInstanceSecretsBackend? backendOverride;

  static McpInstanceSecretsBackend get _backend =>
      backendOverride ?? _FlutterSecureStorageBackend.instance;

  static String storageKey(String instanceId, String secretName) =>
      'opentool.mcp.$instanceId.$secretName';

  static Future<void> write({
    required String instanceId,
    required String secretName,
    required String value,
  }) => _backend.write(storageKey(instanceId, secretName), value);

  static Future<String?> read({
    required String instanceId,
    required String secretName,
  }) => _backend.read(storageKey(instanceId, secretName));

  static Future<void> deleteForInstance({
    required String instanceId,
    required Iterable<String> secretNames,
  }) async {
    for (final name in secretNames) {
      await _backend.delete(storageKey(instanceId, name));
    }
  }
}

abstract interface class McpInstanceSecretsBackend {
  Future<void> write(String key, String value);
  Future<String?> read(String key);
  Future<void> delete(String key);
}

final class _FlutterSecureStorageBackend implements McpInstanceSecretsBackend {
  _FlutterSecureStorageBackend();

  static final instance = _FlutterSecureStorageBackend();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// In-memory backend for unit tests.
final class McpInstanceSecretsMemoryBackend implements McpInstanceSecretsBackend {
  final Map<String, String> values = {};

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}