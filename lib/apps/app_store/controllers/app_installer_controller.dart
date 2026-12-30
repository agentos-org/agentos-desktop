import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:logging/logging.dart';

import '../../../desktop/window_manager/system_provider.dart';
import '../../../services/apps_catalog/apps_catalog_config.dart';
import '../../../services/apps_catalog/apps_catalog_api_client.dart';
import '../../../services/apps_catalog/apps_catalog_models.dart';
import '../../../services/apps_catalog/shared/apps_catalog_legacy_id_bindings.dart';
import '../../../services/apps_catalog/shared/apps_catalog_version_display.dart';
import '../../../services/apps_catalog/shared/catalog_screenshot_file.dart';
import '../../../services/apps_catalog/shared/installed_catalog_metadata.dart';
import 'package:path/path.dart' as path;
import '../catalog/catalog_service.dart';
import '../../../services/system/bundled_app_service.dart';
import '../../../services/system/installed_app_service.dart';
import '../../../services/system/notification_service.dart';
import '../../../shared/logging/app_logger.dart';
import '../../_framework/app_info.dart';
import '../data/app_store_category_catalog.dart';
import '../widgets/catalog_image_lightbox.dart';

/// Left section of the app management window
enum AppManagerSection { explore, categories, myApps, updates }

/// App manager controller
class AppInstallerController extends GetxController {
  static final Logger _logger = AppLogger.appStore;

  final RxList<AppInfo> installedApps = <AppInfo>[].obs;
  final RxList<AppInfo> bundledApps = <AppInfo>[].obs;
  final RxBool isLoading = false.obs;

  /// IDs of apps currently being downloaded/installed from the app catalog (different apps may run in parallel)
  final RxList<String> catalogInstallingIds = <String>[].obs;

  /// Overall catalog install progress `0..1` (corresponds to [catalogInstallingIds])
  final RxMap<String, double> catalogInstallProgress = <String, double>{}.obs;

  /// Whether the catalog install is paused by the user
  final RxMap<String, bool> catalogInstallPaused = <String, bool>{}.obs;

  final Map<String, Completer<void>> _catalogPauseWaiters = {};

  /// When catalog overwrite is aborted during stop-process, suppress the generic install-failure toast.
  bool _catalogOverwriteStopBlocked = false;

  /// Local version snapshotted before an overwrite update starts; still used to show the updates list after uninstalling.
  final Map<String, String> _catalogUpdateSessionLocalVersions = {};

  /// Row index in [updateCandidates] when an update starts; keeps list order stable while installing.
  final Map<String, int> _catalogUpdateSessionListIndex = {};

  /// Local [AppInfo] snapshotted before a catalog install/update starts; after uninstalling, the "My" list keeps showing the row until the install ends.
  final Map<String, AppInfo> _catalogInstallSessionLocalApps = {};

  /// Corresponds to [_catalogInstallSessionLocalApps]; the original index at which it is re-inserted into [myAppsAll] after uninstalling.
  final Map<String, int> _catalogInstallSessionMyAppsIndex = {};

  /// Icon copied before the install/update starts (the sandbox icon is deleted after uninstalling, and the list still shows this path)
  final Map<String, String> _catalogInstallSessionIconCache = {};

  final Rx<AppManagerSection> selectedSection = AppManagerSection.explore.obs;

  /// Incremented after a successful local install; the "My" list listens and scrolls to that app.
  final RxInt myAppsScrollToAppTick = 0.obs;

  /// Bumped when a catalog install/overwrite replaces `icon.png` at the same path (invalidates [Image.file] cache).
  final RxMap<String, int> myAppLocalIconRevisions = <String, int>{}.obs;

  int myAppLocalIconRevision(String appId) =>
      myAppLocalIconRevisions[appId] ?? 0;

  String? _myAppsScrollToAppId;

  /// App id pending scroll-into-view (set after local install, etc.; cleared when scrolling starts).
  String? get myAppsScrollToAppId => _myAppsScrollToAppId;

  /// Take and clear the app id pending scroll-into-view.
  String? consumeMyAppsScrollToAppId() {
    final id = _myAppsScrollToAppId;
    _myAppsScrollToAppId = null;
    return id;
  }

  final RxString catalogBaseUrlApi = AppsCatalogConfig.defaultApiBaseUrl.obs;
  final RxString catalogBaseUrl = AppsCatalogConfig.defaultApiBaseUrl.obs;
  final RxList<CatalogRemoteApp> catalogApps = <CatalogRemoteApp>[].obs;
  /// Current list of the explore module (paginated)
  final RxList<CatalogRemoteApp> exploreApps = <CatalogRemoteApp>[].obs;
  final RxInt explorePage = 1.obs;
  final RxBool exploreHasMore = false.obs;
  final RxBool exploreLoadingMore = false.obs;
  final RxString exploreSearchKeyword = ''.obs;

  final RxBool catalogLoading = false.obs;
  final RxBool myAppsRefreshing = false.obs;
  final RxnString catalogError = RxnString();
  final RxList<AppStoreCategoryDef> catalogCategories =
      <AppStoreCategoryDef>[].obs;

  final RxMap<String, CatalogStoreStatus> catalogStoreStatuses =
      <String, CatalogStoreStatus>{}.obs;
  final RxnString catalogStoreStatusesError = RxnString();

  /// My / Updates list: `releaseNotes` from the platform slice of `GET …/v2/apps/{id}`.
  final RxMap<String, String> catalogUpdateReleaseNotes = <String, String>{}.obs;

  /// Browsing state of a category's "View all"
  final Rxn<AppStoreCategoryDef> categoryBrowseCategory = Rxn<AppStoreCategoryDef>();
  final RxList<CatalogRemoteApp> categoryBrowseApps = <CatalogRemoteApp>[].obs;
  final RxInt categoryBrowsePage = 1.obs;
  final RxBool categoryBrowseHasMore = false.obs;
  final RxBool categoryBrowseLoading = false.obs;
  final RxBool categoryBrowseLoadingMore = false.obs;
  final RxnString categoryBrowseError = RxnString();

  final RxList<CatalogAppVersionInfo> catalogVersionHistoryItems =
      <CatalogAppVersionInfo>[].obs;
  final RxInt catalogVersionHistoryPage = 1.obs;
  final RxBool catalogVersionHistoryHasMore = false.obs;
  final RxBool catalogVersionHistoryLoading = false.obs;
  final RxBool catalogVersionHistoryLoadingMore = false.obs;
  Map<String, dynamic>? _catalogDetailRawForVersions;

  /// Catalog app details (shown full-screen in the main content area)
  final Rxn<CatalogRemoteApp> catalogDetailApp = Rxn<CatalogRemoteApp>();
  final Rxn<CatalogAppDetailData> catalogDetailData =
      Rxn<CatalogAppDetailData>();
  final RxBool catalogDetailLoading = false.obs;

  /// Fill in the icon from the local [AppInfo] for the "My" detail (when the catalog does not include it or the user changed the description)
  final Rxn<AppInfo> catalogDetailLocalApp = Rxn<AppInfo>();
  final Rxn<AppManagerSection> catalogDetailOpenedFrom =
      Rxn<AppManagerSection>();
  final RxnString catalogDetailVersionLine = RxnString();
  final RxnString catalogDetailSubtitle = RxnString();
  final RxnString catalogDetailForcePrimaryLabel = RxnString();

  /// Detail hero pill: raw category from `app.json` when installed.
  final RxnString catalogDetailHeroCategoryRaw = RxnString();

  /// Whether the "version history" side panel inside the details is open
  final RxBool catalogVersionHistoryVisible = false.obs;

  /// Screenshot preview overlay inside the details (fills the detail main area without covering the whole desktop)
  final Rxn<CatalogLightboxSession> catalogLightbox =
      Rxn<CatalogLightboxSession>();

  String? _pendingInstallPath;
  AppInfo? _pendingExistingApp;

  CatalogRemoteApp? _pendingCatalogApp;
  bool _pendingCatalogOverwrite = false;

  AppInfo? _recentlyInstalledApp;

  /// After a local install: scroll the "My" list to the new app, then pop up the description editor.
  AppInfo? _pendingPostInstallEditDescription;

  bool _catalogRemoteInFlight = false;
  bool _exploreRemoteInFlight = false;
  bool _myAppsSectionRefreshInFlight = false;
  bool _headerCatalogRefreshInFlight = false;
  int _exploreSearchRequestId = 0;
  Timer? _exploreSearchDebounce;

  @override
  void onClose() {
    _exploreSearchDebounce?.cancel();
    super.onClose();
  }

  @override
  void onInit() {
    super.onInit();
    _loadApps();

    InstalledAppService.instance.appsStream.listen((apps) {
      installedApps.assignAll(apps);
    });

    BundledAppService.instance.appsStream.listen((apps) {
      bundledApps.assignAll(apps);
    });

    // Fetch the catalog only after the first frame, to avoid Rx having already switched back to non-loading before Obx subscribed, leaving the UI spinning forever
    SchedulerBinding.instance.addPostFrameCallback((_) {
      unawaited(_initCatalogUrlThenRefresh());
    });
  }

  Future<void> _initCatalogUrlThenRefresh() async {
    await _initCatalogUrl();
    await _refreshCatalogThenUpdateReleaseNotes();
  }

  Future<void> _initCatalogUrl() async {
    await AppsCatalogConfig.instance.initialize();
    _syncCatalogConfigFromService();
  }

  void _syncCatalogConfigFromService() {
    final cfg = AppsCatalogConfig.instance;
    catalogBaseUrlApi.value = cfg.baseUrlApi;
    catalogBaseUrl.value = cfg.baseUrl;
  }

  Future<void> saveCatalogSettings({required String baseUrlApi}) async {
    await AppsCatalogConfig.instance.saveSettings(baseUrlApi: baseUrlApi);
    _syncCatalogConfigFromService();
    await refreshCatalog();
  }

  /// Sync and refresh the catalog after [AppsCatalogConfig] is modified externally (such as the hidden system settings page).
  Future<void> applyExternalCatalogConfig() async {
    await AppsCatalogConfig.instance.initialize();
    _syncCatalogConfigFromService();
    await refreshCatalog();
  }

  void selectSection(AppManagerSection section) {
    closeCatalogDetail();
    selectedSection.value = section;
    switch (section) {
      case AppManagerSection.myApps:
      case AppManagerSection.updates:
        break;
      case AppManagerSection.explore:
      case AppManagerSection.categories:
        if (exploreApps.isEmpty && catalogCategories.isEmpty && !_catalogRemoteInFlight) {
          unawaited(_refreshCatalogRemote());
        }
        break;
    }
  }

  void openCatalogDetail(
    CatalogRemoteApp app, {
    required AppManagerSection openedFrom,
    AppInfo? detailLocalApp,
    String? versionCompareLine,
    String? subtitle,
    String? forcePrimaryLabel,
  }) {
    catalogDetailLocalApp.value =
        detailLocalApp ?? _findLocalByCatalogId(app.id);
    catalogDetailApp.value = app;
    catalogDetailData.value = null;
    catalogDetailOpenedFrom.value = openedFrom;
    catalogDetailVersionLine.value = versionCompareLine;
    catalogDetailSubtitle.value = subtitle;
    catalogDetailForcePrimaryLabel.value = forcePrimaryLabel;
    catalogVersionHistoryVisible.value = false;
    catalogLightbox.value = null;
    catalogDetailData.value = null;
    final resolvedLocal = catalogDetailLocalApp.value;
    if (openedFrom == AppManagerSection.myApps && resolvedLocal != null) {
      unawaited(_prefillCatalogDetailFromLocal(resolvedLocal, app));
    }
    final skipStoreDetail =
        resolvedLocal != null && localAppIsDelisted(resolvedLocal);
    if (skipStoreDetail) {
      unawaited(_prefillCatalogDetailFromLocal(resolvedLocal, app));
      catalogDetailLoading.value = false;
    } else {
      unawaited(_loadCatalogDetail(app.id));
    }
  }

  /// Open the details through the `agentos://agent-store/apps/{id}` deep link.
  Future<void> openCatalogDetailByDeepLink(String appId) async {
    final id = appId.trim();
    if (id.isEmpty) return;

    selectSection(AppManagerSection.explore);

    var app = catalogAppById(id);
    if (app == null && catalogApps.isEmpty && !catalogLoading.value) {
      await refreshCatalog();
      app = catalogAppById(id);
    }
    if (app == null && catalogLoading.value) {
      for (var i = 0; i < 120 && catalogLoading.value; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      app = catalogAppById(id);
    }
    if (app == null) {
      app = await CatalogService.fetchAppEntry(catalogBaseUrl.value, id);
    }
    if (app == null) {
      _logger.warning('[AppInstaller] Deep-link app not found: $id');
      return;
    }

    openCatalogDetail(app, openedFrom: AppManagerSection.explore);
  }

  void openCatalogVersionHistory() {
    final appId = catalogDetailApp.value?.id;
    if (appId == null || appId.isEmpty) return;
    catalogVersionHistoryVisible.value = true;
    unawaited(_loadVersionHistoryPage(appId, reset: true));
  }

  Future<void> refreshCatalogVersionHistory() async {
    final appId = catalogDetailApp.value?.id;
    if (appId == null || appId.isEmpty) return;
    await _loadVersionHistoryPage(appId, reset: true);
  }

  Future<void> loadMoreCatalogVersionHistory() async {
    final appId = catalogDetailApp.value?.id;
    if (appId == null ||
        appId.isEmpty ||
        !catalogVersionHistoryHasMore.value ||
        catalogVersionHistoryLoadingMore.value) {
      return;
    }
    await _loadVersionHistoryPage(appId, reset: false);
  }

  Future<void> _loadVersionHistoryPage(String appId, {required bool reset}) async {
    if (reset) {
      catalogVersionHistoryLoading.value = true;
      catalogVersionHistoryPage.value = 1;
    } else {
      catalogVersionHistoryLoadingMore.value = true;
    }
    try {
      final page = reset ? 1 : catalogVersionHistoryPage.value + 1;
      final result = await CatalogService.loadVersionHistoryPage(
        catalogBaseUrl.value,
        appId,
        page: page,
        detailRaw: _catalogDetailRawForVersions,
      );
      if (catalogDetailApp.value?.id != appId) return;
      if (reset) {
        catalogVersionHistoryItems.assignAll(result.items);
      } else {
        final merged = <String, CatalogAppVersionInfo>{};
        for (final v in catalogVersionHistoryItems) {
          merged[v.id.isNotEmpty ? v.id : '${v.version}-${v.createdAt}'] = v;
        }
        for (final v in result.items) {
          merged[v.id.isNotEmpty ? v.id : '${v.version}-${v.createdAt}'] = v;
        }
        catalogVersionHistoryItems.assignAll(merged.values);
      }
      catalogVersionHistoryPage.value = result.page;
      catalogVersionHistoryHasMore.value = result.hasMore;
    } catch (e) {
      _logger.warning('[AppInstaller] Failed to load version history: $e');
    } finally {
      catalogVersionHistoryLoading.value = false;
      catalogVersionHistoryLoadingMore.value = false;
    }
  }

  void closeCatalogVersionHistory() {
    catalogVersionHistoryVisible.value = false;
    catalogVersionHistoryItems.clear();
    catalogVersionHistoryPage.value = 1;
    catalogVersionHistoryHasMore.value = false;
  }

  void openCatalogLightbox({
    required List<CatalogLightboxImage> images,
    required String appName,
    int initialIndex = 0,
  }) {
    final valid = images.where((e) => e.isValid).toList();
    if (valid.isEmpty) return;
    catalogLightbox.value = CatalogLightboxSession(
      images: valid,
      initialIndex: initialIndex.clamp(0, valid.length - 1),
      appName: appName.trim().isEmpty ? '—' : appName.trim(),
    );
  }

  void closeCatalogLightbox() {
    catalogLightbox.value = null;
  }

  void closeCatalogDetail() {
    catalogDetailApp.value = null;
    catalogDetailData.value = null;
    catalogDetailLoading.value = false;
    catalogDetailLocalApp.value = null;
    catalogDetailOpenedFrom.value = null;
    catalogDetailVersionLine.value = null;
    catalogDetailSubtitle.value = null;
    catalogDetailForcePrimaryLabel.value = null;
    catalogDetailHeroCategoryRaw.value = null;
    catalogVersionHistoryVisible.value = false;
    catalogLightbox.value = null;
  }

  Future<void> _loadCatalogDetail(String appId) async {
    catalogDetailLoading.value = true;
    try {
      final app = catalogDetailApp.value;
      final base = catalogBaseUrl.value;
      final loaded =
          await CatalogService.loadDetail(base, appId, baseApp: app);
      if (catalogDetailApp.value?.id != appId) return;
      final local = catalogDetailLocalApp.value ?? _findLocalByCatalogId(appId);
      if (local != null && localAppIsDelisted(local)) {
        return;
      }
      _catalogDetailRawForVersions = loaded.raw;
      if (local != null) {
        final root = await resolveCatalogLayoutRoot(local);
        if (root != null) {
          final localMeta =
              await InstalledCatalogMetadata.readFromAppDirectory(root);
          catalogDetailHeroCategoryRaw.value = localMeta.categoryName;
        }
      } else {
        catalogDetailHeroCategoryRaw.value = null;
      }
      if (loaded.data != null) {
        catalogDetailData.value = loaded.data;
      }
      if (loaded.enriched != null) {
        catalogDetailApp.value = loaded.enriched;
      }
      if (catalogVersionHistoryVisible.value) {
        unawaited(_loadVersionHistoryPage(appId, reset: true));
      }
    } catch (e) {
      _logger.warning('[AppInstaller] Failed to load details: $e');
    } finally {
      if (catalogDetailApp.value?.id == appId) {
        catalogDetailLoading.value = false;
      }
    }
  }

  /// Primary button on the detail page (install / update / open)
  Future<bool> runCatalogDetailPrimary() async {
    final app = catalogDetailApp.value;
    final from = catalogDetailOpenedFrom.value;
    if (app == null || from == null) return false;

    switch (from) {
      case AppManagerSection.explore:
      case AppManagerSection.categories:
        return _detailPrimaryExploreOrCategory(app);
      case AppManagerSection.updates:
        final key = catalogDetailActionKey(app);
        if (key == 'installed') {
          await _openLocalCatalogApp(app);
          return false;
        }
        return _detailPrimaryUpdate(app);
      case AppManagerSection.myApps:
        final myAppsKey = catalogDetailActionKey(app);
        if (myAppsKey == 'update') {
          final local =
              catalogDetailLocalApp.value ?? _findLocalByCatalogId(app.id);
          final remote = local != null
              ? (catalogUpdateRemoteForLocal(local) ??
                  catalogAppById(app.id) ??
                  app)
              : app;
          return installFromCatalog(remote, autoConfirmOverwrite: true);
        }
        await _openLocalCatalogApp(app);
        return false;
    }
  }

  Future<bool> _detailPrimaryExploreOrCategory(CatalogRemoteApp app) async {
    final key = exploreActionKey(app);
    if (key == 'unsupported_install') return false;
    if (key == 'installed') {
      await _openLocalCatalogApp(app);
      return false;
    }
    return installFromCatalog(
      app,
      autoConfirmOverwrite: key == 'update',
    );
  }

  Future<bool> _detailPrimaryUpdate(CatalogRemoteApp app) async {
    return installFromCatalog(app, autoConfirmOverwrite: true);
  }

  Future<void> _openLocalCatalogApp(CatalogRemoteApp app) async {
    final local = _findLocalByCatalogId(app.id);
    if (local == null) return;
    await openApp(local);
  }

  /// "Mine" list display name: local install metadata only (`AppInfo` / `app.json`); the newly delivered store [chineseAlias] is not used.
  String myAppName(AppInfo local) {
    final display = catalogDetailLocalOnlyDisplayName(local).trim();
    if (display.isNotEmpty) return display;
    final fallback = local.name.trim();
    return fallback.isNotEmpty ? fallback : local.id;
  }

  /// "Mine" list description: only the bilingual fields of the local `AppInfo` / `app.json`; no store copy is filled in.
  String myAppDescription(AppInfo local) {
    final locale = Get.locale?.toLanguageTag() ?? 'zh';
    final short = local.description?.trim();
    return catalogDescriptionForLocale(
      locale,
      chineseDescription: local.chineseDescription,
      englishDescription: local.englishDescription,
      shortDescription: (short != null && short.isNotEmpty) ? short : null,
    );
  }

  /// "My" list item: open the catalog detail side panel (catalog metadata first; icon/description follow the local [AppInfo])
  void openMyAppDetail(AppInfo local) {
    final remote = catalogAppById(local.id);
    final resolvedDescription = myAppDescription(local);
    final detailApp = remote != null
        ? CatalogRemoteApp(
            catalogStorageFolder: remote.catalogStorageFolder,
            id: remote.id,
            name: remote.name,
            chineseAlias: remote.chineseAlias,
            version: local.version ?? remote.version,
            description: resolvedDescription.isNotEmpty
                ? resolvedDescription
                : remote.description,
            shortDescription: remote.shortDescription,
            chineseDescription:
                local.chineseDescription ?? remote.chineseDescription,
            englishDescription:
                local.englishDescription ?? remote.englishDescription,
            platformBinaryRelative: remote.platformBinaryRelative,
            platformSupported: remote.platformSupported,
            minSupportedOSVersion: remote.minSupportedOSVersion,
            supportedOnThisPlatform: remote.supportedOnThisPlatform,
          )
        : CatalogRemoteApp(
            catalogStorageFolder: local.id,
            id: local.id,
            name: local.name,
            version: local.version ?? '1.0.0',
            description: resolvedDescription,
            chineseDescription: local.chineseDescription,
            englishDescription: local.englishDescription,
            platformBinaryRelative: null,
            platformSupported: false,
            supportedOnThisPlatform: false,
          );
    openCatalogDetail(
      detailApp,
      openedFrom: AppManagerSection.myApps,
      detailLocalApp: local,
    );
  }

  /// Return the apps present in the catalog in the order of the given ids (used for the "category" grouped display)
  List<CatalogRemoteApp> catalogAppsOrderedByIds(List<String> ids) {
    final out = <CatalogRemoteApp>[];
    for (final id in ids) {
      for (final a in catalogApps) {
        if (a.id == id) {
          out.add(a);
          break;
        }
      }
    }
    return out;
  }

  CatalogRemoteApp? catalogAppById(String id) {
    for (final a in catalogApps) {
      if (a.id == id) return a;
    }
    final boundCatalogId = AppsCatalogLegacyIdBindings.catalogIdForLegacy(id);
    if (boundCatalogId != null) {
      for (final a in catalogApps) {
        if (a.id == boundCatalogId) return a;
      }
    }
    return null;
  }

  /// Lightweight sync of the metadata (version/name, etc.) of locally installed apps, without triggering a remote catalog request.
  Future<void> refreshLocalAppsMetadata() async {
    await Future.wait([
      BundledAppService.instance.reloadSandboxMetadataFromDisk(),
      InstalledAppService.instance.reloadSandboxMetadataFromDisk(),
    ]);
  }

  /// After install/update: re-read the sandbox [catalogAppId] and fetch statuses ("My" details and the delisted tag).
  Future<void> refreshMyAppsStoreStatuses() async {
    await refreshLocalAppsMetadata();
    _loadApps();
    await _syncCatalogStoreStatuses();
  }

  /// "My" page refresh helper: local metadata only (no remote catalog / store status).
  Future<void> refreshMyAppsSection() async {
    if (_myAppsSectionRefreshInFlight) return;
    _myAppsSectionRefreshInFlight = true;
    myAppsRefreshing.value = true;
    try {
      await refreshLocalAppsMetadata();
      _loadApps();
    } finally {
      myAppsRefreshing.value = false;
      _myAppsSectionRefreshInFlight = false;
    }
  }

  /// Same as the header refresh button (catalog + update release notes for updatable apps).
  Future<void> refreshUpdatesSection() async {
    await refreshCatalogFromHeader();
  }

  String? updateReleaseNotesForCatalogApp(String appId) {
    final notes = catalogUpdateReleaseNotes[appId]?.trim();
    return notes != null && notes.isNotEmpty ? notes : null;
  }

  /// Fetch app detail for one updatable row and read the current platform `releaseNotes`.
  Future<void> refreshUpdateReleaseNotesForApp(String appId) async {
    final id = appId.trim();
    if (id.isEmpty) return;

    try {
      final notes = await CatalogService.releaseNotesFromAppDetail(
        catalogBaseUrl.value,
        id,
      );
      if (notes != null && notes.trim().isNotEmpty) {
        catalogUpdateReleaseNotes[id] = notes.trim();
      } else {
        catalogUpdateReleaseNotes.remove(id);
      }
      catalogUpdateReleaseNotes.refresh();
    } catch (e) {
      _logger.warning('[AppInstaller] Failed to fetch release notes ($id): $e');
    }
  }

  /// Fetch update release notes from app detail for all current updatable rows.
  Future<void> refreshUpdateCandidatesReleaseNotes() async {
    final rows = updateCandidates;
    if (rows.isEmpty) return;
    for (final row in rows) {
      await refreshUpdateReleaseNotesForApp(row.remote.id);
    }
  }

  /// Full refresh: local metadata + remote catalog (manual refresh button, initialization, after install, etc.).
  Future<void> refreshCatalog() async {
    await refreshLocalAppsMetadata();
    await _refreshCatalogRemote();
  }

  /// App launch and header refresh: remote catalog, then app detail release notes for [updateCandidates] only.
  Future<void> _refreshCatalogThenUpdateReleaseNotes() async {
    await refreshCatalog();
    await refreshUpdateCandidatesReleaseNotes();
  }

  /// Title bar refresh on Explore / Categories / My / Updates — same as app launch.
  Future<void> refreshCatalogFromHeader() async {
    if (_headerCatalogRefreshInFlight) return;
    _headerCatalogRefreshInFlight = true;
    final trackMySpinner = selectedSection.value == AppManagerSection.myApps;
    if (trackMySpinner) {
      myAppsRefreshing.value = true;
    }
    try {
      await _refreshCatalogThenUpdateReleaseNotes();
    } finally {
      if (trackMySpinner) {
        myAppsRefreshing.value = false;
      }
      _headerCatalogRefreshInFlight = false;
    }
  }

  /// Explore page: reload from the first page (including the current search term)
  Future<void> refreshExploreCatalog() async {
    exploreSearchKeyword.value = exploreSearchKeyword.value;
    await _loadExplorePage(reset: true);
  }

  void scheduleExploreSearch(String keyword) {
    _exploreSearchDebounce?.cancel();
    _exploreSearchDebounce = Timer(const Duration(milliseconds: 300), () {
      exploreSearchKeyword.value = keyword.trim();
      unawaited(_loadExplorePage(reset: true));
    });
  }

  Future<void> loadMoreExploreCatalog() async {
    if (!exploreHasMore.value || exploreLoadingMore.value || _exploreRemoteInFlight) {
      return;
    }
    await _loadExplorePage(reset: false);
  }

  Future<void> _loadExplorePage({required bool reset}) async {
    if (_exploreRemoteInFlight) return;
    _exploreRemoteInFlight = true;
    final requestId = ++_exploreSearchRequestId;
    if (reset) {
      catalogLoading.value = exploreApps.isEmpty;
      catalogError.value = null;
    } else {
      exploreLoadingMore.value = true;
    }
    try {
      final page = reset ? 1 : explorePage.value + 1;
      final result = await CatalogService.fetchExplorePage(
        catalogBaseUrl.value,
        page: page,
        keyword: exploreSearchKeyword.value,
      );
      if (requestId != _exploreSearchRequestId) return;
      if (reset) {
        exploreApps.assignAll(result.items);
      } else {
        _mergeCatalogAppsInto(result.items, exploreApps);
      }
      explorePage.value = result.page;
      exploreHasMore.value = result.hasMore;
      _mergeCatalogAppsInto(result.items, catalogApps);
    } catch (e) {
      if (requestId != _exploreSearchRequestId) return;
      _logger.warning('[AppInstaller] Failed to load the explore list: $e');
      if (reset) {
        exploreApps.clear();
        catalogError.value = e.toString();
      }
    } finally {
      if (requestId == _exploreSearchRequestId) {
        _exploreRemoteInFlight = false;
        catalogLoading.value = false;
        exploreLoadingMore.value = false;
        exploreApps.refresh();
        catalogApps.refresh();
        update();
      }
    }
  }

  void _mergeCatalogAppsInto(
    Iterable<CatalogRemoteApp> incoming,
    RxList<CatalogRemoteApp> target,
  ) {
    final map = {for (final a in target) a.id: a};
    for (final app in incoming) {
      map[app.id] = app;
    }
    target.assignAll(map.values);
  }

  Future<void> _refreshCatalogRemote() async {
    if (_catalogRemoteInFlight) return;
    _catalogRemoteInFlight = true;
    catalogLoading.value = true;
    catalogError.value = null;
    try {
      final base = catalogBaseUrl.value;
      exploreSearchKeyword.value = '';
      final result = await CatalogService.refresh(base);
      exploreApps.assignAll(result.exploreApps);
      explorePage.value = result.explorePage;
      exploreHasMore.value = result.exploreHasMore;

      _mergeCatalogAppsInto(result.apps, catalogApps);
      catalogCategories.assignAll(result.categories);
      await _syncCatalogStoreStatuses();
    } catch (e) {
      _logger.warning('[AppInstaller] Failed to load the catalog: $e');
      catalogApps.clear();
      exploreApps.clear();
      catalogError.value = e.toString();
      catalogCategories.clear();
    } finally {
      _catalogRemoteInFlight = false;
      catalogLoading.value = false;
      catalogApps.refresh();
      exploreApps.refresh();
      update();
    }
  }

  Future<void> _syncCatalogStoreStatuses() async {
    final ids = <String>[];
    for (final app in myAppsAll) {
      final id = _numericCatalogAppId(app);
      if (id != null) ids.add(id);
    }
    if (ids.isEmpty) {
      catalogStoreStatuses.clear();
      return;
    }
    try {
      final rows = await CatalogService.fetchStoreStatuses(catalogBaseUrl.value, ids);
      final next = <String, CatalogStoreStatus>{};
      for (final row in rows) {
        if (row.id.isNotEmpty) next[row.id] = row;
      }
      catalogStoreStatuses.assignAll(next);
      catalogStoreStatusesError.value = null;
      _applyStoreStatusesToCatalogApps();
    } catch (e) {
      catalogStoreStatusesError.value = e.toString();
      _logger.warning('[AppInstaller] Failed to sync store state: $e');
    }
  }

  void _applyStoreStatusesToCatalogApps() {
    for (var i = 0; i < catalogApps.length; i++) {
      final remote = catalogApps[i];
      final updated = _remoteWithStoreStatus(remote);
      if (updated.version != remote.version) {
        catalogApps[i] = updated;
      }
    }
    for (var i = 0; i < exploreApps.length; i++) {
      final remote = exploreApps[i];
      final updated = _remoteWithStoreStatus(remote);
      if (updated.version != remote.version) {
        exploreApps[i] = updated;
      }
    }
    catalogApps.refresh();
    exploreApps.refresh();
  }

  CatalogRemoteApp _remoteWithStoreStatus(CatalogRemoteApp remote) {
    final status = catalogStoreStatuses[remote.id];
    if (status == null || !status.isPublished || status.latestVersion == null) {
      return remote;
    }
    final lv = status.latestVersion!.trim();
    if (lv.isEmpty) return remote;
    return remote.copyWith(version: lv);
  }

  String? _numericCatalogAppId(AppInfo local) {
    return AppsCatalogLegacyIdBindings.catalogIdForStoreStatus(
      localAppId: local.id,
      storedCatalogAppId: local.catalogAppId,
      storedCatalogAppIdDebug: local.catalogAppIdDebug,
    );
  }

  /// Apps that took part in the statuses query: only [CatalogStoreStatus.isPublished] counts as listed.
  bool localAppIsDelisted(AppInfo local) {
    final id = _numericCatalogAppId(local);
    if (id == null) return false;
    final row = catalogStoreStatuses[id];
    if (row == null) return false;
    return !row.isPublished;
  }

  bool canOpenMyAppDetail(AppInfo local) {
    return _numericCatalogAppId(local) != null;
  }

  bool _catalogDetailDelistedFromMy(AppInfo? detailLocalApp) {
    if (catalogDetailOpenedFrom.value != AppManagerSection.myApps) {
      return false;
    }
    if (detailLocalApp == null) return false;
    return localAppIsDelisted(detailLocalApp);
  }

  /// Details of delisted apps in "My": local cache only, no store detail request.
  bool catalogDetailIsDelistedFromMy() {
    return _catalogDetailDelistedFromMy(catalogDetailLocalApp.value);
  }

  /// Details footer info area: delisted local apps use `app.json`, listed apps use the store API data.
  bool catalogDetailBottomUsesLocalMetadata() {
    final appId = catalogDetailApp.value?.id;
    if (appId == null || appId.isEmpty) return false;
    final local = catalogDetailLocalApp.value ?? _findLocalByCatalogId(appId);
    return local != null && localAppIsDelisted(local);
  }

  /// Details top category/version tags: local metadata when entered from "Mine" / "Updates", store data for Explore / Categories.
  bool catalogDetailHeroPrefersLocalMetadata() {
    final from = catalogDetailOpenedFrom.value;
    return from == AppManagerSection.myApps ||
        from == AppManagerSection.updates;
  }

  /// Store name shown in the details title area (consistent with the details page hero).
  String catalogDetailCatalogDisplayName(
    CatalogRemoteApp app, {
    CatalogAppDetailData? data,
    String? localeCode,
  }) {
    final locale = localeCode ?? Get.locale?.toLanguageTag() ?? 'zh';
    final fromDetail = data?.nameForLocale(locale).trim() ?? '';
    if (fromDetail.isNotEmpty) return fromDetail;
    final fromApp = app.nameForLocale(locale).trim();
    if (fromApp.isNotEmpty) return fromApp;
    return (data?.name ?? app.name).trim();
  }

  /// Display name based on local install metadata (`AppInfo` / `app.json`) only, without merging the newly delivered store Chinese alias.
  String catalogDetailLocalOnlyDisplayName(
    AppInfo local, {
    String? localeCode,
  }) {
    final locale = localeCode ?? Get.locale?.toLanguageTag() ?? 'zh';
    final primary = local.name.trim();
    if (primary.isEmpty) return '';
    return catalogNameForLocale(
      locale,
      name: primary,
      chineseAlias: local.chineseAlias,
    );
  }

  /// Returns the banner text (the original local name, e.g. the English name when only English is available) when entered from "Mine" / "Updates" and the store name differs from the local display name.
  String? catalogDetailFormerLocalNameBanner(
    CatalogRemoteApp app, {
    CatalogAppDetailData? data,
  }) {
    if (!catalogDetailHeroPrefersLocalMetadata()) return null;
    final local = catalogDetailLocalApp.value ?? _findLocalByCatalogId(app.id);
    if (local == null) return null;
    final locale = Get.locale?.toLanguageTag() ?? 'zh';
    final catalogName =
        catalogDetailCatalogDisplayName(app, data: data, localeCode: locale);
    if (catalogName.isEmpty) return null;
    final localName =
        catalogDetailLocalOnlyDisplayName(local, localeCode: locale).trim();
    if (localName.isEmpty || localName == catalogName) return null;
    return 'appsCatalogDetailFormerNameBanner'.trParams({'name': localName});
  }

  String? catalogRemoteLatestVersion(CatalogRemoteApp app) {
    final status = catalogStoreStatuses[app.id];
    if (status != null && status.isPublished && status.latestVersion != null) {
      final v = status.latestVersion!.trim();
      if (v.isNotEmpty) return v;
    }
    return app.version;
  }

  void openCategoryBrowse(AppStoreCategoryDef category) {
    categoryBrowseCategory.value = category;
    categoryBrowseApps.clear();
    categoryBrowsePage.value = 1;
    categoryBrowseHasMore.value = true;
    categoryBrowseError.value = null;
    unawaited(_loadCategoryBrowsePage(reset: true));
  }

  void closeCategoryBrowse() {
    categoryBrowseCategory.value = null;
    categoryBrowseApps.clear();
    categoryBrowseError.value = null;
  }

  Future<void> refreshCategoryBrowse() async {
    await _loadCategoryBrowsePage(reset: true);
  }

  Future<void> loadMoreCategoryBrowse() async {
    if (!categoryBrowseHasMore.value ||
        categoryBrowseLoadingMore.value ||
        categoryBrowseLoading.value) {
      return;
    }
    await _loadCategoryBrowsePage(reset: false);
  }

  Future<void> _loadCategoryBrowsePage({required bool reset}) async {
    final cat = categoryBrowseCategory.value;
    if (cat == null) return;
    if (reset) {
      categoryBrowseLoading.value = true;
      categoryBrowseError.value = null;
    } else {
      categoryBrowseLoadingMore.value = true;
    }
    try {
      final page = reset ? 1 : categoryBrowsePage.value + 1;
      final result = await CatalogService.fetchCategoryBrowsePage(
        catalogBaseUrl.value,
        cat.sectionId,
        page: page,
      );
      if (categoryBrowseCategory.value?.sectionId != cat.sectionId) return;
      if (reset) {
        categoryBrowseApps.assignAll(result.items);
      } else {
        _mergeCatalogAppsInto(result.items, categoryBrowseApps);
      }
      categoryBrowsePage.value = result.page;
      categoryBrowseHasMore.value = result.hasMore;
      _mergeCatalogAppsInto(result.items, catalogApps);
    } catch (e) {
      categoryBrowseError.value = e.toString();
    } finally {
      categoryBrowseLoading.value = false;
      categoryBrowseLoadingMore.value = false;
      categoryBrowseApps.refresh();
    }
  }

  /// Only re-fetch and replace the row with the matching id in `catalogApps` / `exploreApps`
  Future<void> refreshCatalogEntryById(String appId) async {
    final id = appId.trim();
    if (id.isEmpty) return;
    try {
      final updated =
          await CatalogService.fetchAppEntry(catalogBaseUrl.value, id);
      if (updated == null) return;
      var touched = false;
      final i = catalogApps.indexWhere((a) => a.id == id);
      if (i >= 0) {
        catalogApps[i] = updated;
        touched = true;
      } else {
        _mergeCatalogAppsInto([updated], catalogApps);
        touched = true;
      }
      final ei = exploreApps.indexWhere((a) => a.id == id);
      if (ei >= 0) {
        exploreApps[ei] = updated;
        touched = true;
      }
      if (catalogDetailApp.value?.id == id) {
        catalogDetailApp.value = updated;
        touched = true;
      }
      if (touched) {
        catalogApps.refresh();
        exploreApps.refresh();
        update();
      }
    } catch (e) {
      _logger.warning('[AppInstaller] Failed to refresh a single catalog entry: $e');
    }
  }

  /// After install/update: refresh Categories page `appIds` groupings (explore card category labels depend on this).
  Future<void> refreshCatalogCategoriesRemote() async {
    try {
      final result =
          await CatalogService.refreshCategories(catalogBaseUrl.value);
      catalogCategories.assignAll(result.categories);
      _mergeCatalogAppsInto(result.apps, catalogApps);
      _mergeCatalogAppsInto(result.apps, exploreApps);
      catalogCategories.refresh();
      catalogApps.refresh();
      exploreApps.refresh();
      update();
    } catch (e) {
      _logger.warning('[AppInstaller] Failed to refresh the category catalog: $e');
    }
  }

  /// If a locally installed app has the same id as an entry in the catalog, refresh only those rows
  Future<void> refreshCatalogEntriesForAppId(String appId) async {
    if (appId.isEmpty) return;
    await refreshCatalogEntryById(appId);
    final catalogId = AppsCatalogLegacyIdBindings.catalogIdForLegacy(appId);
    if (catalogId != null && catalogId != appId) {
      await refreshCatalogEntryById(catalogId);
    }
  }

  String catalogIconUrlFor(CatalogRemoteApp app) {
    return CatalogService.iconUrl(app);
  }

  /// "My" list item: CDN fallback when the sandbox icon of a catalog app is unavailable.
  String? myAppCatalogIconUrl(AppInfo local) {
    final catalogId = _numericCatalogAppId(local);
    if (catalogId == null) return null;
    final remote = catalogAppById(catalogId);
    if (remote == null) return null;
    final url = catalogIconUrlFor(remote).trim();
    return url.isEmpty ? null : url;
  }

  /// Local icon cached during a catalog install session (still valid after an overwrite update uninstalls).
  String? catalogInstallSessionIconPath(String catalogAppId) =>
      _catalogInstallSessionIconCache[catalogAppId];

  Future<void> _invalidateMyAppListIconCache(AppInfo installed) async {
    final paths = <String>{};
    final recorded = installed.imagePath?.trim();
    if (recorded != null && recorded.isNotEmpty) {
      paths.add(recorded);
    }
    final roots = <String?>[
      await InstalledAppService.instance.resolveLayoutRoot(installed.id),
      await BundledAppService.instance.resolveLayoutRoot(installed.id),
    ];
    for (final root in roots) {
      if (root == null || root.isEmpty) continue;
      paths.add(path.join(root, 'icon.png'));
    }
    for (final p in paths) {
      try {
        final file = File(p);
        if (await file.exists()) {
          await FileImage(file).evict();
        }
      } catch (e) {
        _logger.fine('Failed to clear the app list icon cache ($p): $e');
      }
    }
    final prev = myAppLocalIconRevisions[installed.id] ?? 0;
    myAppLocalIconRevisions[installed.id] = prev + 1;
    myAppLocalIconRevisions.refresh();
  }

  void _loadApps() {
    installedApps.assignAll(InstalledAppService.instance.installedApps);
    bundledApps.assignAll(BundledAppService.instance.bundledApps);
  }

  bool get hasAnyApps => bundledApps.isNotEmpty || installedApps.isNotEmpty;

  bool isCatalogAppInstalling(String appId) =>
      catalogInstallingIds.contains(appId);

  void _stashCatalogInstallSessionIcon(String catalogAppId, String? imagePath) {
    if (imagePath == null || imagePath.isEmpty) return;
    try {
      final src = File(imagePath);
      if (!src.existsSync()) return;
      final dest = File(
        '${Directory.systemTemp.path}/aos_cat_icon_$catalogAppId.png',
      );
      src.copySync(dest.path);
      _catalogInstallSessionIconCache[catalogAppId] = dest.path;
    } catch (e) {
      _logger.fine('Failed to cache the directory install session icon: $e');
    }
  }

  void _disposeCatalogInstallSessionIcon(String catalogAppId) {
    final path = _catalogInstallSessionIconCache.remove(catalogAppId);
    if (path == null) return;
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  void _beginCatalogInstall(String appId) {
    if (!_catalogUpdateSessionListIndex.containsKey(appId)) {
      final idx = updateCandidates.indexWhere((r) => r.remote.id == appId);
      if (idx >= 0) {
        _catalogUpdateSessionListIndex[appId] = idx;
      }
    }
    if (!catalogInstallingIds.contains(appId)) {
      catalogInstallingIds.add(appId);
    }
    // An overwrite update uninstalls the local app first; it is snapshotted before the uninstall so "My" / "Updates" keep the item while downloading.
    if (!_catalogInstallSessionLocalApps.containsKey(appId)) {
      final local = _findLocalByCatalogId(appId);
      if (local != null) {
        _stashCatalogInstallSessionIcon(appId, local.imagePath);
        InstalledAppService.instance.captureReinstallListIndex(local.id);
        BundledAppService.instance.captureReinstallListIndex(local.id);
        _catalogInstallSessionLocalApps[appId] = local;
        final core = _buildMyAppsAllBase();
        final idx = core.indexWhere(
          (a) => a.id == local.id || _catalogIdMatchesLocal(appId, a),
        );
        if (idx >= 0) {
          _catalogInstallSessionMyAppsIndex[appId] = idx;
        }
      }
    }
    if (!_catalogUpdateSessionLocalVersions.containsKey(appId)) {
      final local = _catalogInstallSessionLocalApps[appId] ??
          _findLocalByCatalogId(appId);
      if (local != null && local.isExternal) {
        final remote = catalogAppById(appId);
        final lv = local.version ?? '0.0.0';
        if (remote != null && _compareVersions(remote.version, lv) > 0) {
          _catalogUpdateSessionLocalVersions[appId] = lv;
        }
      }
    }
    catalogInstallProgress[appId] = 0.0;
    catalogInstallPaused[appId] = false;
    catalogInstallProgress.refresh();
    catalogInstallPaused.refresh();
  }

  static const Duration _catalogInstallCompleteUiDelay = Duration(milliseconds: 300);

  /// Let the ring reach 100%, then clear the busy UI before success toast / list refresh work.
  Future<void> _finishCatalogInstallProgressUi(String appId) async {
    if (!catalogInstallingIds.contains(appId)) return;
    catalogInstallProgress[appId] = 1.0;
    catalogInstallProgress.refresh();
    await Future<void>.delayed(_catalogInstallCompleteUiDelay);
    _endCatalogInstall(appId);
  }

  void _endCatalogInstall(String appId) {
    catalogInstallingIds.remove(appId);
    catalogInstallProgress.remove(appId);
    catalogInstallPaused.remove(appId);
    _catalogUpdateSessionLocalVersions.remove(appId);
    _catalogUpdateSessionListIndex.remove(appId);
    _catalogInstallSessionLocalApps.remove(appId);
    _catalogInstallSessionMyAppsIndex.remove(appId);
    _disposeCatalogInstallSessionIcon(appId);
    final w = _catalogPauseWaiters.remove(appId);
    if (w != null && !w.isCompleted) {
      w.complete();
    }
    catalogInstallProgress.refresh();
    catalogInstallPaused.refresh();
  }

  Future<void> _waitCatalogUnpaused(String appId) async {
    while (catalogInstallPaused[appId] == true) {
      final c = Completer<void>();
      _catalogPauseWaiters[appId] = c;
      await c.future;
    }
  }

  /// Toggle pause/resume while an install is in progress (catalog installs only)
  void toggleCatalogInstallPause(String appId) {
    if (!isCatalogAppInstalling(appId)) return;
    final wasPaused = catalogInstallPaused[appId] == true;
    catalogInstallPaused[appId] = !wasPaused;
    if (wasPaused) {
      _catalogPauseWaiters[appId]?.complete();
      _catalogPauseWaiters.remove(appId);
    }
    catalogInstallPaused.refresh();
  }

  List<AppInfo> get allApps => [...bundledApps, ...installedApps];

  /// "My": manifest built-ins (manifest.json order) -> apps installed from the catalog into bundled -> locally installed apps only; for the same id the latter overrides and is merged for display
  List<AppInfo> get myAppsAll {
    final rows = _buildMyAppsAllBase();
    final placeholders = <({String catalogId, AppInfo snap, int index})>[];
    for (final catalogId in catalogInstallingIds) {
      final snap = _catalogInstallSessionLocalApps[catalogId];
      if (snap == null) continue;
      final stillPresent = rows.any(
        (a) => a.id == snap.id || _catalogIdMatchesLocal(catalogId, a),
      );
      if (stillPresent) continue;
      final index = _catalogInstallSessionMyAppsIndex[catalogId] ?? rows.length;
      placeholders.add((catalogId: catalogId, snap: snap, index: index));
    }
    placeholders.sort((a, b) => b.index.compareTo(a.index));
    for (final row in placeholders) {
      final at = row.index.clamp(0, rows.length);
      rows.insert(at, row.snap);
    }
    return rows;
  }

  List<AppInfo> _buildMyAppsAllBase() {
    final bundledIds = bundledApps.map((e) => e.id).toSet();
    final byId = <String, AppInfo>{};
    for (final a in bundledApps) {
      byId[a.id] = a;
    }
    for (final a in installedApps) {
      byId[a.id] = a;
    }

    final manifestOrder = BundledAppService.instance.manifestBundledAppIdsOrder;
    final manifestRows = <AppInfo>[];
    final seenManifestIds = <String>{};
    for (final id in manifestOrder) {
      if (!bundledIds.contains(id)) continue;
      manifestRows.add(byId[id]!);
      seenManifestIds.add(id);
    }
    for (final a in bundledApps) {
      final id = a.id;
      if (!BundledAppService.instance.isManifestBundledId(id) ||
          seenManifestIds.contains(id)) {
        continue;
      }
      manifestRows.add(byId[id]!);
      seenManifestIds.add(id);
    }

    final catalogBundledRows = <AppInfo>[];
    for (final a in installedApps) {
      if (a.isCatalogBundled) {
        catalogBundledRows.add(byId[a.id]!);
      }
    }

    final userOnly = <AppInfo>[];
    for (final a in installedApps) {
      if (!a.isCatalogBundled) {
        userOnly.add(byId[a.id]!);
      }
    }

    return [...manifestRows, ...catalogBundledRows, ...userOnly];
  }

  /// Whether the detail header image prefers the local/sandbox icon ("My": all installed apps; other entry points: only non-store externally imported apps).
  bool detailIconFromSandboxOnly(AppInfo local) {
    if (catalogDetailOpenedFrom.value == AppManagerSection.myApps) {
      return true;
    }
    if (local.isBuiltIn && !local.isCatalogBundled) return false;
    return local.isExternal && !local.isCatalogBundled;
  }

  Future<String?> resolveDetailSandboxIconPath(AppInfo local) async {
    if (local.imagePath != null && await File(local.imagePath!).exists()) {
      return local.imagePath;
    }
    final folderIds = <String>{
      local.id,
      if (local.catalogAppId != null) local.catalogAppId!,
      if (local.catalogAppIdDebug != null) local.catalogAppIdDebug!,
    };
    final legacyCatalog = AppsCatalogLegacyIdBindings.catalogIdForLegacy(local.id);
    if (legacyCatalog != null) folderIds.add(legacyCatalog);
    for (final folder in folderIds) {
      final bundledRoot =
          await BundledAppService.instance.resolveLayoutRoot(folder);
      if (bundledRoot != null) {
        final icon = File(path.join(bundledRoot, 'icon.png'));
        if (await icon.exists()) return icon.path;
      }
      final installed =
          await InstalledAppService.instance.resolveSandboxIconPath(folder);
      if (installed != null) return installed;
    }
    if (BundledAppService.instance.isManifestBundledId(local.id)) {
      return BundledAppService.instance.resolveManifestIconPath(local.id);
    }
    return null;
  }

  /// Detail hero icon: local file path or `http(s)` URL.
  Future<String?> resolveDetailHeroIcon(
    AppInfo local, {
    CatalogAppDetailData? data,
    CatalogRemoteApp? app,
  }) async {
    final localPath = await resolveDetailSandboxIconPath(local);
    if (localPath != null && localPath.isNotEmpty) return localPath;
    final key = data?.iconAssetKey ?? app?.iconAssetKey;
    final fromMeta = AppsCatalogApiClient.assetUrl(key);
    if (fromMeta.isNotEmpty) return fromMeta;
    return myAppCatalogIconUrl(local);
  }

  /// Locally installed app associated with the detail page (passed in from "My" or matched by catalog id).
  AppInfo? localAppForCatalogDetail(CatalogRemoteApp app) {
    return catalogDetailLocalApp.value ?? _findLocalByCatalogId(app.id);
  }

  /// Installation root directory of a store catalog app in the sandbox.
  Future<String?> resolveCatalogLayoutRoot(AppInfo local) async {
    final installed =
        await InstalledAppService.instance.resolveLayoutRoot(local.id);
    if (installed != null) return installed;
    return BundledAppService.instance.resolveLayoutRoot(local.id);
  }

  /// Absolute path of downloaded screenshots (relative paths come from `localScreenshots` in `app.json`).
  Future<List<String>> resolveLocalScreenshotPaths(AppInfo local) async {
    final root = await resolveCatalogLayoutRoot(local);
    if (root == null) return const [];
    final rel = await readLocalScreenshotPaths(root);
    final out = <String>[];
    for (final r in rel) {
      final abs = File(path.join(root, r.replaceAll('/', path.separator)));
      if (await abs.exists()) out.add(abs.path);
    }
    return out;
  }

  Future<void> _prefillCatalogDetailFromLocal(
    AppInfo local,
    CatalogRemoteApp app,
  ) async {
    final catalogId = app.id;
    try {
      final root = await resolveCatalogLayoutRoot(local);
      if (root == null) return;
      final meta = await InstalledCatalogMetadata.readFromAppDirectory(root);
      if (catalogDetailApp.value?.id != catalogId) return;
      catalogDetailHeroCategoryRaw.value = meta.categoryName;
      catalogDetailData.value = meta.toDetailData(id: catalogId, baseApp: app);
    } catch (e) {
      _logger.fine('[AppInstaller] Failed to read the local details cache: $e');
    }
  }

  /// Whether editing the app description is allowed (only externally installed apps that the user installed manually from a file).
  bool canEditAppDescription(AppInfo app) {
    if (!app.isExternal || app.isBuiltIn || app.isCatalogBundled) {
      return false;
    }
    // Compatible with old Agent Store installs that did not write installSource:catalog
    if (catalogApps.any((c) => _catalogIdMatchesLocal(c.id, app))) {
      return false;
    }
    return true;
  }

  /// Whether the current device can install/update this catalog app (including the minimum AgentOS Desktop version check).
  bool _catalogAppEligibleForUpdate(CatalogRemoteApp remote) =>
      remote.isSupportedOnCurrentSystem;

  /// Updatable items: the server version is newer, it is installed locally, and the current system meets the minimum version requirement.
  /// The local app may already be uninstalled while an overwrite update is downloading; it is still kept in the list to show progress.
  /// "My" list: if the app appears in [updateCandidates], return the catalog item (for the update button and progress).
  CatalogRemoteApp? catalogUpdateRemoteForLocal(AppInfo local) {
    final catalogId = _numericCatalogAppId(local);
    if (catalogId == null) return null;
    for (final row in updateCandidates) {
      if (row.remote.id == catalogId) return row.remote;
    }
    return null;
  }

  String _updateCandidateLocalVersion(String catalogId, AppInfo local) {
    return _catalogUpdateSessionLocalVersions[catalogId] ??
        local.version ??
        '0.0.0';
  }

  List<({CatalogRemoteApp remote, String localVersion})> get updateCandidates {
    final out = <({CatalogRemoteApp remote, String localVersion})>[];
    final seen = <String>{};
    for (final local in myAppsAll) {
      final catalogId = _numericCatalogAppId(local);
      if (catalogId == null) continue;
      final status = catalogStoreStatuses[catalogId];
      if (status != null && !status.isPublished) continue;

      CatalogRemoteApp? remote = catalogAppById(catalogId);
      if (remote == null) {
        for (final a in exploreApps) {
          if (a.id == catalogId) {
            remote = a;
            break;
          }
        }
      }
      if (remote != null && !_catalogAppEligibleForUpdate(remote)) continue;

      final remoteVersion = status != null && status.isPublished && status.latestVersion != null
          ? status.latestVersion!.trim()
          : remote != null
              ? (catalogRemoteLatestVersion(remote) ?? remote.version)
              : '';
      if (remoteVersion.isEmpty) continue;
      if (!local.isExternal) continue;
      final lv = _updateCandidateLocalVersion(catalogId, local);
      if (_compareVersions(remoteVersion, lv) <= 0) continue;
      final rowRemote = remote ??
          CatalogRemoteApp(
            catalogStorageFolder: catalogId,
            id: catalogId,
            name: local.name,
            version: remoteVersion,
            description: local.description ?? '',
            platformSupported: false,
            supportedOnThisPlatform: false,
          );
      out.add((remote: rowRemote.copyWith(version: remoteVersion), localVersion: lv));
      seen.add(catalogId);
    }
    for (final remote in catalogApps) {
      if (seen.contains(remote.id)) continue;
      if (!_catalogAppEligibleForUpdate(remote)) continue;
      final local = _findLocalByCatalogId(remote.id);
      if (local == null || !local.isExternal) continue;
      final lv = _updateCandidateLocalVersion(remote.id, local);
      final rv = catalogRemoteLatestVersion(remote) ?? remote.version;
      if (_compareVersions(rv, lv) > 0) {
        out.add((remote: remote.copyWith(version: rv), localVersion: lv));
        seen.add(remote.id);
      }
    }
    for (final id in catalogInstallingIds) {
      if (seen.contains(id)) continue;
      final priorLv = _catalogUpdateSessionLocalVersions[id];
      if (priorLv == null) continue;
      final remote = catalogAppById(id);
      if (remote == null || !_catalogAppEligibleForUpdate(remote)) continue;
      out.add((remote: remote, localVersion: priorLv));
      seen.add(id);
    }
    if (out.length > 1) {
      final orderKeys = <String, int>{};
      for (var i = 0; i < out.length; i++) {
        final id = out[i].remote.id;
        orderKeys[id] = _catalogUpdateSessionListIndex[id] ?? i;
      }
      out.sort((a, b) {
        final c = orderKeys[a.remote.id]!.compareTo(orderKeys[b.remote.id]!);
        if (c != 0) return c;
        return a.remote.id.compareTo(b.remote.id);
      });
    }
    return out;
  }

  AppInfo? findLocalForCatalogApp(CatalogRemoteApp app) =>
      _findLocalByCatalogId(app.id);

  AppInfo? _findLocalByCatalogId(String id) {
    for (final a in installedApps) {
      if (_catalogIdMatchesLocal(id, a)) {
        return a;
      }
    }
    for (final a in bundledApps) {
      if (_catalogIdMatchesLocal(id, a)) {
        return a;
      }
    }
    return null;
  }

  bool _catalogIdMatchesLocal(String catalogId, AppInfo local) =>
      AppsCatalogLegacyIdBindings.matches(
        catalogId,
        local.id,
        storedCatalogAppId: local.catalogAppId,
        storedCatalogAppIdDebug: local.catalogAppIdDebug,
      );

  /// Catalog app used by the detail page (the latest entry in the controller first).
  CatalogRemoteApp detailCatalogApp(CatalogRemoteApp fallback) =>
      catalogDetailApp.value ?? fallback;

  String _localInstallIdForCatalogApp(CatalogRemoteApp app) =>
      AppsCatalogLegacyIdBindings.localInstallIdForCatalogApp(catalogId: app.id);

  static int _compareVersions(String a, String b) {
    int part(String s, int i) {
      final parts = s
          .split(RegExp(r'[^0-9]+'))
          .where((e) => e.isNotEmpty)
          .toList();
      if (i >= parts.length) return 0;
      return int.tryParse(parts[i]) ?? 0;
    }

    final maxLen = [a, b]
        .map(
          (s) => s.split(RegExp(r'[^0-9]+')).where((e) => e.isNotEmpty).length,
        )
        .fold<int>(0, (m, e) => e > m ? e : m);
    for (var i = 0; i < maxLen; i++) {
      final va = part(a, i);
      final vb = part(b, i);
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  /// Detail hero category pill: local when opened from My/Updates, otherwise store data.
  String catalogDetailHeroCategoryName(
    CatalogRemoteApp app, {
    CatalogAppDetailData? data,
  }) {
    final locale = Get.locale?.toLanguageTag() ?? 'zh';
    if (catalogDetailHeroPrefersLocalMetadata()) {
      final local = catalogDetailLocalApp.value ?? _findLocalByCatalogId(app.id);
      if (local != null) {
        final raw = catalogDetailHeroCategoryRaw.value?.trim();
        if (raw != null && raw.isNotEmpty) {
          return AppStoreCategoryDef.displayNameForAppCategory(
            categoryName: raw,
            categories: catalogCategories,
            localeCode: locale,
            fallback: '',
          );
        }
      }
    }
    return AppStoreCategoryDef.displayNameForAppCategory(
      categoryName: data?.categoryName ?? app.categoryName,
      categories: catalogCategories,
      localeCode: locale,
    );
  }

  /// Version text in the detail hero area: local when opened from My/Updates, otherwise catalog/server latest.
  String catalogDetailHeroVersionLabel(
    CatalogRemoteApp app, {
    CatalogAppDetailData? data,
  }) {
    if (catalogDetailHeroPrefersLocalMetadata()) {
      final local =
          catalogDetailLocalApp.value ?? _findLocalByCatalogId(app.id);
      if (local != null) {
        final v = local.version?.trim();
        if (v != null && v.isNotEmpty) {
          return AppsCatalogVersionDisplay.stripLeadingV(v);
        }
      }
    }
    final remote = (data?.latestVersion ?? app.version).trim();
    if (remote.isEmpty) return '—';
    return AppsCatalogVersionDisplay.stripLeadingV(remote);
  }

  String exploreActionKey(CatalogRemoteApp app) {
    final remoteVersion = catalogRemoteLatestVersion(app) ?? app.version;
    final local = _findLocalByCatalogId(app.id);
    if (local != null) {
      if (!_catalogAppEligibleForUpdate(app)) return 'installed';
      final lv = local.version ?? '0.0.0';
      final c = _compareVersions(remoteVersion, lv);
      if (c > 0) return 'update';
      return 'installed';
    }
    if (!_catalogAppEligibleForUpdate(app)) return 'unsupported_install';
    return 'install';
  }

  /// Detail page: installed and the catalog has a newer version, but the current AgentOS does not meet the minimum version requirement.
  bool catalogDetailShowsOsBlockedUpdateHint(CatalogRemoteApp app) {
    final local = _findLocalByCatalogId(app.id);
    if (local == null) return false;
    if (_catalogAppEligibleForUpdate(app)) return false;
    final lv = local.version ?? '0.0.0';
    return _compareVersions(app.version, lv) > 0;
  }

  /// Whether the detail page shows the "cannot install/update" banner (not installed and cannot be installed, or installed but the update is blocked by a system requirement).
  bool catalogDetailShowsUnsupportedBanner(CatalogRemoteApp app) {
    final detailApp = detailCatalogApp(app);
    if (detailApp.isSupportedOnCurrentSystem) return false;
    if (catalogDetailActionKey(detailApp) == 'unsupported_install') return true;
    return catalogDetailShowsOsBlockedUpdateHint(detailApp);
  }

  /// Detail banner reason: `platform` (platform not supported) takes precedence over `desktop_version` (AgentOS too old); null when nothing needs to be shown.
  String? catalogDetailUnsupportedReason(CatalogRemoteApp app) {
    if (!catalogDetailShowsUnsupportedBanner(app)) return null;
    final detailApp = detailCatalogApp(app);
    if (!detailApp.platformSupported) return 'platform';
    return 'desktop_version';
  }

  /// Primary button of the detail side panel: installed apps in "My" (including externally imported ones) can always be opened, regardless of the catalog platform markers.
  String catalogDetailActionKey(CatalogRemoteApp app) {
    if (catalogDetailOpenedFrom.value == AppManagerSection.myApps) {
      final local =
          catalogDetailLocalApp.value ?? _findLocalByCatalogId(app.id);
      if (local != null) {
        if (catalogUpdateRemoteForLocal(local) != null) return 'update';
        return 'installed';
      }
    }
    return exploreActionKey(app);
  }

  AppInfo? get pendingExistingApp => _pendingExistingApp;

  bool get hasPendingCatalogOverwrite =>
      _pendingCatalogOverwrite && _pendingCatalogApp != null;

  /// Whether the pending directory overwrite is an "installer" delivery.
  bool get pendingCatalogOverwriteIsNativeInstaller =>
      _pendingCatalogApp?.isNativeInstallerDelivery ?? false;

  AppInfo? get recentlyInstalledApp => _recentlyInstalledApp;

  void clearRecentlyInstalledApp() {
    _recentlyInstalledApp = null;
  }

  bool get deferEditDescriptionUntilMyAppsScroll =>
      _pendingPostInstallEditDescription != null;

  /// Take out and clear the pending "edit description after install" app (called after the "My" list has scrolled into view).
  AppInfo? takePendingPostInstallEditDescription() {
    final app = _pendingPostInstallEditDescription;
    _pendingPostInstallEditDescription = null;
    if (app != null) {
      _recentlyInstalledApp = null;
    }
    return app;
  }

  void _onLocalInstallSuccess(AppInfo appInfo) {
    _recentlyInstalledApp = appInfo;
    if (canEditAppDescription(appInfo)) {
      _pendingPostInstallEditDescription = appInfo;
    }
    selectSection(AppManagerSection.myApps);
    _myAppsScrollToAppId = appInfo.id;
    myAppsScrollToAppTick.value++;
  }

  void clearPendingInstall() {
    _pendingInstallPath = null;
    _pendingExistingApp = null;
    _pendingCatalogApp = null;
    _pendingCatalogOverwrite = false;
  }

  /// Built-in / catalog-installed apps do not allow a custom description; only locally imported ones can change it
  Future<bool> updateAppDescription(String appId, String description) async {
    final app = _findLocalByCatalogId(appId);
    if (app == null || !canEditAppDescription(app)) {
      return false;
    }
    final success = await InstalledAppService.instance.updateAppDescription(
      appId,
      description,
    );
    if (success) {
      _loadApps();
    }
    return success;
  }

  Future<void> confirmOverwriteInstall() async {
    if (_pendingInstallPath == null) return;

    try {
      isLoading.value = true;

      final system = Get.find<SystemController>();
      if (_pendingExistingApp != null) {
        final id = _pendingExistingApp!.id;
        await system.stopExternalAppForCatalogOverwrite(id);
        system.unregisterApp(id);
        if (_pendingExistingApp!.isCatalogBundled) {
          if (BundledAppService.instance.isManifestBundledId(id)) {
            await BundledAppService.instance.uninstallCatalogBundled(id);
          } else {
            await InstalledAppService.instance.uninstallApp(id);
          }
        } else {
          await InstalledAppService.instance.uninstallApp(id);
        }
      }

      final appInfo = await InstalledAppService.instance.installApp(
        _pendingInstallPath!,
        forceOverwrite: true,
      );

      if (appInfo != null) {
        system.registerApp(appInfo);
        system.notifyExternalAppsChanged();

        _onLocalInstallSuccess(appInfo);

        NotificationService.instance.success(
          'installSuccess'.tr,
          'installOverwriteSuccess'.trParams({'name': appInfo.name}),
        );
        unawaited(refreshCatalogEntriesForAppId(appInfo.id));
        unawaited(refreshMyAppsStoreStatuses());
      }
    } catch (e) {
      _logger.warning('[AppInstaller] Overwrite install error: $e');
      NotificationService.instance.error(
        'installFailed'.tr,
        'installOverwriteError'.tr,
      );
    } finally {
      isLoading.value = false;
      clearPendingInstall();
    }
  }

  Future<AppInfo?> _findInstallCollision(String localPath) async {
    final parsed = await InstalledAppService.instance.parseAppInfo(localPath);
    if (parsed == null) return null;
    final userCollision = await InstalledAppService.instance.checkInstalled(
      localPath,
    );
    if (userCollision != null) return userCollision;
    for (final a in installedApps) {
      if (a.id == parsed.id) return a;
    }
    for (final a in bundledApps) {
      if (a.id == parsed.id) return a;
    }
    return null;
  }

  /// Install from the app catalog; when it returns true an overwrite confirmation must pop up (followed by [confirmCatalogOverwriteInstall]).
  /// When [autoConfirmOverwrite] is true (update flow), overwrite installs without showing a dialog.
  Future<bool> installFromCatalog(
    CatalogRemoteApp app, {
    bool autoConfirmOverwrite = false,
  }) async {
    final supported = await CatalogService.validateInstall(
      catalogBaseUrl.value,
      app,
    );
    if (!supported) {
      NotificationService.instance.error(
        'installFailed'.tr,
        'appsCatalogUnsupportedInstall'.tr,
      );
      return false;
    }

    final localInstallId = _localInstallIdForCatalogApp(app);
    final existingLocal = _findLocalByCatalogId(app.id);

    final conflict =
        existingLocal != null ||
        await BundledAppService.instance.hasCatalogBundledLayout(localInstallId) ||
        await InstalledAppService.instance.hasCatalogInstalledLayout(localInstallId);

    if (conflict) {
      _pendingCatalogApp = app;
      _pendingCatalogOverwrite = true;
      _pendingExistingApp =
          existingLocal ?? _findCatalogConflictExisting(app.id, localInstallId);
      if (autoConfirmOverwrite) {
        await confirmCatalogOverwriteInstall();
        return false;
      }
      return true;
    }

    try {
      _beginCatalogInstall(app.id);
      await _performCatalogInstall(app);
    } catch (e) {
      _logger.warning('[AppInstaller] Directory install failed: $e');
      NotificationService.instance.error(
        'installFailed'.tr,
        '${'appsCatalogInstallError'.tr}: $e',
      );
    } finally {
      _endCatalogInstall(app.id);
    }
    return false;
  }

  AppInfo? _findCatalogConflictExisting(String appId, [String? localInstallId]) {
    final local = _findLocalByCatalogId(appId);
    if (local != null) return local;
    final folder = localInstallId?.trim();
    if (folder != null && folder.isNotEmpty) {
      for (final a in installedApps) {
        if (a.id == folder) return a;
      }
      for (final a in bundledApps) {
        if (a.id == folder) return a;
      }
    }
    return AppInfo(
      id: folder ?? appId,
      name: folder ?? appId,
      isExternal: true,
      isBuiltIn: false,
    );
  }

  Future<void> _performCatalogInstall(
    CatalogRemoteApp app, {
    bool overwriteExisting = false,
  }) async {
    if (overwriteExisting) {
      _catalogOverwriteStopBlocked = false;
    }
    final localInstallId = _localInstallIdForCatalogApp(app);
    AppInfo? previousForRollback;
    if (overwriteExisting) {
      previousForRollback = _findLocalByCatalogId(app.id);
      if (previousForRollback == null) {
        for (final a in installedApps) {
          if (a.id == localInstallId) {
            previousForRollback = a;
            break;
          }
        }
      }
      if (previousForRollback == null) {
        for (final a in bundledApps) {
          if (a.id == localInstallId) {
            previousForRollback = a;
            break;
          }
        }
      }
    }

    Future<bool> onBeforeDirectorySwap(String id) async {
      final system = Get.find<SystemController>();
      String? liveRoot;
      if (BundledAppService.instance.isManifestBundledId(localInstallId)) {
        final root = BundledAppService.instance.bundledAppsRootPath;
        if (root != null) {
          liveRoot = path.join(root, localInstallId);
        }
      } else {
        final root = InstalledAppService.instance.installRootPath;
        if (root != null) {
          liveRoot = path.join(root, localInstallId);
        }
      }
      final stopped = await system.stopExternalAppForCatalogOverwrite(
        id,
        installRootPath: liveRoot,
      );
      if (!stopped) {
        _catalogOverwriteStopBlocked = true;
        NotificationService.instance.error(
          'installFailed'.tr,
          'appsCatalogOverwriteStopFailed'.tr,
        );
      }
      return stopped;
    }

    final AppInfo? info;
    if (BundledAppService.instance.isManifestBundledId(localInstallId)) {
      info = await BundledAppService.instance.installFromApplicationCatalog(
        baseUrl: catalogBaseUrl.value,
        appId: app.id,
        catalogStorageFolder: app.catalogStorageFolder,
        localInstallId: localInstallId,
        onProgress: (p) {
          catalogInstallProgress[app.id] = p.clamp(0.0, 1.0);
          catalogInstallProgress.refresh();
        },
        waitWhilePaused: () => _waitCatalogUnpaused(app.id),
        overwriteExisting: overwriteExisting,
        previousAppInfoForRollback: previousForRollback,
        onBeforeDirectorySwap:
            overwriteExisting ? onBeforeDirectorySwap : null,
      );
    } else {
      info = await InstalledAppService.instance.installFromApplicationCatalog(
        baseUrl: catalogBaseUrl.value,
        appId: app.id,
        catalogStorageFolder: app.catalogStorageFolder,
        localInstallId: localInstallId,
        onProgress: (p) {
          catalogInstallProgress[app.id] = p.clamp(0.0, 1.0);
          catalogInstallProgress.refresh();
        },
        waitWhilePaused: () => _waitCatalogUnpaused(app.id),
        overwriteExisting: overwriteExisting,
        previousAppInfoForRollback: previousForRollback,
        onBeforeDirectorySwap:
            overwriteExisting ? onBeforeDirectorySwap : null,
      );
    }
    if (info != null) {
      final system = Get.find<SystemController>();
      system.registerApp(info);
      system.notifyExternalAppsChanged();
      _recentlyInstalledApp = info;
      await _finishCatalogInstallProgressUi(app.id);
      NotificationService.instance.success(
        'installSuccess'.tr,
        'installNewSuccess'.trParams({'name': info.name}),
      );
      await refreshMyAppsStoreStatuses();
      await refreshCatalogEntryById(app.id);
      await refreshCatalogCategoriesRemote();
      catalogUpdateReleaseNotes.remove(app.id);
      unawaited(refreshUpdateCandidatesReleaseNotes());
      await _invalidateMyAppListIconCache(info);
      _syncCatalogDetailAfterInstall(app.id, info);
    } else if (_catalogOverwriteStopBlocked) {
      _catalogOverwriteStopBlocked = false;
    } else {
      NotificationService.instance.error(
        'installFailed'.tr,
        'appsCatalogInstallError'.tr,
      );
    }
  }

  void _syncCatalogDetailAfterInstall(String catalogAppId, AppInfo installed) {
    if (catalogDetailApp.value?.id != catalogAppId) return;
    catalogDetailLocalApp.value = installed;
    final refreshed = catalogAppById(catalogAppId);
    if (refreshed != null) {
      catalogDetailApp.value = refreshed;
      unawaited(_prefillCatalogDetailFromLocal(installed, refreshed));
    }
    // When entering from the "Updates" page the primary button was pinned to "Update"; after completion it is restored to dynamic judgment (open/update)
    catalogDetailForcePrimaryLabel.value = null;
    update();
  }

  Future<void> confirmCatalogOverwriteInstall() async {
    final app = _pendingCatalogApp;
    if (app == null || !_pendingCatalogOverwrite) return;

    try {
      _beginCatalogInstall(app.id);
      await _performCatalogInstall(app, overwriteExisting: true);
    } catch (e) {
      _logger.warning('[AppInstaller] Directory overwrite install failed: $e');
      NotificationService.instance.error(
        'installFailed'.tr,
        'installOverwriteError'.tr,
      );
    } finally {
      _endCatalogInstall(app.id);
      _pendingCatalogApp = null;
      _pendingCatalogOverwrite = false;
      _pendingExistingApp = null;
    }
  }

  Future<bool> selectAndInstallApp() async {
    try {
      isLoading.value = true;

      String? selectedPath;

      if (Platform.isMacOS) {
        selectedPath = await _selectMacOSApp();

        if (selectedPath != null && !selectedPath.endsWith('.app')) {
          isLoading.value = false;
          return false;
        }
      } else if (Platform.isWindows) {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['exe'],
          dialogTitle: 'selectAppToInstall'.tr,
        );

        if (result != null && result.files.isNotEmpty) {
          selectedPath = result.files.first.path;
        }
      } else {
        final result = await FilePicker.platform.pickFiles(
          dialogTitle: 'selectAppToInstall'.tr,
        );

        if (result != null && result.files.isNotEmpty) {
          selectedPath = result.files.first.path;
        }
      }

      if (selectedPath == null) {
        isLoading.value = false;
        return false;
      }

      return await installFromLocalPath(selectedPath);
    } catch (e) {
      _logger.warning('[AppInstaller] Install error: $e');
      NotificationService.instance.error('installFailed'.tr, 'installError'.tr);
    } finally {
      isLoading.value = false;
    }
    return false;
  }

  Future<bool> installFromLocalPath(String selectedPath) async {
    try {
      isLoading.value = true;

      final existingApp = await _findInstallCollision(selectedPath);
      if (existingApp != null) {
        _pendingInstallPath = selectedPath;
        _pendingExistingApp = existingApp;
        isLoading.value = false;
        return true;
      }

      final appInfo = await InstalledAppService.instance.installApp(
        selectedPath,
      );

      if (appInfo != null) {
        final system = Get.find<SystemController>();
        system.registerApp(appInfo);
        system.notifyExternalAppsChanged();

        _onLocalInstallSuccess(appInfo);

        NotificationService.instance.success(
          'installSuccess'.tr,
          'installNewSuccess'.trParams({'name': appInfo.name}),
        );
      }
    } catch (e) {
      _logger.warning('[AppInstaller] installFromLocalPath: $e');
      NotificationService.instance.error('installFailed'.tr, 'installError'.tr);
    } finally {
      isLoading.value = false;
    }
    return false;
  }

  Future<void> uninstallApp(AppInfo app) async {
    if (BundledAppService.instance.isManifestBundledId(app.id)) {
      _logger.fine('[AppInstaller] manifest built-in apps cannot be uninstalled: ${app.id}');
      return;
    }
    try {
      isLoading.value = true;

      final system = Get.find<SystemController>();

      await system.stopExternalAppForCatalogOverwrite(app.id);

      system.unregisterApp(app.id);

      final success = await InstalledAppService.instance.uninstallApp(app.id);

      if (success) {
        system.notifyExternalAppsChanged();

        NotificationService.instance.success(
          'uninstallSuccess'.tr,
          'uninstallSuccessMsg'.trParams({'name': app.name}),
        );
      } else {
        NotificationService.instance.error(
          'uninstallFailed'.tr,
          'uninstallError'.trParams({'name': app.name}),
        );
      }
    } catch (e) {
      _logger.warning('[AppInstaller] Uninstall error: $e');
      NotificationService.instance.error(
        'uninstallFailed'.tr,
        'uninstallError'.trParams({'name': app.name}),
      );
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> openApp(AppInfo app) async {
    final ctx = Get.context;
    final size = ctx != null && ctx.mounted
        ? MediaQuery.sizeOf(ctx)
        : Size.zero;
    final system = Get.find<SystemController>();
    await system.launchApp(app.id, size);
  }

  Future<String?> _selectMacOSApp() async {
    try {
      final result = await Process.run('osascript', [
        '-e',
        'set theApp to choose file with prompt "选择要安装的应用程序 (.app)" of type {"APPL"}',
        '-e',
        'return POSIX path of theApp',
      ]);

      if (result.exitCode == 0) {
        var selectedPath = result.stdout.toString().trim();
        selectedPath = selectedPath.replaceAll('\n', '').replaceAll('\r', '');
        while (selectedPath.endsWith('/')) {
          selectedPath = selectedPath.substring(0, selectedPath.length - 1);
        }
        if (selectedPath.isNotEmpty) {
          return selectedPath;
        }
      }
      return null;
    } catch (e) {
      _logger.severe('[AppInstaller] Failed to select app: $e');
      return null;
    }
  }
}
