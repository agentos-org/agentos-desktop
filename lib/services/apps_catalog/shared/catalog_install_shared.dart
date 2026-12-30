import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;

import 'apps_catalog_platform.dart';
import 'catalog_installer_delivery_kind.dart';

/// Catalog install: write the extracted platform artifacts into the local root directory (consistent with the bundled_apps / installed_apps layout).
Future<String?> applyCatalogInstallToRoot({
  required Logger logger,
  required String rootPath,
  required Map<String, dynamic> appJson,
  required String apiBaseUrl,
  required String? iconAssetKey,
  required String platformInfo,
  required String relativeBinaryPath,
  required String extractDirPath,
  required String localBinaryPath,
  required String? installSource,
  bool isNativeInstaller = false,
  Future<void> Function()? onProgress86,
  Future<void> Function()? onProgress96,
}) async {
  final root = Directory(rootPath);
  if (await root.exists()) {
    await root.delete(recursive: true);
  }
  await root.create(recursive: true);

  final outJson = Map<String, dynamic>.from(appJson);
  outJson['platforms'] = {platformInfo: relativeBinaryPath};
  outJson['installerDeliveryKind'] = CatalogInstallerDeliveryKind.normalize(
    outJson['installerDeliveryKind']?.toString(),
  );
  if (installSource != null && installSource.isNotEmpty) {
    outJson['installSource'] = installSource;
  }
  await File(path.join(root.path, 'app.json')).writeAsString(
    const JsonEncoder.withIndent('  ').convert(outJson),
  );

  final iconUrl = iconAssetKey?.trim() ?? '';
  if (iconUrl.isNotEmpty) {
    try {
      final iconRes = await http.get(Uri.parse(iconUrl)).timeout(const Duration(seconds: 60));
      if (iconRes.statusCode == 200 && iconRes.bodyBytes.isNotEmpty) {
        await File(path.join(root.path, 'icon.png')).writeAsBytes(iconRes.bodyBytes);
      }
    } catch (e) {
      logger.fine('Failed to download icon (ignorable): $e');
    }
  }

  Directory? srcPlatformDir;
  if (!isNativeInstaller) {
    srcPlatformDir = AppsCatalogPlatform.resolvedPlatformDirectoryForCatalogExtract(
      extractDirPath,
      platformInfo,
      localBinaryPath,
    );
    if (!await srcPlatformDir.exists()) {
      logger.warning('Platform directory missing after extraction: ${srcPlatformDir.path}');
      return null;
    }
  } else if (!await File(localBinaryPath).exists()) {
    logger.warning('Installer file is missing: $localBinaryPath');
    return null;
  }
  final dstPlatformDir = Directory(path.join(root.path, platformInfo));
  if (await dstPlatformDir.exists()) {
    await dstPlatformDir.delete(recursive: true);
  }
  await dstPlatformDir.parent.create(recursive: true);

  await onProgress86?.call();

  if (isNativeInstaller) {
    final srcFile = File(localBinaryPath);
    await dstPlatformDir.create(recursive: true);
    final dstFile = File(path.join(dstPlatformDir.path, path.basename(localBinaryPath)));
    await srcFile.copy(dstFile.path);
    if (Platform.isMacOS) {
      await Process.run('xattr', ['-cr', dstFile.path]);
    }
  } else if (Platform.isMacOS) {
    final ditto = await Process.run('ditto', [srcPlatformDir!.path, dstPlatformDir.path]);
    if (ditto.exitCode != 0) {
      logger.severe('ditto platform directory failed: ${ditto.stderr}');
      return null;
    }
    await Process.run('xattr', ['-cr', dstPlatformDir.path]);
  } else {
    await _copyDirectoryRecursive(srcPlatformDir!, dstPlatformDir);
  }

  final installedPath = path.join(root.path, relativeBinaryPath);
  final installedKind = FileSystemEntity.typeSync(installedPath);
  if (installedKind == FileSystemEntityType.notFound) {
    logger.warning('Target binary not found under the install root: $installedPath');
    return null;
  }
  await onProgress96?.call();

  if (Platform.isMacOS) {
    await Process.run('xattr', ['-cr', installedPath]);
    await Process.run('xattr', ['-cr', root.path]);
    if (!isNativeInstaller && installedPath.endsWith('.app')) {
      final verify = await Process.run('codesign', ['--verify', '--deep', installedPath]);
      if (verify.exitCode != 0) {
        logger.fine('Signature verification failed after directory install, re-signing ad hoc: $installedPath');
        await _adhocDeepResignMacAppBundle(logger, installedPath);
      }
    }
  } else if (!Platform.isWindows && !installedPath.endsWith('.app')) {
    await Process.run('chmod', ['+x', installedPath]);
  }

  return installedPath;
}

Future<void> _copyDirectoryRecursive(Directory source, Directory destination) async {
  await destination.create(recursive: true);
  await for (final entity in source.list(followLinks: false)) {
    final newPath = path.join(destination.path, path.basename(entity.path));
    if (entity is Directory) {
      await _copyDirectoryRecursive(entity, Directory(newPath));
    } else if (entity is File) {
      await entity.copy(newPath);
    }
  }
}

Future<void> _adhocDeepResignMacAppBundle(Logger logger, String appBundlePath) async {
  if (!Platform.isMacOS || !appBundlePath.endsWith('.app')) return;
  final r = await Process.run('codesign', [
    '--sign', '-',
    '--force',
    '--deep',
    appBundlePath,
  ]);
  if (r.exitCode != 0) {
    logger.warning('Directory app ad hoc re-sign failed: ${r.stderr}');
    return;
  }
  logger.fine('Directory app ad hoc re-sign completed: $appBundlePath');
}
