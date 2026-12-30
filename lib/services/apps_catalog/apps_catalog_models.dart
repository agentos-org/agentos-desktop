import 'shared/apps_catalog_desktop_requirements.dart';
import 'shared/catalog_installer_delivery_kind.dart';

/// Pick the displayed description by language: the current language first, falling back to the other language, then to the short description.
String catalogDescriptionForLocale(
  String localeCode, {
  String? chineseDescription,
  String? englishDescription,
  String? shortDescription,
}) {
  final cn = chineseDescription?.trim();
  final en = englishDescription?.trim();
  final zh = localeCode.startsWith('zh');
  if (zh) {
    if (cn != null && cn.isNotEmpty) return cn;
    if (en != null && en.isNotEmpty) return en;
  } else {
    if (en != null && en.isNotEmpty) return en;
    if (cn != null && cn.isNotEmpty) return cn;
  }
  final short = shortDescription?.trim();
  if (short != null && short.isNotEmpty) return short;
  return '';
}

/// Pick the displayed app name by language: the current language first, falling back to the other language.
/// [name] is the English/primary name, and [chineseAlias] is the Chinese alias.
String catalogNameForLocale(
  String localeCode, {
  required String name,
  String? chineseAlias,
}) {
  final primary = name.trim();
  final cn = chineseAlias?.trim();
  final zh = localeCode.startsWith('zh');
  if (zh) {
    if (cn != null && cn.isNotEmpty) return cn;
    return primary;
  }
  if (primary.isNotEmpty) return primary;
  if (cn != null && cn.isNotEmpty) return cn;
  return '';
}

/// Unified client-side view of Agent Store API list items / details
class CatalogRemoteApp {
  /// Local install directory name (slug first, otherwise id)
  final String catalogStorageFolder;
  final String id;
  final String name;
  /// Chinese alias (API `chineseAlias`); forms the bilingual app name together with [name].
  final String? chineseAlias;
  final String version;
  final String description;
  /// Optional multilingual description fields of list items (Agent Store API / some app.json)
  final String? shortDescription;
  final String? englishDescription;
  final String? chineseDescription;
  /// [categoryName] of the list API, used for grouping with `/agent-store/api/categories`
  final String? categoryName;
  final String? iconAssetKey;
  final String? platformBinaryRelative;
  /// Whether the current platform has an installer package / is in [supportedPlatforms] (excluding the Desktop version check).
  final bool platformSupported;
  /// Minimum AgentOS Desktop version (API `minSupportedOSVersion`, such as `0.3.8`); no version check when absent.
  final String? minSupportedOSVersion;
  /// True when both the platform and the Desktop version are satisfied (a snapshot at parse time; use [isSupportedOnCurrentSystem] for interactive judgment).
  final bool supportedOnThisPlatform;
  /// Release notes of the latest entry in the details [versions] (updates page / detail side panel)
  final String? releaseNotes;
  /// Install delivery method of the current platform (`PACKAGE` / `NATIVE_INSTALLER`); defaults to PACKAGE.
  final String installerDeliveryKind;

  const CatalogRemoteApp({
    required this.catalogStorageFolder,
    required this.id,
    required this.name,
    this.chineseAlias,
    required this.version,
    required this.description,
    this.shortDescription,
    this.englishDescription,
    this.chineseDescription,
    this.categoryName,
    this.iconAssetKey,
    this.platformBinaryRelative,
    required this.platformSupported,
    this.minSupportedOSVersion,
    required this.supportedOnThisPlatform,
    this.releaseNotes,
    this.installerDeliveryKind = CatalogInstallerDeliveryKind.package,
  });

  bool get isNativeInstallerDelivery =>
      CatalogInstallerDeliveryKind.isNativeInstaller(installerDeliveryKind);

  /// Display app name in the current language (the current language first, falling back to the other language).
  String nameForLocale(String localeCode) {
    return catalogNameForLocale(
      localeCode,
      name: name,
      chineseAlias: chineseAlias,
    );
  }

  /// Display description in the current language (the current language first, falling back to the other language, then to the short description).
  String descriptionForLocale(String localeCode) {
    final picked = catalogDescriptionForLocale(
      localeCode,
      chineseDescription: chineseDescription,
      englishDescription: englishDescription,
      shortDescription: shortDescription,
    );
    if (picked.isNotEmpty) return picked;
    return description.trim();
  }

  /// Runtime judgment: the platform is compatible and the minimum AgentOS Desktop version (if any) is satisfied.
  bool get isSupportedOnCurrentSystem =>
      AppsCatalogDesktopRequirements.isCatalogAppSupported(
        platformSupported: platformSupported,
        minSupportedOSVersion: minSupportedOSVersion,
      );

  CatalogRemoteApp copyWith({
    String? catalogStorageFolder,
    String? id,
    String? name,
    String? chineseAlias,
    String? version,
    String? description,
    String? shortDescription,
    String? englishDescription,
    String? chineseDescription,
    String? categoryName,
    String? iconAssetKey,
    String? platformBinaryRelative,
    bool? platformSupported,
    String? minSupportedOSVersion,
    bool? supportedOnThisPlatform,
    String? releaseNotes,
    String? installerDeliveryKind,
  }) {
    return CatalogRemoteApp(
      catalogStorageFolder: catalogStorageFolder ?? this.catalogStorageFolder,
      id: id ?? this.id,
      name: name ?? this.name,
      chineseAlias: chineseAlias ?? this.chineseAlias,
      version: version ?? this.version,
      description: description ?? this.description,
      shortDescription: shortDescription ?? this.shortDescription,
      englishDescription: englishDescription ?? this.englishDescription,
      chineseDescription: chineseDescription ?? this.chineseDescription,
      categoryName: categoryName ?? this.categoryName,
      iconAssetKey: iconAssetKey ?? this.iconAssetKey,
      platformBinaryRelative: platformBinaryRelative ?? this.platformBinaryRelative,
      platformSupported: platformSupported ?? this.platformSupported,
      minSupportedOSVersion: minSupportedOSVersion ?? this.minSupportedOSVersion,
      supportedOnThisPlatform: supportedOnThisPlatform ?? this.supportedOnThisPlatform,
      releaseNotes: releaseNotes ?? this.releaseNotes,
      installerDeliveryKind:
          installerDeliveryKind ?? this.installerDeliveryKind,
    );
  }
}

/// `GET /agent-store/api/apps/{id}` details (aligned with the fields of Web AppPreview)
class CatalogAppDetailData {
  const CatalogAppDetailData({
    required this.id,
    required this.name,
    required this.developerName,
    required this.shortDescription,
    required this.latestVersion,
    required this.updatedAt,
    this.platformReleasedAt,
    this.chineseAlias,
    this.bundleId,
    this.categoryName,
    this.englishDescription,
    this.chineseDescription,
    this.iconAssetKey,
    this.bannerAssetKey,
    this.previewAssetKeys = const [],
    this.totalDownloads,
    this.supportedLanguages,
    this.websiteUrl,
    this.privacyUrl,
    this.supportUrl,
    this.createdAt,
    this.versions = const [],
    this.supportedPlatformLabels = const [],
    this.minSupportedOSVersion,
    this.installerDeliveryKind = CatalogInstallerDeliveryKind.package,
  });

  final String id;
  final String name;
  final String? chineseAlias;
  final String? bundleId;
  final String developerName;
  final String? categoryName;
  final String shortDescription;
  final String? englishDescription;
  final String? chineseDescription;
  final String? iconAssetKey;
  final String? bannerAssetKey;
  final List<String> previewAssetKeys;
  final String latestVersion;
  final String? totalDownloads;
  final String? supportedLanguages;
  final String? websiteUrl;
  final String? privacyUrl;
  final String? supportUrl;
  final String updatedAt;
  /// Publish time of the current display platform (`platforms[].lastApprovedAt`).
  final String? platformReleasedAt;
  final String? createdAt;
  final List<CatalogAppVersionInfo> versions;
  final List<String> supportedPlatformLabels;
  /// Minimum AgentOS Desktop version requirement (API `minSupportedOSVersion`, such as `0.3.8`).
  final String? minSupportedOSVersion;
  /// Install delivery method of the current platform (`PACKAGE` / `NATIVE_INSTALLER`).
  final String installerDeliveryKind;

  bool get isNativeInstallerDelivery =>
      CatalogInstallerDeliveryKind.isNativeInstaller(installerDeliveryKind);

  /// Display app name in the current language (the current language first, falling back to the other language).
  String nameForLocale(String localeCode) {
    return catalogNameForLocale(
      localeCode,
      name: name,
      chineseAlias: chineseAlias,
    );
  }

  String descriptionForLocale(String localeCode) {
    return catalogDescriptionForLocale(
      localeCode,
      chineseDescription: chineseDescription,
      englishDescription: englishDescription,
      shortDescription: shortDescription,
    );
  }
}

class CatalogAppVersionInfo {
  const CatalogAppVersionInfo({
    required this.id,
    required this.version,
    required this.reviewStatus,
    required this.supportedLanguages,
    required this.releaseNotes,
    required this.createdAt,
  });

  final String id;
  final String version;
  final String reviewStatus;
  final String supportedLanguages;
  final String releaseNotes;
  final String createdAt;
}

/// v2 paged list response
class CatalogPageResult<T> {
  const CatalogPageResult({
    required this.page,
    required this.pageSize,
    required this.total,
    required this.totalPages,
    required this.items,
  });

  final int page;
  final int pageSize;
  final int total;
  final int totalPages;
  final List<T> items;

  bool get hasMore =>
      totalPages > 0 ? page < totalPages : (total > 0 ? page * pageSize < total : items.length >= pageSize);
}

/// A single result of `POST /agent-store/api/v2/apps/statuses`
class CatalogStoreStatus {
  const CatalogStoreStatus({
    required this.id,
    required this.status,
    this.latestVersion,
  });

  final String id;
  final String status;
  final String? latestVersion;

  bool get isPublished => status.trim().toUpperCase() == 'PUBLISHED';
}

/// Category module: preview data + paging metadata
class CategoryCatalogPreview {
  const CategoryCatalogPreview({
    required this.apps,
    required this.total,
    required this.hasMore,
  });

  final List<CatalogRemoteApp> apps;
  final int total;
  final bool hasMore;
}

/// Category returned by `/agent-store/api/categories`
class AgentStoreCategory {
  const AgentStoreCategory({
    required this.id,
    required this.name,
    this.englishName,
  });

  final String id;
  /// Chinese category name, aligned with the app's [CatalogRemoteApp.categoryName]
  final String name;
  final String? englishName;
}
