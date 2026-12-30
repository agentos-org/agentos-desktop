import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../apps/_framework/app_info.dart';
import '../apps_catalog_models.dart';
import 'catalog_installer_delivery_kind.dart';
import 'catalog_screenshot_file.dart';

/// Store metadata persisted in the sandbox `app.json` (aligned with agentos InstalledCatalogMetadata).
class InstalledCatalogMetadata {
  const InstalledCatalogMetadata({
    this.developerName,
    this.categoryName,
    this.iconAssetKey,
    this.bannerAssetKey,
    this.supportedLanguages,
    this.supportedPlatforms = const [],
    this.updatedAt,
    this.createdAt,
    this.releaseNotes,
    this.privacyUrl,
    this.websiteUrl,
    this.supportUrl,
    this.latestVersion,
    this.localScreenshots = const [],
    this.chineseAlias,
    this.englishDescription,
    this.chineseDescription,
    this.shortDescription,
    this.installerDeliveryKind,
    this.bundleId,
  });

  final String? developerName;
  final String? categoryName;
  final String? iconAssetKey;
  final String? bannerAssetKey;
  final String? supportedLanguages;
  final List<String> supportedPlatforms;
  final String? updatedAt;
  final String? createdAt;
  final String? releaseNotes;
  final String? privacyUrl;
  final String? websiteUrl;
  final String? supportUrl;
  final String? latestVersion;
  final List<String> localScreenshots;
  final String? chineseAlias;
  final String? englishDescription;
  final String? chineseDescription;
  final String? shortDescription;
  final String? installerDeliveryKind;
  final String? bundleId;

  static Future<InstalledCatalogMetadata> readFromAppDirectory(
    String appDirectory,
  ) async {
    final appJson = File(p.join(appDirectory, 'app.json'));
    if (!await appJson.exists()) {
      return const InstalledCatalogMetadata();
    }

    Map<String, dynamic>? decoded;
    try {
      final raw = jsonDecode(await appJson.readAsString());
      if (raw is Map<String, dynamic>) {
        decoded = raw;
      } else if (raw is Map) {
        decoded = Map<String, dynamic>.from(raw);
      }
    } catch (_) {
      decoded = null;
    }

    final screenshots = await readLocalScreenshotPaths(appDirectory);
    if (decoded == null) {
      return InstalledCatalogMetadata(localScreenshots: screenshots);
    }

    return InstalledCatalogMetadata(
      developerName: _optionalString(decoded['developerName']),
      categoryName: _optionalString(decoded['categoryName']),
      iconAssetKey: _optionalString(decoded['iconAssetKey']),
      bannerAssetKey: _optionalString(decoded['bannerAssetKey']),
      supportedLanguages: _optionalString(decoded['supportedLanguages']),
      supportedPlatforms: _stringList(decoded['supportedPlatforms']),
      updatedAt: _optionalString(decoded['updatedAt']),
      createdAt: _optionalString(decoded['createdAt']),
      releaseNotes: _optionalString(decoded['releaseNotes']),
      privacyUrl: _optionalString(decoded['privacyUrl']),
      websiteUrl: _optionalString(decoded['websiteUrl']),
      supportUrl: _optionalString(decoded['supportUrl']),
      latestVersion: _optionalString(decoded['latestVersion']) ??
          _optionalString(decoded['version']),
      localScreenshots: screenshots,
      chineseAlias: _optionalString(decoded['chineseAlias']),
      englishDescription: _optionalString(decoded['englishDescription']),
      chineseDescription: _optionalString(decoded['chineseDescription']),
      shortDescription: _optionalString(decoded['shortDescription']),
      installerDeliveryKind: _optionalString(decoded['installerDeliveryKind']),
      bundleId: _optionalString(decoded['bundleId']),
    );
  }

  /// Assemble detail data from the local `app.json`, for immediate display when entering the details from "My".
  CatalogAppDetailData toDetailData({
    required String id,
    CatalogRemoteApp? baseApp,
  }) {
    final name = baseApp?.name.trim().isNotEmpty == true
        ? baseApp!.name
        : (id.isNotEmpty ? id : '');
    return CatalogAppDetailData(
      id: id.isNotEmpty ? id : (baseApp?.id ?? ''),
      name: name,
      chineseAlias: chineseAlias ?? baseApp?.chineseAlias,
      bundleId: bundleId,
      developerName: developerName ?? '',
      categoryName: categoryName ?? baseApp?.categoryName,
      shortDescription:
          shortDescription ?? baseApp?.shortDescription ?? '',
      englishDescription:
          englishDescription ?? baseApp?.englishDescription,
      chineseDescription:
          chineseDescription ?? baseApp?.chineseDescription,
      iconAssetKey: iconAssetKey ?? baseApp?.iconAssetKey,
      bannerAssetKey: bannerAssetKey,
      previewAssetKeys: const [],
      latestVersion:
          latestVersion ?? baseApp?.version ?? '0.0.0',
      supportedLanguages: supportedLanguages,
      websiteUrl: websiteUrl,
      privacyUrl: privacyUrl,
      supportUrl: supportUrl,
      updatedAt: updatedAt ?? '',
      createdAt: createdAt,
      versions: releaseNotes != null && releaseNotes!.isNotEmpty
          ? [
              CatalogAppVersionInfo(
                id: '',
                version: latestVersion ?? baseApp?.version ?? '0.0.0',
                reviewStatus: '',
                supportedLanguages: supportedLanguages ?? '',
                releaseNotes: releaseNotes!,
                createdAt: updatedAt ?? '',
              ),
            ]
          : const [],
      supportedPlatformLabels: supportedPlatforms,
      minSupportedOSVersion: baseApp?.minSupportedOSVersion,
      installerDeliveryKind: CatalogInstallerDeliveryKind.normalize(
        installerDeliveryKind ?? baseApp?.installerDeliveryKind,
      ),
    );
  }

  static String? _optionalString(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  /// Installed apps: the category and version from `app.json` override the same-named fields in the store details.
  CatalogAppDetailData overlayOntoDetail(
    CatalogAppDetailData server, {
    AppInfo? local,
  }) {
    final installedVersion = local?.version?.trim();
    final resolvedVersion =
        installedVersion != null && installedVersion.isNotEmpty
            ? installedVersion
            : (latestVersion ?? server.latestVersion);
    return CatalogAppDetailData(
      id: server.id,
      name: server.name,
      developerName: server.developerName,
      shortDescription: server.shortDescription,
      latestVersion: resolvedVersion,
      updatedAt: server.updatedAt,
      platformReleasedAt: server.platformReleasedAt,
      chineseAlias: server.chineseAlias,
      bundleId: server.bundleId,
      categoryName: categoryName ?? server.categoryName,
      englishDescription: server.englishDescription,
      chineseDescription: server.chineseDescription,
      iconAssetKey: server.iconAssetKey,
      bannerAssetKey: server.bannerAssetKey,
      previewAssetKeys: server.previewAssetKeys,
      totalDownloads: server.totalDownloads,
      supportedLanguages: server.supportedLanguages,
      websiteUrl: server.websiteUrl,
      privacyUrl: server.privacyUrl,
      supportUrl: server.supportUrl,
      createdAt: server.createdAt,
      versions: server.versions,
      supportedPlatformLabels: server.supportedPlatformLabels,
      minSupportedOSVersion: server.minSupportedOSVersion,
      installerDeliveryKind: server.installerDeliveryKind,
    );
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    for (final item in raw) {
      final text = item?.toString().trim() ?? '';
      if (text.isNotEmpty) out.add(text);
    }
    return out;
  }
}
