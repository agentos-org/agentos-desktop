import 'package:get/get.dart';

import '../../../../services/apps_catalog/apps_catalog_models.dart';
import '../../../../services/apps_catalog/apps_catalog_api_client.dart';
import '../../../../services/apps_catalog/shared/apps_catalog_v2_platform.dart';
import '../../../../services/apps_catalog/shared/catalog_installer_delivery_kind.dart';
import '../data/app_store_category_catalog.dart';
import 'catalog_refresh_result.dart';

/// Agent Store API catalog: list, categories, details, icons and install validation.
abstract final class CatalogService {
  CatalogService._();

  static const int explorePageSize = 20;
  static const int categoryPreviewLimit = 4;

  static Future<CatalogRefreshResult> refreshExploreFirstPage(String baseUrl) async {
    final locale = Get.locale?.toLanguageTag();
    final featured = await AppsCatalogApiClient.fetchAppsPageV2(
      baseUrl,
      page: 1,
      pageSize: explorePageSize,
      locale: locale,
    );
    return CatalogRefreshResult(
      apps: featured.items,
      categories: const [],
      shouldEnrichReleaseNotes: false,
      explorePage: featured.page,
      exploreHasMore: featured.hasMore,
      exploreTotal: featured.total,
    );
  }

  static Future<CatalogRefreshResult> refreshCategories(String baseUrl) async {
    final apiCategories = await AppsCatalogApiClient.fetchCategoriesV2(baseUrl);
    final categories = <AppStoreCategoryDef>[];
    final mergedApps = <CatalogRemoteApp>[];
    final seenIds = <String>{};

    for (final cat in apiCategories) {
      final page = await AppsCatalogApiClient.fetchCategoryAppsPageV2(
        baseUrl,
        cat.id,
        page: 1,
        pageSize: categoryPreviewLimit,
      );
      final appIds = page.items.map((a) => a.id).toList();
      if (appIds.isEmpty) continue;
      for (final app in page.items) {
        if (seenIds.add(app.id)) mergedApps.add(app);
      }
      final showAll = page.total > categoryPreviewLimit ||
          page.hasMore ||
          appIds.length > categoryPreviewLimit;
      categories.add(
        AppStoreCategoryCatalog.buildFromApiCategory(
          cat,
          appIds,
          totalCount: page.total,
          previewHasMore: showAll,
        ),
      );
    }

    return CatalogRefreshResult(
      apps: mergedApps,
      categories: categories,
      shouldEnrichReleaseNotes: false,
    );
  }

  /// Explore + full category refresh (first screen)
  static Future<CatalogRefreshResult> refresh(String baseUrl) async {
    final explore = await refreshExploreFirstPage(baseUrl);
    final categoriesResult = await refreshCategories(baseUrl);
    final merged = _mergeAppsById([...explore.apps, ...categoriesResult.apps]);
    return CatalogRefreshResult(
      apps: merged,
      categories: categoriesResult.categories,
      shouldEnrichReleaseNotes: false,
      exploreApps: explore.apps,
      explorePage: explore.explorePage,
      exploreHasMore: explore.exploreHasMore,
      exploreTotal: explore.exploreTotal,
    );
  }

  static List<CatalogRemoteApp> _mergeAppsById(Iterable<CatalogRemoteApp> items) {
    final map = <String, CatalogRemoteApp>{};
    for (final app in items) {
      final prev = map[app.id];
      if (prev == null) {
        map[app.id] = app;
        continue;
      }
      final keepNative = prev.isNativeInstallerDelivery || app.isNativeInstallerDelivery;
      map[app.id] = app.copyWith(
        installerDeliveryKind: keepNative
            ? CatalogInstallerDeliveryKind.nativeInstaller
            : app.installerDeliveryKind,
      );
    }
    return map.values.toList();
  }

  static Future<CatalogPageResult<CatalogRemoteApp>> fetchExplorePage(
    String baseUrl, {
    required int page,
    String keyword = '',
  }) {
    final locale = Get.locale?.toLanguageTag();
    return AppsCatalogApiClient.fetchAppsPageV2(
      baseUrl,
      page: page,
      pageSize: explorePageSize,
      keyword: keyword,
      locale: locale,
    );
  }

  static Future<CatalogPageResult<CatalogRemoteApp>> fetchCategoryBrowsePage(
    String baseUrl,
    String categoryId, {
    required int page,
  }) {
    return AppsCatalogApiClient.fetchCategoryAppsPageV2(
      baseUrl,
      categoryId,
      page: page,
      pageSize: explorePageSize,
    );
  }

  static String iconUrl(CatalogRemoteApp app) {
    return AppsCatalogApiClient.catalogIconUrl(app);
  }

  static Future<CatalogRemoteApp?> fetchAppEntry(String baseUrl, String appId) {
    return AppsCatalogApiClient.fetchCatalogAppEntry(baseUrl, appId);
  }

  static Future<({Map<String, dynamic>? raw, CatalogAppDetailData? data, CatalogRemoteApp? enriched})>
      loadDetail(
    String baseUrl,
    String appId, {
    CatalogRemoteApp? baseApp,
  }) async {
    final raw = await AppsCatalogApiClient.fetchAppDetail(baseUrl, appId);
    if (raw == null) {
      return (raw: null, data: null, enriched: null);
    }
    final platformsQuery = AppsCatalogV2Platform.versionsPlatformsQuery(raw);
    final versionsPage = await AppsCatalogApiClient.fetchAppVersionsPageV2(
      baseUrl,
      appId,
      page: 1,
      pageSize: explorePageSize,
      platforms: platformsQuery,
    );
    final data = AppsCatalogApiClient.parseAppDetailData(
      raw,
      base: baseApp,
      versions: versionsPage.items,
    );
    final enriched = AppsCatalogApiClient.catalogRemoteAppFromDetail(raw, base: baseApp);
    return (raw: raw, data: data, enriched: enriched);
  }

  static Future<CatalogPageResult<CatalogAppVersionInfo>> loadVersionHistoryPage(
    String baseUrl,
    String appId, {
    required int page,
    Map<String, dynamic>? detailRaw,
  }) {
    final platforms = detailRaw != null
        ? AppsCatalogV2Platform.versionsPlatformsQuery(detailRaw)
        : AppsCatalogV2Platform.currentStorePlatform;
    return AppsCatalogApiClient.fetchAppVersionsPageV2(
      baseUrl,
      appId,
      page: page,
      pageSize: explorePageSize,
      platforms: platforms,
    );
  }

  /// "Mine / Updates" list: `releaseNotes` on the current platform entry of `platforms[]` from `GET …/v2/apps/{id}`.
  static Future<String?> releaseNotesFromAppDetail(
    String baseUrl,
    String appId,
  ) async {
    final detail = await AppsCatalogApiClient.fetchAppDetail(baseUrl, appId);
    if (detail == null) return null;
    final slice = AppsCatalogV2Platform.displayPlatformSlice(detail['platforms']);
    final fromPlatform = AppsCatalogV2Platform.releaseNotesFromSlice(slice);
    if (fromPlatform != null && fromPlatform.isNotEmpty) {
      return fromPlatform;
    }
    return AppsCatalogApiClient.catalogRemoteAppFromDetail(detail).releaseNotes;
  }

  static Future<bool> validateInstall(String baseUrl, CatalogRemoteApp app) async {
    final detail = await AppsCatalogApiClient.fetchAppDetail(baseUrl, app.id);
    if (detail == null) return false;
    if (!AppsCatalogApiClient.isSupportedOnDetail(detail, base: app)) return false;
    return AppsCatalogApiClient.platformAssetKeyFromDetail(detail) != null;
  }

  static Future<CatalogRemoteApp?> enrichRemoteAppReleaseNotes(
    String baseUrl,
    CatalogRemoteApp remote,
  ) async {
    final detail = await AppsCatalogApiClient.fetchAppDetail(baseUrl, remote.id);
    if (detail == null) return null;
    return AppsCatalogApiClient.catalogRemoteAppFromDetail(detail, base: remote);
  }

  static Future<List<CatalogStoreStatus>> fetchStoreStatuses(
    String baseUrl,
    List<String> appIds,
  ) {
    return AppsCatalogApiClient.fetchAppStatusesV2(baseUrl, appIds);
  }
}
