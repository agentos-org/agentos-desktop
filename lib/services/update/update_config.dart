import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;

import '../../edition/current_edition.dart';
import 'update_config_service.dart';


/// Configuration related to app auto-update
class UpdateConfig {
  UpdateConfig._();

  static const String _communityUpdateServerBase =
      'https://download.agent-os.net/agentos/desktop/update';

  /// Whether this binary is an official release build of the community edition.
  ///
  /// Only the maintainers' release scripts set it (`--dart-define=AGENTOS_OFFICIAL_BUILD=true`, see
  /// `scripts/build_macos.sh` / `scripts/build_windows.ps1`). A checkout that is built or run by anybody else (a fork, a
  /// contributor's `flutter run`, a self-made package) must not poll the official update feed: the feed is signed with
  /// the official key, so it would offer to replace that build with the official one.
  static const bool officialBuild = bool.fromEnvironment('AGENTOS_OFFICIAL_BUILD');

  /// Default update server base address
  static String get defaultUpdateServerBase =>
      editionUpdateServerBase ?? _communityUpdateServerBase;

  /// Whether this build checks an update feed at all (decided from the current settings).
  ///
  /// See [resolveFeedEnabled] for the rules. `AppUpdateService` reads it once at startup.
  static bool get isFeedEnabled {
    final svc = UpdateConfigService.instance;
    return resolveFeedEnabled(
      debugMode: kDebugMode,
      officialBuild: officialBuild,
      customServer: svc.useCustomServer && svc.customServerAddress.isNotEmpty,
      editionServerBase: editionUpdateServerBase,
    );
  }

  /// The rules that decide whether the app talks to an update feed:
  ///
  /// 1. A custom update server that the user configured explicitly (the version debug page) is always used.
  /// 2. Debug builds never use a built-in feed.
  /// 3. Otherwise the feed of the edition ([editionServerBase], set by a downstream edition that owns its feed) is used, and
  ///    the community feed is used only by an [officialBuild].
  ///
  /// Everything else (forks, contributor builds) has no automatic update check.
  @visibleForTesting
  static bool resolveFeedEnabled({
    required bool debugMode,
    required bool officialBuild,
    required bool customServer,
    required String? editionServerBase,
  }) {
    if (customServer) return true;
    if (debugMode) return false;
    if (editionServerBase != null && editionServerBase.isNotEmpty) return true;
    return officialBuild;
  }

  /// Update server base address currently in effect
  ///
  /// The custom address in [UpdateConfigService] is preferred (if enabled and non-empty),
  /// otherwise it falls back to the default address.
  static String get _updateServerBase {
    final svc = UpdateConfigService.instance;
    if (svc.useCustomServer && svc.customServerAddress.isNotEmpty) {
      return svc.customServerAddress;
    }
    return defaultUpdateServerBase;
  }

  /// appcast feed URL (macOS / Windows chosen automatically by platform)
  ///
  /// The in-house updater requests the same address as the already published old Sparkle / WinSparkle clients,
  /// and the server-side appcast XML format stays unchanged.
  static String get appcastUrl {
    if (Platform.isMacOS) {
      return '$_updateServerBase/appcast/macos/appcast.xml';
    } else if (Platform.isWindows) {
      return '$_updateServerBase/appcast/windows/appcast.xml';
    }
    return '$_updateServerBase/appcast/appcast.xml';
  }
}
