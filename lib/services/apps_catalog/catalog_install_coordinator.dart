import 'package:logging/logging.dart';

import '../../apps/_framework/app_info.dart';
import 'catalog_install_api.dart';
import 'catalog_install_transaction.dart';
import 'shared/apps_catalog_legacy_id_bindings.dart';

export 'shared/catalog_install_shared.dart' show applyCatalogInstallToRoot;

/// Download and install catalog apps from the Agent Store REST API.
Future<({String resolvedId, String installedPath})?> downloadAndInstallCatalogLayout({
  required Logger logger,
  required String installParentDir,
  required String apiBaseUrl,
  required String appId,
  String? catalogStorageFolder,
  String? localInstallId,
  required String? installSource,
  void Function(double progress01)? onProgress,
  Future<void> Function()? waitWhilePaused,
  bool overwriteExisting = false,
  String? catalogTransactionsDataDir,
  CatalogInstallParentKind? installParentKind,
  AppInfo? previousAppInfoForRollback,
  Future<bool> Function(String localInstallId)? onBeforeDirectorySwap,
}) {
  final resolvedLocalInstallId = (localInstallId?.trim().isNotEmpty == true)
      ? localInstallId!.trim()
      : AppsCatalogLegacyIdBindings.localInstallIdForCatalogApp(catalogId: appId);
  return downloadAndInstallCatalogLayoutFromApi(
    logger: logger,
    installParentDir: installParentDir,
    apiBaseUrl: apiBaseUrl,
    appId: appId,
    localInstallId: resolvedLocalInstallId,
    installSource: installSource,
    onProgress: onProgress,
    waitWhilePaused: waitWhilePaused,
    overwriteExisting: overwriteExisting,
    catalogTransactionsDataDir: catalogTransactionsDataDir,
    installParentKind: installParentKind,
    previousAppInfoForRollback: previousAppInfoForRollback,
    onBeforeDirectorySwap: onBeforeDirectorySwap,
  );
}