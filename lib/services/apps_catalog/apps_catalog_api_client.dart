import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;

import '../../../shared/logging/app_logger.dart';
import 'apps_catalog_models.dart';
import 'shared/apps_catalog_desktop_requirements.dart';
import 'shared/apps_catalog_platform.dart';
import 'shared/apps_catalog_v2_platform.dart';
import 'shared/catalog_installer_delivery_kind.dart';

/// Agent Store REST API; resource addresses use the full URLs returned by the API (xxxAssetKey).
abstract final class AppsCatalogApiClient {
  AppsCatalogApiClient._();

  static final Logger _logger = AppLogger.appStore;

  static String _apiRoot(String baseUrl) {
    final root = baseUrl.trim();
    return root.endsWith('/') ? root.substring(0, root.length - 1) : root;
  }

  static String catalogIconUrl(CatalogRemoteApp app) {
    return assetUrl(app.iconAssetKey);
  }

  /// Use the resource address (full URL) returned by the API.
  static String assetUrl(String? assetKey) {
    if (assetKey == null || assetKey.trim().isEmpty) return '';
    return assetKey.trim();
  }

  static String? currentPlatformKey() => AppsCatalogPlatform.currentPlatformKey();

  static String? currentAssetPlatformKey() => AppsCatalogPlatform.currentAssetPlatformKey();

  static Map<String, String> get platformHeaders => {
        'X-Platform': Platform.isWindows ? 'WINDOWS' : 'MAC',
      };

  static Map<String, String> get _platformHeaders => platformHeaders;

  static Future<dynamic> _getJson(Uri uri) async {
    final res = await http.get(uri, headers: _platformHeaders).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw HttpException('GET ${res.statusCode}', uri: uri);
    }
    return jsonDecode(res.body);
  }

  static List<Map<String, dynamic>> _unwrapList(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      if (decoded['success'] == false) {
        throw FormatException(decoded['message']?.toString() ?? 'API request failed');
      }
      final data = decoded['data'];
      if (data is List) {
        return data.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
    }
    if (decoded is List) {
      return decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return const [];
  }

  static CatalogPageResult<CatalogRemoteApp> _unwrapAppsPage(dynamic decoded) {
    final obj = _unwrapObject(decoded);
    if (obj == null) {
      return const CatalogPageResult(
        page: 1,
        pageSize: 20,
        total: 0,
        totalPages: 0,
        items: [],
      );
    }
    final page = int.tryParse('${obj['page']}') ?? 1;
    final pageSize = int.tryParse('${obj['pageSize']}') ?? 20;
    final total = int.tryParse('${obj['total']}') ?? 0;
    final totalPages = int.tryParse('${obj['totalPages']}') ?? 0;
    final itemsRaw = obj['items'];
    final items = <CatalogRemoteApp>[];
    if (itemsRaw is List) {
      for (final row in itemsRaw) {
        if (row is! Map) continue;
        items.add(catalogRemoteAppFromListJson(Map<String, dynamic>.from(row)));
      }
    }
    return CatalogPageResult(
      page: page,
      pageSize: pageSize,
      total: total,
      totalPages: totalPages,
      items: items,
    );
  }

  static Map<String, dynamic>? _unwrapObject(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      if (decoded['success'] == false) {
        throw FormatException(decoded['message']?.toString() ?? 'API request failed');
      }
      final data = decoded['data'];
      if (data is Map) return Map<String, dynamic>.from(data);
    }
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return null;
  }

  static String? _optionalTrimmedString(dynamic value) {
    if (value == null) return null;
    final s = value.toString().trim();
    return s.isEmpty ? null : s;
  }

  static String _legacyDescription(Map<String, dynamic> json, {CatalogRemoteApp? base}) {
    final short = _optionalTrimmedString(json['shortDescription']);
    if (short != null) return short;
    final legacy = _optionalTrimmedString(json['description']);
    if (legacy != null) return legacy;
    return base?.description ?? '';
  }

  static String? _latestReleaseNotes(Map<String, dynamic> detail) {
    final versions = detail['versions'];
    if (versions is! List || versions.isEmpty) return null;
    final first = versions.first;
    if (first is! Map) return null;
    final notes = first['releaseNotes'];
    if (notes == null) return null;
    final s = notes.toString().trim();
    return s.isEmpty ? null : s;
  }

  static bool _supportedOnDetail(
    Map<String, dynamic> detail, {
    CatalogRemoteApp? base,
  }) {
    if (!_platformSupported(detail, base: base)) return false;
    final minSupportedOSVersion = _mergedMinSupportedOSVersion(detail, base);
    return AppsCatalogDesktopRequirements.satisfiesMinSupportedDesktopVersion(
      minSupportedOSVersion,
    );
  }

  static String? _mergedMinSupportedOSVersion(
    Map<String, dynamic> detail,
    CatalogRemoteApp? base,
  ) =>
      AppsCatalogDesktopRequirements.readOptionalVersionField(
        detail,
        'minSupportedOSVersion',
      ) ??
      base?.minSupportedOSVersion;

  static CatalogRemoteApp _catalogRemoteAppFromV2Json(
    Map<String, dynamic> json, {
    CatalogRemoteApp? base,
    String? releaseNotes,
  }) {
    final displaySlice = AppsCatalogV2Platform.displayPlatformSlice(json['platforms']);
    final version = AppsCatalogV2Platform.latestVersionFromSlice(displaySlice) ??
        json['latestVersion']?.toString() ??
        base?.version ??
        '0.0.0';
    final minSupportedOSVersion =
        AppsCatalogV2Platform.minOsFromSlice(displaySlice) ?? base?.minSupportedOSVersion;
    final platformSupported =
        AppsCatalogV2Platform.currentPlatformInstallable(json['platforms']);
    final notes = releaseNotes ??
        AppsCatalogV2Platform.releaseNotesFromSlice(displaySlice) ??
        base?.releaseNotes;
    final merged = Map<String, dynamic>.from(json);
    merged['latestVersion'] = version;
    if (minSupportedOSVersion != null) {
      merged['minSupportedOSVersion'] = minSupportedOSVersion;
    }
    final app = _catalogRemoteAppFromJson(
      merged,
      base: base,
      releaseNotes: notes,
      platformSupportedOverride: platformSupported,
    );
    return app;
  }

  static CatalogRemoteApp _catalogRemoteAppFromJson(
    Map<String, dynamic> json, {
    CatalogRemoteApp? base,
    String? releaseNotes,
    bool? platformSupportedOverride,
  }) {
    if (json['platforms'] is List &&
        json['latestVersion'] == null &&
        platformSupportedOverride == null) {
      return _catalogRemoteAppFromV2Json(json, base: base, releaseNotes: releaseNotes);
    }
    final id = json['id']?.toString().trim() ?? base?.id ?? '';
    final folder = _storageFolder(json);
    final storage = folder.isNotEmpty ? folder : (base?.catalogStorageFolder ?? id);
    final platformSupported =
        platformSupportedOverride ?? _platformSupported(json, base: base);
    final minSupportedOSVersion = _mergedMinSupportedOSVersion(json, base);
    final fullySupported = AppsCatalogDesktopRequirements.isCatalogAppSupported(
      platformSupported: platformSupported,
      minSupportedOSVersion: minSupportedOSVersion,
    );
    final installerDeliveryKind = AppsCatalogV2Platform.resolveInstallerDeliveryKind(
      json,
    );
    return CatalogRemoteApp(
      catalogStorageFolder: storage,
      id: id.isNotEmpty ? id : storage,
      name: json['name'] as String? ?? base?.name ?? id,
      chineseAlias: _optionalTrimmedString(json['chineseAlias']) ?? base?.chineseAlias,
      version: json['latestVersion']?.toString() ??
          json['version']?.toString() ??
          base?.version ??
          '0.0.0',
      description: _legacyDescription(json, base: base),
      shortDescription: _optionalTrimmedString(json['shortDescription']),
      englishDescription: _optionalTrimmedString(json['englishDescription']),
      chineseDescription: _optionalTrimmedString(json['chineseDescription']),
      categoryName: json['categoryName'] as String? ?? base?.categoryName,
      iconAssetKey: json['iconAssetKey'] as String? ?? base?.iconAssetKey,
      platformBinaryRelative: base?.platformBinaryRelative,
      platformSupported: platformSupported,
      minSupportedOSVersion: minSupportedOSVersion,
      supportedOnThisPlatform: fullySupported,
      releaseNotes: releaseNotes ?? base?.releaseNotes,
      installerDeliveryKind: installerDeliveryKind,
    );
  }

  /// For external callers such as install validation: platform + optional minimum AgentOS Desktop version.
  static bool isSupportedOnDetail(
    Map<String, dynamic> detail, {
    CatalogRemoteApp? base,
  }) =>
      _supportedOnDetail(detail, base: base);

  static bool _platformSupported(
    Map<String, dynamic> detail, {
    CatalogRemoteApp? base,
  }) {
    if (detail['platforms'] is List) {
      return AppsCatalogV2Platform.currentPlatformInstallable(detail['platforms']);
    }
    final assetKeys = _readAssetKeys(detail);
    final pk = currentAssetPlatformKey();
    if (pk != null && assetKeys.isNotEmpty) {
      final rel = assetKeys[pk];
      if (rel != null && rel.toString().trim().isNotEmpty) return true;
    }

    final platforms = detail['supportedPlatforms'];
    if (platforms is List && platforms.isNotEmpty) {
      return AppsCatalogDesktopRequirements.currentOsInSupportedPlatforms(platforms);
    }

    return base?.platformSupported ?? false;
  }

  static Map<String, String> _readAssetKeys(Map<String, dynamic> detail) {
    final raw = detail['assetKeys'];
    if (raw is! Map) return {};
    final out = <String, String>{};
    for (final e in raw.entries) {
      final k = e.key?.toString() ?? '';
      final v = e.value?.toString().trim() ?? '';
      if (k.isNotEmpty && v.isNotEmpty) out[k] = v;
    }
    return out;
  }

  static String _storageFolder(Map<String, dynamic> json) {
    final slug = json['slug'] as String?;
    if (slug != null && slug.trim().isNotEmpty) return slug.trim();
    return json['id']?.toString().trim() ?? '';
  }

  static CatalogRemoteApp catalogRemoteAppFromListJson(Map<String, dynamic> json) {
    return _catalogRemoteAppFromJson(json);
  }

  static CatalogRemoteApp catalogRemoteAppFromDetail(
    Map<String, dynamic> detail, {
    CatalogRemoteApp? base,
  }) {
    return _catalogRemoteAppFromJson(
      detail,
      base: base,
      releaseNotes: _latestReleaseNotes(detail) ?? base?.releaseNotes,
    );
  }

  /// `GET /agent-store/api/v2/apps`
  static Future<CatalogPageResult<CatalogRemoteApp>> fetchAppsPageV2(
    String baseUrl, {
    int page = 1,
    int pageSize = 20,
    String? keyword,
    String? locale,
  }) async {
    final root = _apiRoot(baseUrl);
    final query = <String, String>{
      'page': '${page < 1 ? 1 : page}',
      'pageSize': '${pageSize.clamp(1, 100)}',
      'platforms': AppsCatalogV2Platform.desktopPlatformsQuery,
    };
    final kw = keyword?.trim();
    if (kw != null && kw.isNotEmpty) query['keyword'] = kw;
    final loc = locale?.trim();
    if (loc != null && loc.isNotEmpty) query['locale'] = loc.startsWith('zh') ? 'zh' : 'en';
    final uri = Uri.parse('$root/agent-store/api/v2/apps').replace(queryParameters: query);
    final decoded = await _getJson(uri);
    return _unwrapAppsPage(decoded);
  }

  /// `GET /agent-store/api/v2/categories`
  static Future<List<AgentStoreCategory>> fetchCategoriesV2(String baseUrl) async {
    final root = _apiRoot(baseUrl);
    final uri = Uri.parse('$root/agent-store/api/v2/categories');
    final decoded = await _getJson(uri);
    final rows = _unwrapList(decoded);
    return _parseCategoryRows(rows);
  }

  /// `GET /agent-store/api/v2/categories/{id}/apps`
  static Future<CatalogPageResult<CatalogRemoteApp>> fetchCategoryAppsPageV2(
    String baseUrl,
    String categoryId, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final id = categoryId.trim();
    final root = _apiRoot(baseUrl);
    final uri = Uri.parse('$root/agent-store/api/v2/categories/${Uri.encodeComponent(id)}/apps')
        .replace(queryParameters: {
      'page': '${page < 1 ? 1 : page}',
      'pageSize': '${pageSize.clamp(1, 100)}',
      'platforms': AppsCatalogV2Platform.desktopPlatformsQuery,
    });
    final decoded = await _getJson(uri);
    return _unwrapAppsPage(decoded);
  }

  static List<AgentStoreCategory> _parseCategoryRows(List<Map<String, dynamic>> rows) {
    final out = <AgentStoreCategory>[];
    for (final row in rows) {
      final name = row['name']?.toString().trim() ??
          row['categoryName']?.toString().trim() ??
          row['title']?.toString().trim() ??
          '';
      if (name.isEmpty) continue;
      final id = row['id']?.toString().trim() ?? name;
      final englishName = row['englishName']?.toString().trim();
      out.add(AgentStoreCategory(
        id: id,
        name: name,
        englishName: englishName != null && englishName.isNotEmpty ? englishName : null,
      ));
    }
    return out;
  }

  /// `GET /agent-store/api/categories` (compatible)
  static Future<List<AgentStoreCategory>> fetchCategories(String baseUrl) async {
    final root = _apiRoot(baseUrl);
    final uri = Uri.parse('$root/agent-store/api/categories');
    final decoded = await _getJson(uri);
    final rows = _unwrapList(decoded);
    final out = <AgentStoreCategory>[];
    for (final row in rows) {
      final name = row['name']?.toString().trim() ??
          row['categoryName']?.toString().trim() ??
          row['title']?.toString().trim() ??
          '';
      if (name.isEmpty) continue;
      final id = row['id']?.toString().trim() ?? name;
      final englishName = row['englishName']?.toString().trim();
      out.add(AgentStoreCategory(
        id: id,
        name: name,
        englishName: englishName != null && englishName.isNotEmpty ? englishName : null,
      ));
    }
    return out;
  }

  /// `GET /agent-store/api/v2/apps/{appId}`
  static Future<Map<String, dynamic>?> fetchAppDetail(String baseUrl, String appId) async {
    final id = appId.trim();
    if (id.isEmpty) return null;
    final root = _apiRoot(baseUrl);
    final uri = Uri.parse('$root/agent-store/api/v2/apps/${Uri.encodeComponent(id)}')
        .replace(queryParameters: {
      'platforms': AppsCatalogV2Platform.desktopPlatformsQuery,
    });
    try {
      final decoded = await _getJson(uri);
      return _unwrapObject(decoded);
    } catch (e) {
      _logger.fine('Failed to fetch app details $id: $e');
      return null;
    }
  }

  static CatalogPageResult<CatalogAppVersionInfo> fetchAppVersionsPageFromData(
    dynamic decoded,
  ) {
    final obj = _unwrapObject(decoded);
    if (obj == null) {
      return const CatalogPageResult(
        page: 1,
        pageSize: 20,
        total: 0,
        totalPages: 0,
        items: [],
      );
    }
    final page = int.tryParse('${obj['page']}') ?? 1;
    final pageSize = int.tryParse('${obj['pageSize']}') ?? 20;
    final total = int.tryParse('${obj['total']}') ?? 0;
    final totalPages = int.tryParse('${obj['totalPages']}') ?? 0;
    final itemsRaw = obj['items'];
    final items = <CatalogAppVersionInfo>[];
    if (itemsRaw is List) {
      for (final item in itemsRaw) {
        if (item is! Map) continue;
        final m = Map<String, dynamic>.from(item);
        items.add(
          CatalogAppVersionInfo(
            id: m['id']?.toString() ?? '',
            version: m['version']?.toString() ?? '',
            reviewStatus: m['reviewStatus']?.toString() ?? '',
            supportedLanguages: m['supportedLanguages']?.toString() ?? '',
            releaseNotes: m['releaseNotes']?.toString() ?? '',
            createdAt: m['createdAt']?.toString() ?? m['updatedAt']?.toString() ?? '',
          ),
        );
      }
    }
    return CatalogPageResult(
      page: page,
      pageSize: pageSize,
      total: total,
      totalPages: totalPages,
      items: items,
    );
  }

  /// `GET /agent-store/api/v2/apps/{appId}/versions`
  static Future<CatalogPageResult<CatalogAppVersionInfo>> fetchAppVersionsPageV2(
    String baseUrl,
    String appId, {
    int page = 1,
    int pageSize = 20,
    String? platforms,
  }) async {
    final id = appId.trim();
    final root = _apiRoot(baseUrl);
    final query = <String, String>{
      'page': '${page < 1 ? 1 : page}',
      'pageSize': '${pageSize.clamp(1, 100)}',
    };
    final p = platforms?.trim();
    if (p != null && p.isNotEmpty) query['platforms'] = p;
    final uri = Uri.parse('$root/agent-store/api/v2/apps/${Uri.encodeComponent(id)}/versions')
        .replace(queryParameters: query);
    final decoded = await _getJson(uri);
    return fetchAppVersionsPageFromData(decoded);
  }

  /// `POST /agent-store/api/v2/apps/statuses`
  static Future<List<CatalogStoreStatus>> fetchAppStatusesV2(
    String baseUrl,
    List<String> appIds,
  ) async {
    final cleaned = <String>[];
    final seen = <String>{};
    for (final raw in appIds) {
      final id = raw.trim();
      if (!RegExp(r'^\d+$').hasMatch(id) || seen.contains(id)) continue;
      seen.add(id);
      cleaned.add(id);
    }
    if (cleaned.isEmpty) return const [];

    final root = _apiRoot(baseUrl);
    final uri = Uri.parse('$root/agent-store/api/v2/apps/statuses');
    final results = <CatalogStoreStatus>[];
    const chunkSize = 100;
    for (var i = 0; i < cleaned.length; i += chunkSize) {
      final end = (i + chunkSize < cleaned.length) ? i + chunkSize : cleaned.length;
      final chunk = cleaned.sublist(i, end);
      final res = await http
          .post(
            uri,
            headers: {
              ..._platformHeaders,
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({
              'appIds': [for (final id in chunk) int.parse(id)],
            }),
          )
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw HttpException('POST ${res.statusCode}', uri: uri);
      }
      final decoded = jsonDecode(res.body);
      final rows = _unwrapList(decoded);
      for (final row in rows) {
        results.add(
          CatalogStoreStatus(
            id: row['id']?.toString() ?? '',
            status: row['status']?.toString() ?? '',
            latestVersion: row['latestVersion']?.toString(),
          ),
        );
      }
    }
    return results;
  }

  /// Consistent with [parseAppDetailData]: prefer the slice of the currently displayed platform, then fall back to the top level of the details.
  static String? supportedLanguagesFromDetail(Map<String, dynamic> detail) {
    final displaySlice = AppsCatalogV2Platform.displayPlatformSlice(detail['platforms']);
    return displaySlice?['supportedLanguages']?.toString() ??
        detail['supportedLanguages'] as String?;
  }

  /// `supportedPlatforms` written to the local `app.json` (the API array first, otherwise derived from platforms/assetKeys).
  static List<String> supportedPlatformsForAppJson(Map<String, dynamic> detail) {
    final supportedPlatforms = detail['supportedPlatforms'];
    if (supportedPlatforms is List && supportedPlatforms.isNotEmpty) {
      final out = <String>[];
      for (final item in supportedPlatforms) {
        final label = item?.toString().trim() ?? '';
        if (label.isNotEmpty) out.add(label);
      }
      if (out.isNotEmpty) return out;
    }
    return _supportedPlatformLabelsFromDetail(detail);
  }

  static List<String> _supportedPlatformLabelsFromDetail(Map<String, dynamic> detail) {
    final supportedPlatforms = detail['supportedPlatforms'];
    if (supportedPlatforms is List && supportedPlatforms.isNotEmpty) {
      final out = <String>[];
      for (final item in supportedPlatforms) {
        final label = item?.toString().trim() ?? '';
        if (label.isNotEmpty) out.add(label);
      }
      if (out.isNotEmpty) return out;
    }
    final platforms = detail['platforms'];
    if (platforms is List && platforms.isNotEmpty) {
      final seen = <String>{};
      final out = <String>[];
      void addLabel(String raw) {
        final upper = raw.toUpperCase();
        final label = upper.contains('MAC') || upper.contains('DARWIN')
            ? 'macOS'
            : upper.contains('WIN')
                ? 'Windows'
                : raw;
        if (label.isNotEmpty && seen.add(label.toLowerCase())) out.add(label);
      }
      for (final item in platforms) {
        if (item is Map) {
          addLabel(item['displayName']?.toString() ?? item['platform']?.toString() ?? '');
        }
      }
      if (out.isNotEmpty) return out;
    }
    final assetKeys = detail['assetKeys'];
    if (assetKeys is Map) {
      return _supportedPlatformLabels(Map<String, dynamic>.from(assetKeys));
    }
    return const [];
  }

  static List<String> _supportedPlatformLabels(Map<String, dynamic>? assetKeys) {
    if (assetKeys == null) return const [];
    final out = <String>[];
    void add(String key, String label) {
      final v = assetKeys[key];
      if (v != null && v.toString().trim().isNotEmpty) out.add(label);
    }
    add('darwinArm64', 'macOS');
    add('darwinX64', 'macOS');
    add('windowsX64', 'Windows');
    add('windowsArm64', 'Windows');
    add('linuxX64', 'Linux');
    add('linuxArm64', 'Linux');
    return out;
  }

  static List<String> _parsePreviewAssetKeys(dynamic raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    for (final item in raw) {
      final s = item?.toString().trim() ?? '';
      if (s.isNotEmpty) out.add(s);
    }
    return out;
  }

  static CatalogAppDetailData parseAppDetailData(
    Map<String, dynamic> detail, {
    CatalogRemoteApp? base,
    List<CatalogAppVersionInfo> versions = const [],
  }) {
    final displaySlice = AppsCatalogV2Platform.displayPlatformSlice(detail['platforms']);
    final platformReleasedAt =
        AppsCatalogV2Platform.lastApprovedAtFromSlice(displaySlice);
    final previewAssetKeys = AppsCatalogV2Platform.resolvePreviewAssetKeys(detail);
    final minSupportedOSVersion = AppsCatalogV2Platform.minOsFromSlice(displaySlice) ??
        _mergedMinSupportedOSVersion(detail, base);
    final latestVersion = AppsCatalogV2Platform.latestVersionFromSlice(displaySlice) ??
        detail['latestVersion']?.toString() ??
        base?.version ??
        '0.0.0';
    final supportedLanguages = supportedLanguagesFromDetail(detail);
    final installerDeliveryKind =
        AppsCatalogV2Platform.installerDeliveryKindForPlatforms(detail['platforms']);
    return CatalogAppDetailData(
      id: detail['id']?.toString() ?? '',
      name: detail['name'] as String? ?? '',
      chineseAlias: detail['chineseAlias'] as String?,
      bundleId: detail['bundleId'] as String?,
      developerName: detail['developerName']?.toString() ?? '',
      categoryName: detail['categoryName'] as String?,
      shortDescription: detail['shortDescription']?.toString() ?? '',
      englishDescription: detail['englishDescription'] as String?,
      chineseDescription: detail['chineseDescription'] as String?,
      iconAssetKey: detail['iconAssetKey'] as String?,
      bannerAssetKey: detail['bannerAssetKey'] as String?,
      previewAssetKeys: previewAssetKeys.isNotEmpty
          ? previewAssetKeys
          : _parsePreviewAssetKeys(detail['previewAssetKeys']),
      latestVersion: latestVersion,
      totalDownloads: detail['totalDownloads']?.toString(),
      supportedLanguages: supportedLanguages,
      websiteUrl: detail['websiteUrl'] as String?,
      privacyUrl: detail['privacyUrl'] as String?,
      supportUrl: detail['supportUrl'] as String?,
      updatedAt: platformReleasedAt ?? '',
      platformReleasedAt: platformReleasedAt,
      createdAt: detail['createdAt']?.toString(),
      versions: versions,
      supportedPlatformLabels: _supportedPlatformLabelsFromDetail(detail),
      minSupportedOSVersion: minSupportedOSVersion,
      installerDeliveryKind: installerDeliveryKind,
    );
  }

  /// Assemble one entry from the detail API (install / update / partial refresh)
  static Future<CatalogRemoteApp?> fetchCatalogAppEntry(String baseUrl, String appId) async {
    final detail = await fetchAppDetail(baseUrl, appId);
    if (detail == null) return null;
    return catalogRemoteAppFromDetail(detail);
  }

  /// Convert the details to a local `app.json` (written to the install directory; contains a `platforms` placeholder, with relative paths filled in after install)
  static Map<String, dynamic> appJsonFromStoreDetail(
    Map<String, dynamic> detail, {
    required String platformKey,
    String? platformBinaryRelative,
    String? installerDeliveryKind,
  }) {
    final id = detail['id']?.toString().trim() ?? '';
    final displaySlice = AppsCatalogV2Platform.displayPlatformSlice(detail['platforms']);
    final platformReleasedAt =
        AppsCatalogV2Platform.lastApprovedAtFromSlice(displaySlice);
    final out = <String, dynamic>{
      'id': id,
      'name': detail['name'],
      'version': AppsCatalogV2Platform.latestVersionFromSlice(
            AppsCatalogV2Platform.displayPlatformSlice(detail['platforms']),
          ) ??
          detail['latestVersion']?.toString() ??
          detail['version']?.toString() ??
          '0.0.0',
      'description': _legacyDescription(detail),
      'slug': detail['slug'],
      'bundleId': detail['bundleId'],
      'developerName': detail['developerName'],
      'categoryName': detail['categoryName'],
      'shortDescription': detail['shortDescription'],
      'englishDescription': detail['englishDescription'],
      'chineseDescription': detail['chineseDescription'],
      'chineseAlias': detail['chineseAlias'],
      'iconAssetKey': detail['iconAssetKey'],
      'bannerAssetKey': detail['bannerAssetKey'],
      'latestVersion': detail['latestVersion'],
      'status': detail['status'],
      'supportedLanguages': supportedLanguagesFromDetail(detail),
      if (platformReleasedAt != null) 'updatedAt': platformReleasedAt,
      'createdAt': detail['createdAt'],
    };
    final platformsForJson = supportedPlatformsForAppJson(detail);
    if (platformsForJson.isNotEmpty) {
      out['supportedPlatforms'] = platformsForJson;
    }
    out.removeWhere((_, v) => v == null);

    final delivery = CatalogInstallerDeliveryKind.normalize(
      installerDeliveryKind ??
          AppsCatalogV2Platform.installerDeliveryKindForPlatforms(detail['platforms']),
    );
    out['installerDeliveryKind'] = delivery;

    if (platformBinaryRelative != null && platformBinaryRelative.isNotEmpty) {
      out['platforms'] = {platformKey: platformBinaryRelative};
    }

    return out;
  }

  static String installerDeliveryKindFromDetail(Map<String, dynamic> detail) {
    return AppsCatalogV2Platform.installerDeliveryKindForPlatforms(detail['platforms']);
  }

  static String _nativeInstallerFileName(String assetKey, String platformKey) {
    final fileUri = Uri.parse(assetUrl(assetKey));
    final base = path.basename(fileUri.path);
    if (base.isNotEmpty) return base;
    if (platformKey.startsWith('windows')) {
      return 'installer.exe';
    }
    return 'installer.dmg';
  }

  static String? platformAssetKeyFromDetail(Map<String, dynamic> detail) {
    final v2Key = AppsCatalogV2Platform.installerKeyFromSlice(
      AppsCatalogV2Platform.currentPlatformSlice(detail['platforms']),
    );
    if (v2Key != null && v2Key.isNotEmpty) return v2Key;
    final pk = currentAssetPlatformKey();
    if (pk == null) return null;
    return _readAssetKeys(detail)[pk];
  }

  /// Download the dmg/exe installer to `{platformKey}/` under [extractDir].
  static Future<String?> downloadNativeInstallerAsset({
    required String assetKey,
    required String platformKey,
    required Directory extractDir,
    void Function(double? fraction)? onProgress,
    Future<void> Function()? waitWhilePaused,
  }) async {
    final fileUri = Uri.parse(assetUrl(assetKey));
    if (fileUri.toString().isEmpty) return null;

    if (extractDir.existsSync()) {
      await extractDir.delete(recursive: true);
    }
    await extractDir.create(recursive: true);

    final fileName = _nativeInstallerFileName(assetKey, platformKey);
    final platformDst = Directory(path.join(extractDir.path, platformKey));
    await platformDst.create(recursive: true);
    final destFile = File(path.join(platformDst.path, fileName));

    final client = http.Client();
    try {
      final request = http.Request('GET', fileUri)..headers.addAll(_platformHeaders);
      final streamed = await client.send(request).timeout(const Duration(minutes: 15));
      if (streamed.statusCode != 200) {
        throw HttpException('GET asset ${streamed.statusCode}', uri: fileUri);
      }

      final totalBytes = streamed.contentLength;
      final sink = destFile.openWrite();
      var received = 0;
      try {
        await for (final chunk in streamed.stream) {
          final pause = waitWhilePaused;
          if (pause != null) {
            await pause();
          }
          sink.add(chunk);
          received += chunk.length;
          if (totalBytes != null && totalBytes > 0) {
            onProgress?.call((received / totalBytes).clamp(0.0, 1.0));
          } else {
            onProgress?.call(null);
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      if (Platform.isMacOS) {
        await Process.run('xattr', ['-cr', destFile.path]);
      }
      return destFile.path;
    } finally {
      client.close();
    }
  }

  /// Download the platform package zip and extract it to `{platformKey}/` under [extractDir]
  static Future<String?> downloadPlatformAsset({
    required String assetKey,
    required String platformKey,
    required String? platformBinaryRelative,
    required Directory extractDir,
    void Function(double? fraction)? onProgress,
    Future<void> Function()? waitWhilePaused,
  }) async {
    final fileUri = Uri.parse(assetUrl(assetKey));
    if (fileUri.toString().isEmpty) return null;

    if (extractDir.existsSync()) {
      await extractDir.delete(recursive: true);
    }
    await extractDir.create(recursive: true);

    final workParent = extractDir.parent.path;
    final zipPath = path.join(workParent, '_${platformKey}_store_dl.zip');
    final zipFile = File(zipPath);
    final stage = Directory(path.join(workParent, '_${platformKey}_store_stage'));

    final client = http.Client();
    try {
      final request = http.Request('GET', fileUri)..headers.addAll(_platformHeaders);
      final streamed = await client.send(request).timeout(const Duration(minutes: 15));
      if (streamed.statusCode != 200) {
        throw HttpException('GET asset ${streamed.statusCode}', uri: fileUri);
      }

      final totalBytes = streamed.contentLength;
      if (await zipFile.exists()) {
        await zipFile.delete();
      }
      final sink = zipFile.openWrite();
      var received = 0;
      try {
        await for (final chunk in streamed.stream) {
          final pause = waitWhilePaused;
          if (pause != null) {
            await pause();
          }
          sink.add(chunk);
          received += chunk.length;
          if (totalBytes != null && totalBytes > 0) {
            onProgress?.call((received / totalBytes).clamp(0.0, 1.0));
          } else {
            onProgress?.call(null);
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      if (await stage.exists()) {
        await stage.delete(recursive: true);
      }
      await stage.create(recursive: true);

      await _extractPlatformZipToDirectory(zipPath, stage.path);

      final platformDst = Directory(path.join(extractDir.path, platformKey));
      if (await platformDst.exists()) {
        await platformDst.delete(recursive: true);
      }
      await platformDst.create(recursive: true);

      final nestedPlatform = Directory(path.join(stage.path, platformKey));
      if (await nestedPlatform.exists()) {
        await _copyCatalogPlatformTree(nestedPlatform, platformDst);
      } else {
        await _copyCatalogPlatformTree(stage, platformDst);
      }
    } finally {
      client.close();
      try {
        if (await zipFile.exists()) {
          await zipFile.delete();
        }
      } catch (e) {
        _logger.fine('Failed to delete platform zip temp file: $e');
      }
      try {
        if (await stage.exists()) {
          await stage.delete(recursive: true);
        }
      } catch (e) {
        _logger.fine('Failed to delete extraction staging directory: $e');
      }
    }

    var rel = platformBinaryRelative;
    rel ??= await AppsCatalogPlatform.discoverPlatformBinaryRelative(extractDir.path, platformKey);
    if (rel == null) return null;

    return AppsCatalogPlatform.findExtractedCatalogBinary(
      extractDir.path,
      catalogStorageFolder: '',
      platformBinaryRelative: rel,
    );
  }

  static Directory resolvedPlatformDirectoryForCatalogExtract(
    String extractRootAbs,
    String platformKey,
    String resolvedBinaryAbs,
  ) =>
      AppsCatalogPlatform.resolvedPlatformDirectoryForCatalogExtract(
        extractRootAbs,
        platformKey,
        resolvedBinaryAbs,
      );

  static Future<void> _extractPlatformZipToDirectory(String zipFilePath, String outDir) async {
    if (Platform.isMacOS) {
      final ditto = await Process.run('ditto', [
        '-x',
        '-k',
        '--rsrc',
        '--sequesterRsrc',
        zipFilePath,
        outDir,
      ]);
      if (ditto.exitCode != 0) {
        _logger.warning('ditto failed to extract platform zip, falling back to archive: ${ditto.stderr}');
        final bytes = await File(zipFilePath).readAsBytes();
        final archive = ZipDecoder().decodeBytes(bytes);
        await extractArchiveToDisk(archive, outDir);
      }
    } else {
      final bytes = await File(zipFilePath).readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);
      await extractArchiveToDisk(archive, outDir);
    }
  }

  static Future<void> _copyCatalogPlatformTree(Directory src, Directory dst) async {
    if (Platform.isMacOS) {
      final ditto = await Process.run('ditto', [src.path, dst.path]);
      if (ditto.exitCode != 0) {
        _logger.warning('ditto failed to organize platform directory, falling back to recursive copy: ${ditto.stderr}');
        await _copyCatalogPlatformTreeFallback(src, dst);
      }
    } else {
      await _copyCatalogPlatformTreeFallback(src, dst);
    }
  }

  static Future<void> _copyCatalogPlatformTreeFallback(Directory src, Directory dst) async {
    await dst.create(recursive: true);
    await for (final entity in src.list(recursive: false, followLinks: false)) {
      final name = path.basename(entity.path);
      final outPath = path.join(dst.path, name);
      if (entity is Directory) {
        await _copyCatalogPlatformTreeFallback(Directory(entity.path), Directory(outPath));
      } else if (entity is File) {
        await File(entity.path).copy(outPath);
      } else if (entity is Link) {
        final target = await Link(entity.path).target();
        final outLink = Link(outPath);
        if (await outLink.exists()) {
          await outLink.delete();
        }
        await outLink.create(target, recursive: false);
      }
    }
  }
}
