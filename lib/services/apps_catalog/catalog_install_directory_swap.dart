import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'shared/apps_catalog_platform.dart';

/// Treats files or directories as present (on macOS, `.app` is a directory).
Future<bool> catalogInstallPathExists(String targetPath) async {
  return await FileSystemEntity.type(targetPath) != FileSystemEntityType.notFound;
}

/// Resolves the platform binary relative path from staging `app.json` and on-disk discovery.
Future<String?> resolveCatalogBinaryRelativeInRoot({
  required String installRoot,
  required String platformKey,
  required Logger logger,
}) async {
  final appJsonFile = File(p.join(installRoot, 'app.json'));
  if (await appJsonFile.exists()) {
    try {
      final map = jsonDecode(await appJsonFile.readAsString()) as Map<String, dynamic>;
      final platforms = map['platforms'] as Map<String, dynamic>?;
      final rel = platforms?[platformKey]?.toString().trim();
      if (rel != null && rel.isNotEmpty) {
        final full = p.join(installRoot, rel);
        if (await catalogInstallPathExists(full)) {
          return p.normalize(rel);
        }
        logger.warning('Binary declared in app.json does not exist: $full');
      }
    } catch (e) {
      logger.fine('Failed to read app.json: $e');
    }
  }
  return AppsCatalogPlatform.discoverPlatformBinaryRelative(installRoot, platformKey);
}

/// Swaps validated staging into live with a backup; on failure, restores live from backup when possible.
Future<String?> commitCatalogStagingSwap({
  required Logger logger,
  required String liveRoot,
  required String stagingRoot,
  required String backupRoot,
  required String expectedInstalledRelative,
}) async {
  final staging = Directory(stagingRoot);
  if (!await staging.exists()) {
    logger.warning('Overwrite install commit failed: staging does not exist $stagingRoot');
    return null;
  }

  final expectedPath = p.join(liveRoot, expectedInstalledRelative);
  final stagedBinaryPath = p.join(stagingRoot, expectedInstalledRelative);
  if (!await catalogInstallPathExists(stagedBinaryPath)) {
    logger.warning('Overwrite install commit failed: target binary missing in staging $expectedInstalledRelative');
    return null;
  }

  final live = Directory(liveRoot);
  final backup = Directory(backupRoot);

  if (await backup.exists()) {
    try {
      await backup.delete(recursive: true);
    } catch (e) {
      logger.warning('Failed to clean up old backup directory: $e');
    }
  }

  var liveBackedUp = false;
  try {
    if (await live.exists()) {
      await live.rename(backupRoot);
      liveBackedUp = await backup.exists();
    }
    await staging.rename(liveRoot);
  } catch (e, st) {
    logger.severe('Directory swap failed', e, st);
    await _rollbackLiveFromBackup(
      logger: logger,
      liveRoot: liveRoot,
      backupRoot: backupRoot,
      hadBackup: liveBackedUp,
    );
    return null;
  }

  if (!await catalogInstallPathExists(expectedPath)) {
    logger.warning('Target path is invalid after swap: $expectedPath');
    await _rollbackLiveFromBackup(
      logger: logger,
      liveRoot: liveRoot,
      backupRoot: backupRoot,
      hadBackup: liveBackedUp,
    );
    return null;
  }

  if (liveBackedUp) {
    try {
      if (await backup.exists()) {
        await backup.delete(recursive: true);
      }
    } catch (e) {
      logger.fine('Failed to clean up backup after a successful commit (can be cleaned on next launch): $e');
    }
  }

  return expectedPath;
}

Future<void> rollbackCatalogInstallDirectories({
  required Logger logger,
  required String liveRoot,
  required String stagingRoot,
  required String backupRoot,
}) async {
  final backup = Directory(backupRoot);
  final live = Directory(liveRoot);
  final staging = Directory(stagingRoot);

  if (await staging.exists()) {
    try {
      await staging.delete(recursive: true);
    } catch (e) {
      logger.fine('Failed to clean up staging during rollback: $e');
    }
  }

  if (!await backup.exists()) return;

  try {
    if (await live.exists()) {
      await live.delete(recursive: true);
    }
    await backup.rename(liveRoot);
    logger.info('App directory restored from backup: $liveRoot');
  } catch (e, st) {
    logger.severe('Restore from backup failed', e, st);
  } finally {
    if (await backup.exists()) {
      try {
        await backup.delete(recursive: true);
      } catch (_) {}
    }
  }
}

Future<void> _rollbackLiveFromBackup({
  required Logger logger,
  required String liveRoot,
  required String backupRoot,
  required bool hadBackup,
}) async {
  if (!hadBackup) return;
  final backup = Directory(backupRoot);
  if (!await backup.exists()) return;

  try {
    final live = Directory(liveRoot);
    if (await live.exists()) {
      await live.delete(recursive: true);
    }
    await backup.rename(liveRoot);
    logger.info('Previous directory restored after swap failure: $liveRoot');
  } catch (e, st) {
    logger.severe('Failed to restore previous version after swap failure', e, st);
  }
}

Future<void> deleteDirectoryIfExists(String dirPath) async {
  final dir = Directory(dirPath);
  if (await dir.exists()) {
    await dir.delete(recursive: true);
  }
}