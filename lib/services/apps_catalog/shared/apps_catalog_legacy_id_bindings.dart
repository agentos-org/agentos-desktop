import 'package:flutter/foundation.dart' show kDebugMode;

/// Binding table between English legacy install ids and Agent Store numeric catalog ids.
///
/// Only used for lookup and update matching of **installed** apps; new apps downloaded from the Agent Store use the numeric id directly.
/// Numeric ids differ between the debug / release environments, so the tables are maintained separately.
///
/// Sandbox `app.json` (after a legacy update):
/// - [kCatalogAppIdKey]: release numeric id
/// - [kCatalogAppIdDebugKey]: debug numeric id
abstract final class AppsCatalogLegacyIdBindings {
  AppsCatalogLegacyIdBindings._();

  static const String kCatalogAppIdKey = 'catalogAppId';
  static const String kCatalogAppIdDebugKey = 'catalogAppId_debug';

  /// debug environment: English id -> numeric catalog id
  static const Map<String, String> _debugLegacyToCatalog = {
    'agentos-chat': '2064882995293638657',
    'bret-browser': '2066373056619114497',
    'cory-text': '2066374173952339970',
    'fenn-files': '2066371795488370689',
    'toney-music': '2066406786326884354',
    'enya-memo': '2066416957610553345',
    'moss-office': '2066415679153139714',
  };

  /// release environment: English id -> numeric catalog id
  static const Map<String, String> _releaseLegacyToCatalog = {
    'agentos-chat': '2080110798767742978',
    'bret-browser': '2080113072726433794',
    'cory-text': '2080115081982599169',
    'fenn-files': '2080117314170216449',
    'toney-music': '2080115096461336577',
    'enya-memo': '2080116727412252673',
    'moss-office': '2080117672581881858',
    'devi-code': '2080116007392862209',
    'oban-code': '2080117027388874753',
    'xavi-claw': '2080112477810548737',
    'rams-design': '2080115795022667778',
    'vela-cut': '2080114339469156353',
    'kora-note': '2080119854165221377',
    'herb-scad': '2080118384724369410',
    'wynn-wiki': '2080113315312394242',
    'code-switch': '2080114355218767874',
    'juno-draw': '2080119047747362818',
    'yoo-time': '2080110680706473985',
    'pipe-slides': '2080116578321522690',
    'harness': '2123680057426714625',
  };

  static String? _trimmed(String? value) {
    final s = value?.trim();
    return s == null || s.isEmpty ? null : s;
  }

  /// English legacy id -> numeric catalog id of the current build environment.
  static String? catalogIdForLegacy(String legacyId) {
    return kDebugMode
        ? catalogIdForLegacyDebug(legacyId)
        : catalogIdForLegacyRelease(legacyId);
  }

  static String? catalogIdForLegacyDebug(String legacyId) {
    final id = legacyId.trim();
    if (id.isEmpty) return null;
    return _debugLegacyToCatalog[id];
  }

  static String? catalogIdForLegacyRelease(String legacyId) {
    final id = legacyId.trim();
    if (id.isEmpty) return null;
    return _releaseLegacyToCatalog[id];
  }

  /// Catalog id -> local install directory id (the English id when a legacy binding exists, otherwise the catalog id).
  static String localInstallIdForCatalogApp({required String catalogId}) {
    final id = catalogId.trim();
    if (id.isEmpty) return catalogId;
    return legacyIdForCatalog(id) ?? id;
  }

  /// Numeric catalog id -> English legacy id (looked up in both the debug / release tables).
  static String? legacyIdForCatalog(String catalogId) {
    final id = catalogId.trim();
    if (id.isEmpty) return null;
    for (final table in [_debugLegacyToCatalog, _releaseLegacyToCatalog]) {
      for (final e in table.entries) {
        if (e.value == id) return e.key;
      }
    }
    return null;
  }

  /// Get the catalog numeric id recorded in the sandbox for the current build environment.
  static String? catalogIdForCurrentEnv({
    String? storedCatalogAppId,
    String? storedCatalogAppIdDebug,
  }) {
    return kDebugMode
        ? _trimmed(storedCatalogAppIdDebug)
        : _trimmed(storedCatalogAppId);
  }

  static bool _isNumericCatalogId(String? id) =>
      id != null && RegExp(r'^\d+$').hasMatch(id);

  /// statuses / delisting / updates: sandbox catalog id -> legacy binding table -> all-numeric [localAppId].
  static String? catalogIdForStoreStatus({
    required String localAppId,
    String? storedCatalogAppId,
    String? storedCatalogAppIdDebug,
  }) {
    final stored = catalogIdForCurrentEnv(
      storedCatalogAppId: storedCatalogAppId,
      storedCatalogAppIdDebug: storedCatalogAppIdDebug,
    );
    if (_isNumericCatalogId(stored)) return stored;

    final local = localAppId.trim();
    if (local.isNotEmpty) {
      final fromBinding = catalogIdForLegacy(local);
      if (_isNumericCatalogId(fromBinding)) return fromBinding;
    }

    if (_isNumericCatalogId(local)) return local;
    return null;
  }

  /// After a legacy app is updated through the Agent Store, both the release / debug catalog ids are written.
  static void writeCatalogIdsForLegacyUpdate(
    Map<String, dynamic> appJson, {
    required String legacyLocalId,
    required String resolvedCatalogId,
  }) {
    final resolved = resolvedCatalogId.trim();
    if (resolved.isEmpty) return;

    if (kDebugMode) {
      appJson[kCatalogAppIdDebugKey] = resolved;
      final releaseId = catalogIdForLegacyRelease(legacyLocalId);
      if (releaseId != null) {
        appJson[kCatalogAppIdKey] = releaseId;
      } else {
        appJson.remove(kCatalogAppIdKey);
      }
    } else {
      appJson[kCatalogAppIdKey] = resolved;
      final debugId = catalogIdForLegacyDebug(legacyLocalId);
      if (debugId != null) {
        appJson[kCatalogAppIdDebugKey] = debugId;
      } else {
        appJson.remove(kCatalogAppIdDebugKey);
      }
    }
  }

  /// Whether the catalog id and the local id point to the same app (exact match, sandbox catalog id, or the binding table).
  static bool matches(
    String catalogId,
    String localId, {
    String? storedCatalogAppId,
    String? storedCatalogAppIdDebug,
  }) {
    final cat = catalogId.trim();
    final local = localId.trim();
    if (cat.isEmpty || local.isEmpty) return false;
    if (cat == local) return true;

    final stored = catalogIdForCurrentEnv(
      storedCatalogAppId: storedCatalogAppId,
      storedCatalogAppIdDebug: storedCatalogAppIdDebug,
    );
    if (stored != null && stored == cat) return true;

    final boundLegacy = legacyIdForCatalog(cat);
    if (boundLegacy != null && boundLegacy == local) return true;

    final boundCatalog = catalogIdForLegacy(local);
    return boundCatalog != null && boundCatalog == cat;
  }
}
