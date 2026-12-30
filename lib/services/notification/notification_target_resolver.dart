import 'package:get/get.dart';

import '../../apps/_framework/app_info.dart';
import '../system/bundled_app_service.dart';
import '../system/installed_app_service.dart';

/// Landing point after a notification click.
class NotificationTarget {
  const NotificationTarget({
    required this.displayName,
    this.appId,
    this.appKitBundleId,
  });

  /// Display name of the source (used for the native notification subtitle / privacy mode title / settings page).
  final String displayName;

  /// ID of the app to open on the desktop after clicking (empty means only bring the main window to the foreground).
  final String? appId;

  /// AppKit bundleId to which `notification.activated` needs to be pushed (only for third-party App sources).
  final String? appKitBundleId;
}

/// Map the NotifyKit `source` to a desktop app.
///
/// Sources come in two kinds:
/// - system sources (`sourceType == 'system'`): platform-own identifiers such as `nearby_transfer` and `runtime`;
/// - App sources (`sourceType == 'app'`): the bundleId at AppKit registration.
///   It is neither the same identifier as the `id` of `app.json` nor the `CFBundleIdentifier`,
///   so it is mapped by the following priority:
///   1. `appKitBundleId` explicitly declared in `app.json`
///   2. first-party app alias table (exceptions the naming rules cannot infer)
///   3. normalized suffix match (`com.litevar.bretBrowser` <-> `bret-browser`)
///   4. normalized full-name match
class NotificationTargetResolver {
  const NotificationTargetResolver({this.appsProvider = _defaultApps});

  /// Convenient for injecting the app list in tests.
  final Iterable<AppInfo> Function() appsProvider;

  /// First-party apps that the naming rules cannot infer: AppKit bundleId -> app.json id.
  static const Map<String, String> firstPartyAliases = <String, String>{
    'com.litevar.agentosHarness': 'harness',
  };

  /// System source -> desktop app id.
  static const Map<String, String> systemSourceApps = <String, String>{
    'nearby_transfer': 'nearby_transfer',
  };

  static Iterable<AppInfo> _defaultApps() sync* {
    yield* BundledAppService.instance.bundledApps;
    yield* InstalledAppService.instance.installedApps;
  }

  NotificationTarget resolve(String source, {required String sourceType}) {
    if (sourceType == 'system') {
      return _resolveSystem(source);
    }
    final app = findAppForBundleId(source);
    if (app != null) {
      return NotificationTarget(
        displayName: app.localizedName,
        appId: app.id,
        appKitBundleId: source,
      );
    }
    return NotificationTarget(
      displayName: _fallbackName(source),
      appKitBundleId: source,
    );
  }

  NotificationTarget _resolveSystem(String source) {
    switch (source) {
      case 'nearby_transfer':
        return NotificationTarget(
          displayName: 'nearbyTransfer'.tr,
          appId: systemSourceApps[source],
        );
      case 'runtime':
        return const NotificationTarget(displayName: 'AgentOS');
      default:
        return NotificationTarget(
          displayName: _fallbackName(source),
          appId: systemSourceApps[source],
        );
    }
  }

  /// Source name for display: when it cannot be mapped to an installed app, the last segment of the bundleId is used.
  String displayNameFor(String source, {String sourceType = 'app'}) =>
      resolve(source, sourceType: sourceType).displayName;

  AppInfo? findAppForBundleId(String bundleId) {
    final apps = appsProvider().toList(growable: false);

    for (final app in apps) {
      if (app.appKitBundleId == bundleId) return app;
    }

    final aliasId = firstPartyAliases[bundleId];
    if (aliasId != null) {
      for (final app in apps) {
        if (app.id == aliasId) return app;
      }
    }

    final suffix = normalize(bundleId.split('.').last);
    final full = normalize(bundleId);
    for (final app in apps) {
      final id = normalize(app.id);
      if (id.isEmpty) continue;
      if (id == suffix) return app;
    }
    for (final app in apps) {
      final id = normalize(app.id);
      if (id.isNotEmpty && id == full) return app;
    }
    return null;
  }

  /// Lowercase and strip all non-alphanumeric characters.
  static String normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static String _fallbackName(String source) {
    final last = source.split('.').last.trim();
    return last.isEmpty ? source : last;
  }
}
