import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../shared/logging/app_logger.dart';
import '../system/bundled_app_service.dart';
import '../system/installed_app_service.dart';
import 'catalog_install_directory_swap.dart';
import 'catalog_install_transaction.dart';

/// On startup, recovers incomplete catalog directory overwrite transactions (interrupted download or commit).
class CatalogInstallRecovery {
  static final Logger _logger = AppLogger.getLogger('CatalogInstallRecovery');

  static Future<void> runAfterAppServicesReady(String dataDir) async {
    final transactions = await CatalogInstallTransaction.listAll(dataDir);
    if (transactions.isEmpty) {
      await _recoverOrphanBackups(dataDir);
      return;
    }

    for (final tx in transactions) {
      await _recoverOne(dataDir, tx);
    }
    await _recoverOrphanBackups(dataDir);
  }

  static Future<void> _recoverOne(String dataDir, CatalogInstallTransaction tx) async {
    switch (tx.phase) {
      case CatalogInstallTransactionPhase.preparing:
      case CatalogInstallTransactionPhase.ready:
        await deleteDirectoryIfExists(tx.stagingRoot);
        await CatalogInstallTransaction.delete(dataDir, tx.localInstallId);
        _logger.info('Cleaned up unfinished download transaction: ${tx.localInstallId}');
        return;
      case CatalogInstallTransactionPhase.committing:
      case CatalogInstallTransactionPhase.done:
        await rollbackCatalogInstallDirectories(
          logger: _logger,
          liveRoot: tx.liveRoot,
          stagingRoot: tx.stagingRoot,
          backupRoot: tx.backupRoot,
        );
        await _restoreListMetadata(tx);
        await CatalogInstallTransaction.delete(dataDir, tx.localInstallId);
        _logger.info('Rolled back interrupted overwrite install: ${tx.localInstallId}');
        return;
    }
  }

  static Future<void> _recoverOrphanBackups(String dataDir) async {
    for (final parent in [
      InstalledAppService.instance.installRootPath,
      BundledAppService.instance.bundledAppsRootPath,
    ]) {
      final root = parent;
      if (root == null || root.isEmpty) continue;
      final dir = Directory(root);
      if (!await dir.exists()) continue;
      await for (final entity in dir.list()) {
        if (entity is! Directory) continue;
        final name = p.basename(entity.path);
        if (!name.endsWith('.catalog_prev')) continue;
        final id = name.substring(0, name.length - '.catalog_prev'.length);
        final liveRoot = CatalogInstallTransaction.liveDirFor(root, id);
        final live = Directory(liveRoot);
        final backup = entity;
        final liveValid = await File(
          '${live.path}${Platform.pathSeparator}app.json',
        ).exists();
        if (!liveValid && await backup.exists()) {
          await rollbackCatalogInstallDirectories(
            logger: _logger,
            liveRoot: liveRoot,
            stagingRoot: CatalogInstallTransaction.stagingDirFor(root, id),
            backupRoot: backup.path,
          );
          _logger.info('Restored from orphan backup: $id');
        } else if (await backup.exists()) {
          try {
            await backup.delete(recursive: true);
          } catch (_) {}
        }
      }
    }
  }

  static Future<void> _restoreListMetadata(CatalogInstallTransaction tx) async {
    final json = tx.previousAppInfoJson;
    if (json != null &&
        tx.parentKind == CatalogInstallParentKind.installedApps) {
      await InstalledAppService.instance.restoreCatalogRollbackAppInfo(json);
    }
    if (tx.parentKind == CatalogInstallParentKind.installedApps) {
      await InstalledAppService.instance.reloadSandboxMetadataFromDisk();
    } else {
      await BundledAppService.instance.refreshCatalogBundledEntry(
        tx.localInstallId,
      );
    }
  }
}