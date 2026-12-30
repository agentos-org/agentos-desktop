import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'apps_catalog_v2_platform.dart';
import '../apps_catalog_api_client.dart';

/// Store preview screenshot subdirectory under the app install root.
const catalogScreenshotDirectoryName = 'screenshot';

/// Parse the screenshot resource keys of the current desktop platform from the store detail JSON (consistent with the preview key parsing).
List<String> resolveCatalogScreenshotAssetKeys(Map<String, dynamic> detail) {
  return AppsCatalogV2Platform.resolvePreviewAssetKeys(detail);
}

String _extensionForAssetKey(String assetKey, {String fallback = '.png'}) {
  final pathPart = Uri.tryParse(assetKey)?.path ?? assetKey;
  final ext = p.extension(pathPart).toLowerCase();
  if (ext.isEmpty || ext.length > 6) return fallback;
  return ext;
}

Future<void> clearCatalogScreenshotDirectory(String appDirectory) async {
  final dir = Directory(p.join(appDirectory, catalogScreenshotDirectoryName));
  if (!await dir.exists()) return;
  try {
    await for (final entity in dir.list(followLinks: false)) {
      try {
        await entity.delete(recursive: entity is Directory);
      } on FileSystemException {
        // Best-effort cleanup before replacing screenshots.
      }
    }
  } on FileSystemException {
    // The directory may have been deleted concurrently.
  }
}

/// Download store screenshots to [appDirectory]/screenshot, and update `localScreenshots` in `app.json`.
Future<List<String>> writeCatalogScreenshots({
  required Logger logger,
  required String appDirectory,
  required Map<String, dynamic> storeDetail,
}) async {
  final assetKeys = resolveCatalogScreenshotAssetKeys(storeDetail);
  await clearCatalogScreenshotDirectory(appDirectory);

  if (assetKeys.isEmpty) {
    await _writeLocalScreenshotsToAppJson(appDirectory, const []);
    return const [];
  }

  final screenshotRoot = Directory(
    p.join(appDirectory, catalogScreenshotDirectoryName),
  );
  await screenshotRoot.create(recursive: true);

  final relativePaths = <String>[];
  for (var index = 0; index < assetKeys.length; index++) {
    final key = assetKeys[index];
    final ext = _extensionForAssetKey(key);
    final fileName = '$index$ext';
    final relativePath = p.join(catalogScreenshotDirectoryName, fileName);
    final target = File(p.join(appDirectory, relativePath));
    final url = AppsCatalogApiClient.assetUrl(key);
    if (url.isEmpty) continue;
    try {
      final res = await http
          .get(Uri.parse(url), headers: AppsCatalogApiClient.platformHeaders)
          .timeout(const Duration(seconds: 90));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        logger.warning(
          'Catalog screenshot download failed (${res.statusCode}) for $key',
        );
        continue;
      }
      if (res.bodyBytes.isEmpty) continue;
      await target.writeAsBytes(res.bodyBytes);
      relativePaths.add(relativePath.replaceAll('\\', '/'));
    } catch (e) {
      logger.warning('Catalog screenshot download failed for $key: $e');
    }
  }

  await _writeLocalScreenshotsToAppJson(appDirectory, relativePaths);
  return relativePaths;
}

Future<void> _writeLocalScreenshotsToAppJson(
  String appDirectory,
  List<String> relativePaths,
) async {
  final appJsonFile = File(p.join(appDirectory, 'app.json'));
  if (!await appJsonFile.exists()) return;
  try {
    final decoded = jsonDecode(await appJsonFile.readAsString());
    if (decoded is! Map<String, dynamic>) return;
    final appJson = Map<String, dynamic>.from(decoded);
    if (relativePaths.isEmpty) {
      appJson.remove('localScreenshots');
    } else {
      appJson['localScreenshots'] = relativePaths;
    }
    await appJsonFile.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(appJson)}\n',
    );
  } catch (_) {
    // A failure to write metadata must not block the install.
  }
}

/// Read the persisted list of relative screenshot paths.
Future<List<String>> readLocalScreenshotPaths(String appDirectory) async {
  final appJson = File(p.join(appDirectory, 'app.json'));
  if (await appJson.exists()) {
    try {
      final decoded = jsonDecode(await appJson.readAsString());
      if (decoded is Map<String, dynamic>) {
        final raw = decoded['localScreenshots'];
        if (raw is List) {
          final fromJson = raw
              .map((item) => item.toString().trim())
              .where((path) => path.isNotEmpty)
              .toList();
          if (fromJson.isNotEmpty) return fromJson;
        }
      }
    } catch (_) {}
  }

  final dir = Directory(p.join(appDirectory, catalogScreenshotDirectoryName));
  if (!await dir.exists()) return const [];

  final files = <String>[];
  await for (final entity in dir.list(followLinks: false)) {
    if (entity is! File) continue;
    files.add(
      p
          .join(catalogScreenshotDirectoryName, p.basename(entity.path))
          .replaceAll('\\', '/'),
    );
  }
  files.sort();
  return files;
}
