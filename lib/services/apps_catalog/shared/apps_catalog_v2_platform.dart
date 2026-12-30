import 'dart:io';

import 'catalog_installer_delivery_kind.dart';

/// Agent Store v2 `platforms[]` parsing: Desktop prefers the current MAC/WINDOWS, then falls back to the other desktop platform.
abstract final class AppsCatalogV2Platform {
  AppsCatalogV2Platform._();

  static const String desktopPlatformsQuery = 'MAC,WINDOWS';

  static String get currentStorePlatform =>
      Platform.isWindows ? 'WINDOWS' : 'MAC';

  static String get otherStorePlatform =>
      currentStorePlatform == 'MAC' ? 'WINDOWS' : 'MAC';

  static Map<String, dynamic>? _sliceForPlatform(
    dynamic platformsRaw,
    String platform,
  ) {
    if (platformsRaw is! List) return null;
    for (final item in platformsRaw) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final p = (m['platform']?.toString() ?? '').trim().toUpperCase();
      if (p == platform) return m;
    }
    return null;
  }

  /// For display: the current platform's record first if present, otherwise the other desktop platform.
  static Map<String, dynamic>? displayPlatformSlice(dynamic platformsRaw) {
    return _sliceForPlatform(platformsRaw, currentStorePlatform) ??
        _sliceForPlatform(platformsRaw, otherStorePlatform);
  }

  /// Current platform only (no fallback).
  static Map<String, dynamic>? currentPlatformSlice(dynamic platformsRaw) {
    return _sliceForPlatform(platformsRaw, currentStorePlatform);
  }

  static bool currentPlatformInstallable(dynamic platformsRaw) {
    final slice = currentPlatformSlice(platformsRaw);
    if (slice == null) return false;
    final status = (slice['status']?.toString() ?? '').trim().toUpperCase();
    if (status != 'PUBLISHED') return false;
    final key = slice['installerAssetKey']?.toString().trim() ?? '';
    return key.isNotEmpty;
  }

  static String? latestVersionFromSlice(Map<String, dynamic>? slice) {
    final v = slice?['latestVersion']?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  static String? minOsFromSlice(Map<String, dynamic>? slice) {
    final v = slice?['minSupportedOsVersion']?.toString().trim() ??
        slice?['minSupportedOSVersion']?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  static String? releaseNotesFromSlice(Map<String, dynamic>? slice) {
    final v = slice?['releaseNotes']?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  /// Platform publish time after approval (`lastApprovedAt` on the display platform slice).
  static String? lastApprovedAtFromSlice(Map<String, dynamic>? slice) {
    final v = slice?['lastApprovedAt']?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  static List<String> screenshotKeysFromSlice(Map<String, dynamic>? slice) {
    final raw = slice?['screenshotAssetKeys'];
    if (raw is! List) return const [];
    final out = <String>[];
    for (final item in raw) {
      final s = item?.toString().trim() ?? '';
      if (s.isNotEmpty) out.add(s);
    }
    return out;
  }

  static String? installerKeyFromSlice(Map<String, dynamic>? slice) {
    final v = slice?['installerAssetKey']?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  /// Delivery method of the current platform; defaults to [CatalogInstallerDeliveryKind.package].
  static String installerDeliveryKindFromSlice(Map<String, dynamic>? slice) {
    return CatalogInstallerDeliveryKind.normalize(
      slice?['installerDeliveryKind']?.toString(),
    );
  }

  static String installerDeliveryKindForPlatforms(dynamic platformsRaw) {
    if (platformsRaw is Map) {
      return installerDeliveryKindFromSlice(
        Map<String, dynamic>.from(platformsRaw),
      );
    }
    return installerDeliveryKindFromSlice(
      currentPlatformSlice(platformsRaw),
    );
  }

  /// List/detail JSON: root fields + current platform `platforms[]`.
  static String resolveInstallerDeliveryKind(Map<String, dynamic> json) {
    final root = json['installerDeliveryKind']?.toString();
    if (root != null && root.trim().isNotEmpty) {
      return CatalogInstallerDeliveryKind.normalize(root);
    }
    return installerDeliveryKindForPlatforms(json['platforms']);
  }

  static bool currentPlatformIsNativeInstaller(dynamic platformsRaw) {
    return CatalogInstallerDeliveryKind.isNativeInstaller(
      installerDeliveryKindForPlatforms(platformsRaw),
    );
  }

  /// Detail screenshots: current platform screenshot -> other platform screenshot -> `previewAssetKeys`.
  static List<String> resolvePreviewAssetKeys(
    Map<String, dynamic> detail,
  ) {
    final platforms = detail['platforms'];
    final current = currentPlatformSlice(platforms);
    final other = _sliceForPlatform(platforms, otherStorePlatform);
    for (final slice in [current, other]) {
      final shots = screenshotKeysFromSlice(slice);
      if (shots.isNotEmpty) return shots;
    }
    final preview = detail['previewAssetKeys'];
    if (preview is List) {
      final out = <String>[];
      for (final item in preview) {
        final s = item?.toString().trim() ?? '';
        if (s.isNotEmpty) out.add(s);
      }
      if (out.isNotEmpty) return out;
    }
    return const [];
  }

  /// platforms of the version history request: only the current one if the current platform has a slice, otherwise the other desktop platform.
  static String versionsPlatformsQuery(Map<String, dynamic>? detail) {
    if (detail != null && currentPlatformSlice(detail['platforms']) != null) {
      return currentStorePlatform;
    }
    return otherStorePlatform;
  }
}
