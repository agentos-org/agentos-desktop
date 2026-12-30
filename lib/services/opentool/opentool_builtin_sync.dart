import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agentos_runtime/agentos_runtime.dart' hide AppLogger;
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../shared/logging/app_logger.dart';

const String openToolBuiltinBundleFamily = 'agentos-desktop';

class OpenToolBuiltinSync {
  OpenToolBuiltinSync({
    required this.dataDir,
    Future<String?> Function()? manifestDirFinder,
    http.Client Function()? clientFactory,
    Future<String> Function(File file)? digestReader,
    String? platformKey,
  }) : manifestDirFinder =
           manifestDirFinder ?? OpentoolDaemonService.findBuiltinServerDir,
       clientFactory = clientFactory ?? http.Client.new,
       digestReader = digestReader ?? _readDigest,
       platformKey = platformKey ?? _currentPlatformKey();

  static final Logger _logger = AppLogger.getLogger('OpenToolBuiltinSync');

  final String dataDir;
  final Future<String?> Function() manifestDirFinder;
  final http.Client Function() clientFactory;
  final Future<String> Function(File file) digestReader;
  final String platformKey;

  String get _validationCachePath =>
      p.join(dataDir, 'opentool', 'builtin-validation-cache.json');

  static Future<File> ensureHostTokenFile(String dataDir) async {
    final file = File(p.join(dataDir, 'opentool', 'host-token'));
    if (!await file.exists() || (await file.readAsString()).trim().isEmpty) {
      await file.parent.create(recursive: true);
      final random = Random.secure();
      final token = base64UrlEncode(
        List<int>.generate(32, (_) => random.nextInt(256)),
      ).replaceAll('=', '');
      await file.writeAsString(token, flush: true);
    }
    if (!Platform.isWindows) {
      final result = await Process.run('chmod', ['600', file.path]);
      if (result.exitCode != 0) {
        throw FileSystemException('Unable to secure host token', file.path);
      }
    }
    return file;
  }

  Future<bool> sync() async {
    final manifestDir = await manifestDirFinder();
    if (manifestDir == null) {
      _logger.warning('OpenTool builtin manifest directory was not found');
      return false;
    }
    final desired = await _loadDesiredState(manifestDir);
    if (desired == null) {
      _logger.warning('OpenTool builtin manifest is invalid');
      return false;
    }
    final token = (await ensureHostTokenFile(
      dataDir,
    )).readAsStringSync().trim();
    final client = clientFactory();
    try {
      final uri = Uri.parse(
        '${OpentoolDaemonService.instance.apiBaseUrl}'
        '/opentool-daemon/servers/builtins/reconcile',
      );
      final request = http.Request('PUT', uri)
        ..headers.addAll({
          'content-type': 'application/json',
          'x-opentool-host-token': token,
        })
        ..body = jsonEncode(desired);
      final response = await client
          .send(request)
          .timeout(const Duration(minutes: 30));
      final body = await response.stream.bytesToString();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        String detail = 'HTTP ${response.statusCode}';
        try {
          final decoded = jsonDecode(body);
          if (decoded is Map && decoded['error'] is Map) {
            final error = decoded['error'] as Map;
            detail = '$detail ${error['code'] ?? ''}: ${error['message'] ?? ''}'
                .trim();
          }
        } catch (_) {}
        _logger.warning('OpenTool builtin reconcile failed: $detail');
        return false;
      }
      final decoded = jsonDecode(body);
      final success =
          decoded is Map<String, dynamic> &&
          decoded['failed'] is List &&
          (decoded['failed'] as List).isEmpty &&
          decoded['servers'] is List;
      if (!success) {
        _logger.warning('OpenTool builtin reconcile returned an invalid body');
      }
      return success;
    } catch (error, stack) {
      _logger.warning('OpenTool builtin reconcile failed', error, stack);
      return false;
    } finally {
      client.close();
    }
  }

  Future<Map<String, Object>?> _loadDesiredState(String manifestDir) async {
    try {
      final platformManifest = File(
        p.join(manifestDir, 'manifest.$platformKey.json'),
      );
      final legacyManifest = File(p.join(manifestDir, 'manifest.json'));
      final manifestFile = await platformManifest.exists()
          ? platformManifest
          : legacyManifest;
      final raw = jsonDecode(await manifestFile.readAsString());
      if (raw is! Map<String, dynamic> || raw['schemaVersion'] != 1) {
        return null;
      }
      final family = raw['bundleFamily'];
      final id = raw['bundleId'];
      final rawItems = raw['items'];
      if (family is! String ||
          family.isEmpty ||
          id is! String ||
          id.isEmpty ||
          !id.endsWith('-$platformKey') ||
          rawItems is! List) {
        return null;
      }
      final root = p.normalize(p.absolute(manifestDir));
      final items = <Map<String, Object>>[];
      final validationItems = <String, Map<String, Object>>{};
      final keys = <String>{};
      final cached = await _loadValidationCache(family, id);
      for (final rawItem in rawItems) {
        if (rawItem is! Map<String, dynamic>) return null;
        final key = rawItem['key'];
        final relative = rawItem['path'];
        final digest = rawItem['digest'];
        final size = rawItem['size'];
        if (key is! String ||
            key.isEmpty ||
            !keys.add(key) ||
            relative is! String ||
            relative.isEmpty ||
            p.isAbsolute(relative) ||
            digest is! String ||
            !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(digest) ||
            size is! num ||
            size.toInt() <= 0) {
          return null;
        }
        final resolved = p.normalize(p.absolute(p.join(root, relative)));
        if (!p.isWithin(root, resolved)) return null;
        final file = File(resolved);
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file ||
            stat.size != size.toInt()) {
          return null;
        }
        final modifiedMs = stat.modified.millisecondsSinceEpoch;
        final cachedItem = cached?[key];
        final cacheHit =
            cachedItem?['path'] == resolved &&
            cachedItem?['size'] == stat.size &&
            cachedItem?['modifiedMs'] == modifiedMs &&
            cachedItem?['digest'] == digest;
        if (!cacheHit && await digestReader(file) != digest) return null;
        items.add({
          'key': key,
          'path': resolved,
          'expectedDigest': digest,
          'expectedSize': size.toInt(),
        });
        validationItems[key] = {
          'path': resolved,
          'size': stat.size,
          'modifiedMs': modifiedMs,
          'digest': digest,
        };
      }
      await _saveValidationCache(family, id, validationItems);
      return {'bundleFamily': family, 'bundleId': id, 'items': items};
    } catch (error, stack) {
      _logger.warning(
        'Unable to validate OpenTool builtin manifest: $manifestDir',
        error,
        stack,
      );
      return null;
    }
  }

  Future<Map<String, Map<String, dynamic>>?> _loadValidationCache(
    String bundleFamily,
    String bundleId,
  ) async {
    try {
      final decoded = jsonDecode(
        await File(_validationCachePath).readAsString(),
      );
      if (decoded is! Map<String, dynamic> ||
          decoded['schemaVersion'] != 1 ||
          decoded['bundleFamily'] != bundleFamily ||
          decoded['bundleId'] != bundleId ||
          decoded['items'] is! Map) {
        return null;
      }
      return (decoded['items'] as Map).map(
        (key, value) =>
            MapEntry(key as String, Map<String, dynamic>.from(value as Map)),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveValidationCache(
    String bundleFamily,
    String bundleId,
    Map<String, Map<String, Object>> items,
  ) async {
    final file = File(_validationCachePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode({
        'schemaVersion': 1,
        'bundleFamily': bundleFamily,
        'bundleId': bundleId,
        'items': items,
      }),
      flush: true,
    );
  }

  static Future<String> _readDigest(File file) async =>
      'sha256:${await sha256.bind(file.openRead()).first}';

  static String _currentPlatformKey() {
    if (Platform.isWindows) return 'windows-x64';
    if (Platform.isMacOS) return 'darwin-arm64';
    return '${Platform.operatingSystem}-x64';
  }
}

class OpenToolBuiltinSyncCoordinator {
  OpenToolBuiltinSyncCoordinator(this._sync);

  final Future<bool> Function() _sync;
  Future<void>? _cached;

  Future<void> ensure({bool force = false}) {
    if (force) _cached = null;
    if (_cached case final current?) return current;
    late final Future<void> attempt;
    attempt = _sync().then<void>(
      (success) {
        if (!success && identical(_cached, attempt)) _cached = null;
      },
      onError: (Object error, StackTrace stack) {
        if (identical(_cached, attempt)) _cached = null;
        Error.throwWithStackTrace(error, stack);
      },
    );
    return _cached = attempt;
  }

  void invalidate() => _cached = null;
}
