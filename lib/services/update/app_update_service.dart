import 'dart:async';
import 'dart:io';

import 'package:agentos_runtime/agentos_runtime.dart' show RuntimeEnv;
import 'package:agentos_updater/agentos_updater.dart' as updater;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import '../../kernel/boot/bootstrap.dart';
import '../../shared/constants/app_constants.dart';
import '../../shared/i18n/app_strings.dart';
import '../../shared/logging/logging.dart';
import '../system/notification_service.dart';
import 'app_update_trust.dart';
import 'update_config.dart';
import 'update_config_service.dart';
import 'update_dialog.dart';

/// Application auto-update service
///
/// Implemented on the standalone `agentos_updater` package, with no dependency on third-party components such as Sparkle / WinSparkle:
/// - macOS: compatible with the existing Sparkle appcast (Ed25519 signature), with a bash helper replacing the .app and restarting
/// - Windows: compatible with the existing WinSparkle appcast (DSA signature), with an elevated helper silently running the Inno installer
/// - Linux: not supported on desktop for now (the Linux version has the updater integrated by the agentos project)
///
/// This class is only responsible for mapping the updater's state to GetX reactive state, and providing the Flutter UI and host hooks.
class AppUpdateService {
  static AppUpdateService? _instance;
  static AppUpdateService get instance => _instance ??= AppUpdateService._();

  AppUpdateService._();

  static final Logger _logger = AppLogger.getLogger('AppUpdateService');

  updater.UpdateService? _service;
  StreamSubscription<updater.UpdateSnapshot>? _subscription;

  /// Update state machine
  final updateStatus = updater.UpdateStatus.idle.obs;

  /// New version information
  final updateInfo = Rx<updater.UpdateInfo?>(null);

  /// Download/preparation progress
  final progress = Rx<updater.UpdateProgress?>(null);

  /// Error category
  final updateErrorCode = Rx<updater.UpdateErrorCode?>(null);

  /// Error details (for debug display only, not localized)
  final updateError = Rx<String?>(null);

  /// Last check time
  final lastCheckTime = Rx<DateTime?>(null);

  /// Automatically check for updates
  final autoCheckEnabled = true.obs;

  /// macOS: automatically download updates (installed automatically on exit)
  final autoDownloadEnabled = false.obs;

  /// Whether there is a new version available/downloaded
  final hasUpdate = false.obs;

  bool get isSupported =>
      (Platform.isMacOS || Platform.isWindows) && _service != null;

  /// Whether the current platform has auto-update capability (independent of whether it has been initialized)
  static bool get platformSupported => Platform.isMacOS || Platform.isWindows;

  /// Whether this build is wired to an update feed (see [UpdateConfig.resolveFeedEnabled]).
  ///
  /// Decided once in [initialize]: a change of the custom update server only applies after a restart, like the feed itself.
  /// False for forks, contributor builds and debug builds, which then have no automatic update check at all.
  bool get feedEnabled => _feedEnabled;
  bool _feedEnabled = false;

  /// Updater directory (settings, downloads, staging, helper and install logs)
  Directory? get stateDir => _stateDir;
  Directory? _stateDir;

  /// Raw settings read by the debug page
  updater.UpdateSettings? get settings => _service?.settings;

  /// Persisted layout read by the debug page
  updater.UpdateStore? get store => _service?.store;

  String? _promptedVersion;
  bool _userCheckInFlight = false;
  bool _installRequested = false;
  Timer? _resetTimer;

  /// Whether the startup flow has completed (the main UI is shown); no update dialog is popped before it is ready, to avoid covering the Splash
  bool _uiReady = false;

  /// An update that needs a prompt was found before the UI was ready, to be re-sent after [onBootReady]
  bool _pendingPrompt = false;

  /// Delay between startup and the first automatic check (the updater default is 30 seconds; on desktop it is enough to wait until the main UI is basically ready)
  static const Duration _startupCheckDelay = Duration(seconds: 5);

  // ============ Initialization ============

  /// Initialize the update service
  Future<void> initialize() async {
    if (!platformSupported) {
      _logger.info('The current platform does not support desktop auto-update yet: ${Platform.operatingSystem}');
      return;
    }
    if (_service != null) return;

    // Only official builds (or an edition / a user that configured a feed) talk to an update server
    _feedEnabled = UpdateConfig.isFeedEnabled;
    if (!_feedEnabled) {
      _logger.info(
        'Auto-update is not enabled for this build (not an official release build, or a Debug build without a custom update server), skipping update service initialization',
      );
      return;
    }

    try {
      final dataDir = RuntimeEnv.isBound
          ? RuntimeEnv.dataDir
          : (await getApplicationSupportDirectory()).path;
      _stateDir = Directory(p.join(dataDir, 'updater'));

      _logger.info(
        'Initializing auto-update service, platform: ${Platform.operatingSystem}, '
        'version: ${AppConstants.appVersion}, appcast: ${UpdateConfig.appcastUrl}',
      );

      final service = updater.UpdateService(
        updater.UpdateConfig(
          currentVersion: AppConstants.appVersion,
          stateDir: _stateDir!,
          trust: AppUpdateTrust.trust,
          feedUrlProvider: () => Uri.parse(UpdateConfig.appcastUrl),
          // A custom update server (intranet debugging) is allowed to use http; the package itself must still pass signature verification
          allowInsecureHttp: UpdateConfigService.instance.useCustomServer,
          languageCodeProvider: _currentLanguageCode,
          userAgent: 'AgentOS-Desktop/${AppConstants.appVersion}',
          startupDelay: _startupCheckDelay,
          legacySparkle: const updater.LegacySparkleSource(
            macOsBundleId: 'com.litevar.agentos.desktop.agentosDesktop',
            windowsRegistryKey:
                r'HKCU\Software\com.litevar.agentos.desktop\AgentOS Desktop\WinSparkle',
          ),
          beforeInstall: _beforeInstall,
          quitApplication: _quitApplication,
        ),
      );
      _service = service;
      _subscription = service.snapshots.listen(_onSnapshot);

      await service.initialize();
      _applySettings();
      _onSnapshot(service.snapshot);
      _handleInstallResult(service.snapshot.lastInstallResult);

      // An update downloaded last time but not installed (restored as downloaded across restarts): needs a prompt just like "new version found"
      if (service.snapshot.status == updater.UpdateStatus.downloaded) {
        unawaited(_maybePromptBackgroundUpdate(service.snapshot));
      }

      _logger.info('Auto-update service initialized');
    } catch (e, stack) {
      _logger.severe('Failed to initialize auto-update service: $e\n$stack');
    }
  }

  String? _currentLanguageCode() {
    try {
      final locale = Get.find<LocaleController>().effectiveLocale;
      return locale == AppLocale.zh ? 'zh-Hans' : 'en';
    } catch (_) {
      return null;
    }
  }

  // ============ Host hooks ============

  /// Before install: stop all managed child processes, to avoid holding files that are about to be replaced
  Future<void> _beforeInstall(updater.UpdateInfo info) async {
    _logger.info('Installing ${info.displayVersion}, shutting down child processes...');
    await Bootstrap.shutdown();
  }

  /// The installer has started: destroy the window and end the process, and the helper completes the replacement after waiting for the exit
  Future<void> _quitApplication() async {
    _logger.info('Installer started, the app is about to exit');
    try {
      await LoggerConfig.dispose();
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } catch (_) {}
    exit(0);
  }

  /// Called in the app exit flow: when macOS has "Auto update" on and an installer package is ready,
  /// start the helper to complete the replacement after exit (corresponding to Sparkle's "install automatically on exit").
  Future<void> installStagedOnExit() async {
    final service = _service;
    if (service == null || _installRequested) return;
    if (!Platform.isMacOS || !autoDownloadEnabled.value) return;
    if (updateStatus.value != updater.UpdateStatus.downloaded) return;
    try {
      if (await service.installStagedOnExit()) {
        _logger.info('Auto-install started on exit');
      }
    } catch (e) {
      _logger.warning('Auto-install on exit failed: $e');
    }
  }

  // ============ State mapping ============

  void _applySettings() {
    final s = _service?.settings;
    if (s == null) return;
    if (autoCheckEnabled.value != s.autoCheck) {
      autoCheckEnabled.value = s.autoCheck;
    }
    final autoDownload = Platform.isMacOS && s.autoDownload;
    if (autoDownloadEnabled.value != autoDownload) {
      autoDownloadEnabled.value = autoDownload;
    }
  }

  void _onSnapshot(updater.UpdateSnapshot snap) {
    final previous = updateStatus.value;

    updateStatus.value = snap.status;
    updateInfo.value = snap.info;
    progress.value = snap.progress;
    updateErrorCode.value = snap.errorCode;
    updateError.value = snap.errorMessage;
    lastCheckTime.value = snap.lastCheckTime;
    hasUpdate.value =
        snap.info != null &&
        (snap.status == updater.UpdateStatus.available ||
            snap.status == updater.UpdateStatus.downloading ||
            snap.status == updater.UpdateStatus.preparing ||
            snap.status == updater.UpdateStatus.downloaded);

    switch (snap.status) {
      case updater.UpdateStatus.upToDate:
      case updater.UpdateStatus.error:
        _resetStatusAfterDelay();
      case updater.UpdateStatus.available:
        if (previous != updater.UpdateStatus.available) {
          unawaited(_maybePromptBackgroundUpdate(snap));
        }
      default:
        break;
    }
  }

  /// When a background (non-user-triggered) check finds a new version, or a downloaded update is restored at startup, the update dialog is popped up proactively
  ///
  /// - each version is prompted automatically only once per process (after clicking "Later" it does not pop up again, and prompts again on the next cold start);
  /// - when the UI is not ready yet (the startup flow has not completed) it is suspended first and re-sent by [onBootReady];
  /// - when the dialog was not really opened, "already prompted" is not recorded, to avoid the prompt being swallowed.
  Future<void> _maybePromptBackgroundUpdate(updater.UpdateSnapshot snap) async {
    final info = snap.info;
    if (info == null || _userCheckInFlight) return;
    // When automatic download is on, download silently without disturbing the user
    if (_service?.settings.autoDownload == true && Platform.isMacOS) return;
    // The user chose "Skip this version": no more proactive popups (the state is still available, and the About page keeps showing that a new version exists)
    if (snap.skipped || _service?.settings.skippedVersion == info.version) {
      return;
    }
    if (_promptedVersion == info.version) return;
    if (!_uiReady) {
      _pendingPrompt = true;
      return;
    }
    await _bringWindowToFront();
    if (showAppUpdateDialog()) {
      _promptedVersion = info.version;
    }
  }

  /// Called after the startup flow completes (the main UI is shown): re-send the update prompt suspended during startup
  void onBootReady() {
    _uiReady = true;
    if (!_pendingPrompt) return;
    _pendingPrompt = false;
    final snap = _service?.snapshot;
    if (snap == null) return;
    if (snap.status == updater.UpdateStatus.available ||
        snap.status == updater.UpdateStatus.downloaded) {
      unawaited(_maybePromptBackgroundUpdate(snap));
    }
  }

  Future<void> _bringWindowToFront() async {
    try {
      await windowManager.show();
      await windowManager.focus();
    } catch (_) {}
  }

  void _handleInstallResult(updater.UpdateInstallResult? result) {
    if (result == null) return;
    _logger.info(
      'Last update install result: ${result.status} '
      '${result.fromVersion ?? ''} -> ${result.toVersion ?? ''} '
      '${result.message ?? ''}',
    );
    // The UI was not ready during startup, so the display is deferred
    Timer(const Duration(seconds: 6), () {
      try {
        final title = 'softwareUpdate'.tr;
        if (result.isSuccess) {
          NotificationService.instance.success(
            title,
            'updateInstallSuccess'.trParams({
              'version': result.toVersion ?? AppConstants.appVersion,
            }),
          );
        } else if (result.status == 'rolledBack') {
          NotificationService.instance.warning(
            title,
            'updateInstallRolledBack'.tr,
          );
        } else {
          NotificationService.instance.error(
            title,
            'updateInstallFailed'.tr,
          );
        }
      } catch (_) {}
      _service?.acknowledgeInstallResult();
    });
  }

  void _resetStatusAfterDelay() {
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 8), () {
      // Errors in the download phase (with new version information already present) must be kept for the update dialog to show, and are cleared after the user acts
      final resettableError =
          updateStatus.value == updater.UpdateStatus.error &&
          updateInfo.value == null;
      if (updateStatus.value == updater.UpdateStatus.upToDate ||
          resettableError) {
        updateStatus.value = updater.UpdateStatus.idle;
      }
    });
  }

  // ============ Settings ============

  /// Set automatic update checking
  Future<void> setAutoCheck(bool enabled) async {
    final service = _service;
    if (service == null) return;
    await service.updateSettings(autoCheck: enabled);
    autoCheckEnabled.value = enabled;
    _logger.info('Auto check for updates: $enabled');
  }

  /// macOS: set automatic update download (installed automatically on exit after downloading)
  Future<void> setAutoDownload(bool enabled) async {
    final service = _service;
    if (!Platform.isMacOS || service == null) return;
    await service.updateSettings(autoDownload: enabled);
    autoDownloadEnabled.value = enabled;
    _logger.info('Auto download updates: $enabled');
  }

  /// Sync settings from the updater to the Rx state (no refresh is triggered when the value did not change)
  void refreshSettings() => scheduleMicrotask(_applySettings);

  // ============ User actions ============

  /// Whether a silent check is needed once when entering "Settings - About" (a pure function, convenient for testing)
  ///
  /// Check only when "Automatically check for updates" is on and there is currently no flow in progress / with a result already:
  /// - checking, a check result already present (new version / already up to date), downloading/preparing/ready/installing: the page can already reflect the state, so no repeated request;
  /// - an error that carries new version information (failed in the download phase): left to the update dialog;
  /// - idle, or an error where the check itself failed (no new version information): check again.
  @visibleForTesting
  static bool shouldCheckWhenEnteringAbout({
    required bool serviceReady,
    required bool autoCheck,
    required bool userCheckInFlight,
    required updater.UpdateStatus status,
    required bool hasUpdateInfo,
  }) {
    if (!serviceReady || !autoCheck || userCheckInFlight) return false;
    switch (status) {
      case updater.UpdateStatus.idle:
        return true;
      case updater.UpdateStatus.error:
        return !hasUpdateInfo;
      case updater.UpdateStatus.checking:
      case updater.UpdateStatus.upToDate:
      case updater.UpdateStatus.available:
      case updater.UpdateStatus.downloading:
      case updater.UpdateStatus.preparing:
      case updater.UpdateStatus.downloaded:
      case updater.UpdateStatus.installing:
        return false;
    }
  }

  /// Silently check for updates when entering the "Settings - About" page
  ///
  /// The result is shown through the About page status text ("You're up to date" / "A new version is available");
  /// when a new version is found it goes through the same update dialog prompt as the background check (respecting staged rollout).
  /// A new version that the user has "skipped" does not pop up, but the About page still shows "A new version is available".
  Future<void> checkWhenEnteringAbout() async {
    final service = _service;
    if (!shouldCheckWhenEnteringAbout(
      serviceReady: service != null,
      autoCheck: autoCheckEnabled.value,
      userCheckInFlight: _userCheckInFlight,
      status: updateStatus.value,
      hasUpdateInfo: updateInfo.value != null,
    )) {
      return;
    }
    try {
      _logger.info('Entered the About page, checking for updates silently');
      await service!.checkForUpdates();
    } catch (e, stack) {
      _logger.warning('Failed to check for updates on the About page: $e\n$stack');
    }
  }

  /// Manual update check
  ///
  /// When a new version is found the update dialog pops up; when already up to date or on failure a hint is shown through [NotificationService].
  Future<void> checkForUpdates() async {
    final service = _service;
    if (service == null) {
      if (platformSupported && !_feedEnabled) {
        // This build has no update feed on purpose (fork / contributor / debug build)
        NotificationService.instance.info(
          'checkForUpdatesTitle'.tr,
          'updatesDisabledInThisBuild'.tr,
        );
      } else if (platformSupported) {
        // The platform is supported but the updater failed to initialize
        NotificationService.instance.error(
          'checkForUpdatesTitle'.tr,
          'updateCheckFailed'.tr,
        );
      } else {
        NotificationService.instance.info(
          'checkForUpdatesTitle'.tr,
          'linuxUpdateNotSupported'.tr,
        );
      }
      return;
    }

    // When an update flow is already in progress, open the dialog directly to show the progress
    switch (updateStatus.value) {
      case updater.UpdateStatus.downloading:
      case updater.UpdateStatus.preparing:
      case updater.UpdateStatus.downloaded:
      case updater.UpdateStatus.installing:
        showAppUpdateDialog();
        return;
      default:
        break;
    }

    _userCheckInFlight = true;
    try {
      _logger.info('Manual update check, platform: ${Platform.operatingSystem}');
      final snap = await service.checkForUpdates(userInitiated: true);
      switch (snap.status) {
        case updater.UpdateStatus.available:
        case updater.UpdateStatus.downloaded:
        case updater.UpdateStatus.downloading:
        case updater.UpdateStatus.preparing:
          _promptedVersion = snap.info?.version;
          showAppUpdateDialog();
        case updater.UpdateStatus.upToDate:
          NotificationService.instance.info(
            'checkForUpdatesTitle'.tr,
            'upToDate'.tr,
          );
        case updater.UpdateStatus.error:
          NotificationService.instance.error(
            'checkForUpdatesTitle'.tr,
            'updateCheckFailed'.tr,
          );
        default:
          break;
      }
    } catch (e, stack) {
      _logger.warning('Failed to check for updates: $e\n$stack');
      NotificationService.instance.error(
        'checkForUpdatesTitle'.tr,
        'updateCheckFailed'.tr,
      );
    } finally {
      _userCheckInFlight = false;
    }
  }

  /// Download and prepare the installer package (enters the downloaded state after signature verification passes)
  Future<void> downloadUpdate() async {
    final service = _service;
    if (service == null) return;
    try {
      await service.downloadUpdate();
    } catch (e) {
      _logger.warning('Failed to download update: $e');
    }
  }

  /// Cancel the download
  void cancelDownload() => _service?.cancelDownload();

  /// Skip the currently available version: no more proactive popups afterwards, and the state is still "new version available" (the About page keeps prompting, and it can be viewed/downloaded manually)
  Future<void> skipVersion() async {
    await _service?.skipVersion();
  }

  /// Clear the update cache (downloaded packages, staging directory and prepared installer packages)
  Future<void> clearCache() async {
    final service = _service;
    if (service == null) {
      throw StateError('update service not initialized');
    }
    await service.clearCache();
  }

  /// Install now: close child processes -> start the install helper -> exit the app
  Future<void> installUpdate() async {
    final service = _service;
    if (service == null || _installRequested) return;
    _installRequested = true;
    try {
      _logger.info('User confirmed installing the update');
      await service.installUpdate();
    } catch (e, stack) {
      _installRequested = false;
      _logger.warning('Failed to install update: $e\n$stack');
      NotificationService.instance.error(
        'softwareUpdate'.tr,
        errorText(updateErrorCode.value),
      );
    }
  }

  /// Convert the error category to user-facing localized text
  static String errorText(updater.UpdateErrorCode? code) {
    final key = switch (code) {
      updater.UpdateErrorCode.network ||
      updater.UpdateErrorCode.httpStatus => 'updateErrNetwork',
      updater.UpdateErrorCode.feedInvalid => 'updateErrFeed',
      updater.UpdateErrorCode.signatureMissing ||
      updater.UpdateErrorCode.signatureInvalid ||
      updater.UpdateErrorCode.checksumMismatch => 'updateErrSignature',
      updater.UpdateErrorCode.sizeMismatch ||
      updater.UpdateErrorCode.packageInvalid => 'updateErrPackage',
      updater.UpdateErrorCode.codeSignInvalid => 'updateErrCodeSign',
      updater.UpdateErrorCode.diskSpace => 'updateErrDiskSpace',
      updater.UpdateErrorCode.permission => 'updateErrPermission',
      updater.UpdateErrorCode.readOnlyLocation => 'updateErrReadOnly',
      updater.UpdateErrorCode.installFailed => 'updateErrInstall',
      updater.UpdateErrorCode.unsupportedPlatform => 'linuxUpdateNotSupported',
      _ => 'updateErrUnknown',
    };
    return key.tr;
  }

  void dispose() {
    _resetTimer?.cancel();
    _subscription?.cancel();
    _subscription = null;
    final service = _service;
    _service = null;
    if (service != null) unawaited(service.dispose());
  }
}
