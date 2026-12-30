import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;

import '../../apps/_framework/app_info.dart';
import 'catalog_install_directory_swap.dart';
import 'catalog_install_transaction.dart';
import 'shared/apps_catalog_legacy_id_bindings.dart';
import 'shared/apps_catalog_platform.dart';
import 'shared/catalog_install_shared.dart';
import 'shared/catalog_screenshot_file.dart';
import 'apps_catalog_api_client.dart';
import 'shared/catalog_installer_delivery_kind.dart';

/// Download the platform package from the Agent Store REST API and install it.
Future<({String resolvedId, String installedPath})?> downloadAndInstallCatalogLayoutFromApi({
  required Logger logger,
  required String installParentDir,
  required String apiBaseUrl,
  required String appId,
  String? localInstallId,
  required String? installSource,
  void Function(double progress01)? onProgress,
  Future<void> Function()? waitWhilePaused,
  bool overwriteExisting = false,
  String? catalogTransactionsDataDir,
  CatalogInstallParentKind? installParentKind,
  AppInfo? previousAppInfoForRollback,
  Future<bool> Function(String localInstallId)? onBeforeDirectorySwap,
}) async {
  final detail = await AppsCatalogApiClient.fetchAppDetail(apiBaseUrl, appId);
  if (detail == null) {
    logger.warning('Failed to fetch app details: $appId');
    return null;
  }

  final appIdResolved = (detail['id'] as String?)?.trim();
  final resolvedId = (appIdResolved != null && appIdResolved.isNotEmpty) ? appIdResolved : appId;

  final platformInfo = AppsCatalogPlatform.currentPlatformKey();
  if (platformInfo == null) {
    logger.warning('Unsupported platform');
    return null;
  }

  final assetKey = AppsCatalogApiClient.platformAssetKeyFromDetail(detail);
  if (assetKey == null || assetKey.isEmpty) {
    logger.warning('App $resolvedId has no download resource for the current platform');
    return null;
  }

  Future<void> pumpPause() async {
    final pause = waitWhilePaused;
    if (pause != null) await pause();
  }

  Directory? tempParent;
  final installFolderId = (localInstallId?.trim().isNotEmpty == true)
      ? localInstallId!.trim()
      : resolvedId;

  final liveRoot = path.join(installParentDir, installFolderId);
  final stagingRoot = CatalogInstallTransaction.stagingDirFor(
    installParentDir,
    installFolderId,
  );
  final backupRoot = CatalogInstallTransaction.backupDirFor(
    installParentDir,
    installFolderId,
  );

  CatalogInstallTransaction? activeTx;
  final txDataDir = catalogTransactionsDataDir;

  if (overwriteExisting &&
      (installParentKind == null ||
          txDataDir == null ||
          txDataDir.isEmpty)) {
    logger.warning('Overwrite install is missing catalogTransactionsDataDir or installParentKind');
    return null;
  }

  Future<void> clearTx() async {
    if (txDataDir != null && activeTx != null) {
      await CatalogInstallTransaction.delete(txDataDir, activeTx!.localInstallId);
    }
    activeTx = null;
  }

  Future<void> writeTx(
    CatalogInstallTransactionPhase phase, {
    String? expectedInstalledRelative,
  }) async {
    if (txDataDir == null ||
        !overwriteExisting ||
        installParentKind == null) {
      return;
    }
    activeTx = CatalogInstallTransaction(
      localInstallId: installFolderId,
      catalogAppId: resolvedId,
      parentKind: installParentKind,
      installParentDir: installParentDir,
      phase: phase,
      stagingRoot: stagingRoot,
      liveRoot: liveRoot,
      backupRoot: backupRoot,
      previousAppInfoJson: previousAppInfoForRollback?.toJson(),
      expectedInstalledRelative:
          expectedInstalledRelative ?? activeTx?.expectedInstalledRelative,
    );
    await CatalogInstallTransaction.write(txDataDir, activeTx!);
  }

  try {
    onProgress?.call(0.04);
    tempParent = await Directory.systemTemp.createTemp('agentos_cat_install_');
    final extractDir = Directory(path.join(tempParent.path, 'extract'));

    onProgress?.call(0.06);
    await pumpPause();

    if (overwriteExisting) {
      await writeTx(CatalogInstallTransactionPhase.preparing);
    }

    final deliveryKind = AppsCatalogApiClient.installerDeliveryKindFromDetail(detail);
    final isNativeInstaller =
        CatalogInstallerDeliveryKind.isNativeInstaller(deliveryKind);

    String? platformBinaryRelative;
    final String? localBinary;
    if (isNativeInstaller) {
      localBinary = await AppsCatalogApiClient.downloadNativeInstallerAsset(
        assetKey: assetKey,
        platformKey: platformInfo,
        extractDir: extractDir,
        onProgress: (frac) {
          if (frac == null) {
            onProgress?.call(0.38);
          } else {
            onProgress?.call(0.06 + frac.clamp(0.0, 1.0) * 0.72);
          }
        },
        waitWhilePaused: waitWhilePaused,
      );
      if (localBinary == null) {
        logger.warning('Installer download failed');
        return null;
      }
      platformBinaryRelative = path.relative(localBinary, from: extractDir.path);
    } else {
      localBinary = await AppsCatalogApiClient.downloadPlatformAsset(
        assetKey: assetKey,
        platformKey: platformInfo,
        platformBinaryRelative: platformBinaryRelative,
        extractDir: extractDir,
        onProgress: (zipFrac) {
          if (zipFrac == null) {
            onProgress?.call(0.38);
          } else {
            onProgress?.call(0.06 + zipFrac.clamp(0.0, 1.0) * 0.72);
          }
        },
        waitWhilePaused: waitWhilePaused,
      );
      if (localBinary == null) {
        logger.warning('Invalid path after extracting platform package');
        return null;
      }

      platformBinaryRelative ??= await AppsCatalogPlatform.discoverPlatformBinaryRelative(
        extractDir.path,
        platformInfo,
      );
      platformBinaryRelative ??= path.relative(localBinary, from: extractDir.path);
    }

    final appJson = AppsCatalogApiClient.appJsonFromStoreDetail(
      detail,
      platformKey: platformInfo,
      platformBinaryRelative: platformBinaryRelative,
      installerDeliveryKind: deliveryKind,
    );

    if (installFolderId != resolvedId) {
      appJson['id'] = installFolderId;
      AppsCatalogLegacyIdBindings.writeCatalogIdsForLegacyUpdate(
        appJson,
        legacyLocalId: installFolderId,
        resolvedCatalogId: resolvedId,
      );
    }

    onProgress?.call(0.82);
    await pumpPause();

    final iconAssetKey = AppsCatalogApiClient.assetUrl(
      detail['iconAssetKey'] as String?,
    );

    String? installedPath;
    if (overwriteExisting) {
      final binaryRelative = platformBinaryRelative;
      if (binaryRelative == null || binaryRelative.isEmpty) {
        logger.warning('Missing platform binary relative path');
        return null;
      }
      await deleteDirectoryIfExists(stagingRoot);
      installedPath = await applyCatalogInstallToRoot(
        logger: logger,
        rootPath: stagingRoot,
        appJson: appJson,
        apiBaseUrl: apiBaseUrl,
        iconAssetKey: iconAssetKey,
        platformInfo: platformInfo,
        relativeBinaryPath: binaryRelative,
        extractDirPath: extractDir.path,
        localBinaryPath: localBinary,
        installSource: installSource,
        isNativeInstaller: isNativeInstaller,
        onProgress86: () async {
          onProgress?.call(0.86);
          await pumpPause();
        },
        onProgress96: () async {
          onProgress?.call(0.88);
          await pumpPause();
        },
      );
      if (installedPath == null) return null;

      final relativeForSwap = await resolveCatalogBinaryRelativeInRoot(
        installRoot: stagingRoot,
        platformKey: platformInfo,
        logger: logger,
      );
      if (relativeForSwap == null) {
        logger.warning(
          'Staging verification failed: cannot resolve platform binary (platform=$platformInfo staging=$stagingRoot)',
        );
        return null;
      }

      await writeTx(
        CatalogInstallTransactionPhase.ready,
        expectedInstalledRelative: relativeForSwap,
      );

      onProgress?.call(0.90);
      await pumpPause();

      final swapCallback = onBeforeDirectorySwap;
      if (swapCallback != null) {
        final stopped = await swapCallback(installFolderId);
        if (!stopped) {
          logger.warning('Overwrite install commit aborted: cannot terminate the running app $installFolderId');
          return null;
        }
      }

      await writeTx(
        CatalogInstallTransactionPhase.committing,
        expectedInstalledRelative: relativeForSwap,
      );

      installedPath = await commitCatalogStagingSwap(
        logger: logger,
        liveRoot: liveRoot,
        stagingRoot: stagingRoot,
        backupRoot: backupRoot,
        expectedInstalledRelative: relativeForSwap,
      );
      if (installedPath == null) {
        await rollbackCatalogInstallDirectories(
          logger: logger,
          liveRoot: liveRoot,
          stagingRoot: stagingRoot,
          backupRoot: backupRoot,
        );
        return null;
      }

      await writeCatalogScreenshots(
        logger: logger,
        appDirectory: liveRoot,
        storeDetail: detail,
      );

      await clearTx();
      onProgress?.call(1.0);
      return (resolvedId: installFolderId, installedPath: installedPath);
    }

    installedPath = await applyCatalogInstallToRoot(
      logger: logger,
      rootPath: liveRoot,
      appJson: appJson,
      apiBaseUrl: apiBaseUrl,
      iconAssetKey: iconAssetKey,
      platformInfo: platformInfo,
      relativeBinaryPath: platformBinaryRelative,
      extractDirPath: extractDir.path,
      localBinaryPath: localBinary,
      installSource: installSource,
      isNativeInstaller: isNativeInstaller,
      onProgress86: () async {
        onProgress?.call(0.86);
        await pumpPause();
      },
      onProgress96: () async {
        onProgress?.call(0.96);
        await pumpPause();
      },
    );
    if (installedPath == null) return null;

    await writeCatalogScreenshots(
      logger: logger,
      appDirectory: liveRoot,
      storeDetail: detail,
    );

    onProgress?.call(1.0);
    return (resolvedId: installFolderId, installedPath: installedPath);
  } catch (e, st) {
    logger.severe('App directory install failed', e, st);
    if (overwriteExisting) {
      await rollbackCatalogInstallDirectories(
        logger: logger,
        liveRoot: liveRoot,
        stagingRoot: stagingRoot,
        backupRoot: backupRoot,
      );
    }
    return null;
  } finally {
    try {
      if (tempParent != null && await tempParent.exists()) {
        await tempParent.delete(recursive: true);
      }
    } catch (_) {}
    if (overwriteExisting) {
      final phase = activeTx?.phase;
      if (phase == CatalogInstallTransactionPhase.preparing ||
          phase == CatalogInstallTransactionPhase.ready) {
        await deleteDirectoryIfExists(stagingRoot);
      }
    }
  }
}