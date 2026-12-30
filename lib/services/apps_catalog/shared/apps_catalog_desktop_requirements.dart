import 'dart:io';

import '../../../shared/constants/app_constants.dart';

/// Minimum AgentOS Desktop version requirement of an Agent Store app (API `minSupportedOSVersion`, such as `0.3.8`).
abstract final class AppsCatalogDesktopRequirements {
  AppsCatalogDesktopRequirements._();

  static String? readOptionalVersionField(Map<String, dynamic> json, String key) {
    final v = json[key];
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  /// Parse a version string into comparable integer segments (non-numeric segments are ignored).
  static List<int> parseVersionParts(String version) {
    final parts = <int>[];
    for (final m in RegExp(r'\d+').allMatches(version)) {
      parts.add(int.parse(m.group(0)!));
    }
    return parts;
  }

  static int compareVersionParts(List<int> a, List<int> b) {
    final maxLen = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < maxLen; i++) {
      final va = i < a.length ? a[i] : 0;
      final vb = i < b.length ? b[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  /// Strip suffixes such as `+build` and `-prerelease`, keeping only the main version part.
  static String stripBuildMetadata(String version) {
    var s = version.trim();
    final plus = s.indexOf('+');
    if (plus >= 0) s = s.substring(0, plus);
    final hyphen = s.indexOf('-');
    if (hyphen >= 0) s = s.substring(0, hyphen);
    return s.trim();
  }

  /// Normalize to the three-segment `major.minor.patch`, for easy aligned comparison with the server's `minSupportedOSVersion`.
  static String toThreeSegmentVersion(String version) {
    final parts = parseVersionParts(stripBuildMetadata(version));
    final major = parts.isNotEmpty ? parts[0] : 0;
    final minor = parts.length > 1 ? parts[1] : 0;
    final patch = parts.length > 2 ? parts[2] : 0;
    return '$major.$minor.$patch';
  }

  /// Whether [current] is not lower than [minimum] (both converted to three segments before comparing).
  static bool meetsMinimum(String minimum, String current) {
    return compareVersionParts(
          parseVersionParts(toThreeSegmentVersion(current)),
          parseVersionParts(toThreeSegmentVersion(minimum)),
        ) >=
        0;
  }

  static String? currentDesktopVersion() {
    try {
      final v = AppConstants.appVersion.trim();
      return v.isEmpty ? null : v;
    } catch (_) {
      return null;
    }
  }

  /// No Desktop version check when there is no `minSupportedOSVersion`.
  static bool satisfiesMinSupportedDesktopVersion(String? minSupportedOSVersion) {
    if (minSupportedOSVersion == null) return true;
    final current = currentDesktopVersion();
    if (current == null) return false;
    return meetsMinimum(minSupportedOSVersion, current);
  }

  /// Whether a catalog app can be installed / updated on the current device (platform + optional minimum Desktop version).
  static bool isCatalogAppSupported({
    required bool platformSupported,
    String? minSupportedOSVersion,
  }) {
    if (!platformSupported) return false;
    return satisfiesMinSupportedDesktopVersion(minSupportedOSVersion);
  }

  static bool currentOsInSupportedPlatforms(List<dynamic> platforms) {
    final labels = platforms
        .map((e) => e.toString().trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toList();
    if (labels.isEmpty) return false;
    if (Platform.isMacOS) return labels.any((l) => l.contains('mac'));
    if (Platform.isWindows) return labels.any((l) => l.contains('win'));
    if (Platform.isLinux) return labels.any((l) => l.contains('linux'));
    return false;
  }
}
