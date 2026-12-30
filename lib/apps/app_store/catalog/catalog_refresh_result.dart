import '../data/app_store_category_catalog.dart';
import '../../../../services/apps_catalog/apps_catalog_models.dart';

/// Return structure of refreshing the Agent Store catalog.
class CatalogRefreshResult {
  const CatalogRefreshResult({
    required this.apps,
    required this.categories,
    this.shouldEnrichReleaseNotes = false,
    this.exploreApps = const [],
    this.explorePage = 1,
    this.exploreHasMore = false,
    this.exploreTotal = 0,
  });

  final List<CatalogRemoteApp> apps;
  final List<AppStoreCategoryDef> categories;
  final List<CatalogRemoteApp> exploreApps;

  /// When `true`, [CatalogRemoteApp.releaseNotes] must be filled in for updatable items after the list loads.
  final bool shouldEnrichReleaseNotes;
  final int explorePage;
  final bool exploreHasMore;
  final int exploreTotal;
}
