import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../shared/logging/logging.dart';
import '../../shared/constants/app_constants.dart';
import '../../services/system/system_prefs_service.dart';
import '../../services/system/notification_service.dart';
import '../../services/system/auth_token_refresh_service.dart';
import '../../services/remote/remote_api_service.dart';
import '../../services/remote/token_refresh_result.dart';
import '../../services/update/app_update_service.dart';
import '../../services/update/update_config_service.dart';
import '../../shared/theme/theme_controller.dart';
import '../../shared/app_root_rebuild.dart';
import '../../shared/i18n/app_strings.dart';
import '../../desktop/shell/wallpaper_controller.dart';
import '../../kernel/event/event_bus.dart';
import '../../kernel/event/events.dart';
import 'package:agentos_auth/agentos_auth.dart';
import 'package:agentos_runtime/agentos_runtime.dart'
    hide RuntimeTrString, AppLogger;
import 'package:agentos_api/agentos_api.dart';

import '../../services/system/deep_link_service.dart';
import '../../services/remote/remote_file_url.dart';
import '../../services/authkit/authkit_remote.dart';
import '../../services/authkit/authkit_authorization_service.dart';
import '../../apps/settings/dialog/authkit_confirm_dialog.dart';
import '../../apps/nearby_transfer/nearby_receive_tracker.dart';
import '../../apps/nearby_transfer/nearby_transfer_controller.dart';
import '../../apps/nearby_transfer/nearby_transfer_models.dart';
import '../../services/notification/native_notification_center.dart';
import '../../services/notification/nearby_transfer_notifier.dart';
import 'bootstrap.dart';

/// Startup phase controller
///
/// Manages the startup flow of the app from Splash -> main UI.
/// Moves time-consuming initialization to run asynchronously after the Widget tree is built,
/// to avoid a black screen after the window is shown.
class BootController extends GetxController {
  static final Logger _logger = AppLogger.getLogger('BootController');

  final isReady = false.obs;
  final statusMessage = ''.obs;
  final bootFailed = false.obs;
  final bootError = ''.obs;

  bool _booting = false;

  StreamSubscription<AuthEvent>? _sessionExpiredSubscription;
  StreamSubscription<AuthEvent>? _nearbyAuthSubscription;
  StreamSubscription<AuthEvent>? _tokenRefreshSubscription;
  StreamSubscription<PendingTransferRequest>? _nearbyIncomingSub;
  StreamSubscription<PendingPairingRequest>? _nearbyPairingSub;

  static const _nearbyTransferPrefsKey = 'nearby_transfer.enabled';
  static const _nearbyAutoAcceptKey = 'nearby_transfer.auto_accept';
  static const _nearbySaveDirKey = 'nearby_transfer.save_dir';
  static const _nearbyPairedDevicesKey = 'nearby_transfer.paired_devices';

  DateTime? _lastProfileSyncTime;
  static const _profileSyncMinInterval = Duration(minutes: 5);

  /// Run all startup initialization (called after runApp)
  Future<void> performBoot() async {
    if (_booting) return;
    _booting = true;
    bootFailed.value = false;
    bootError.value = '';
    try {
      _updateStatus('splashInitLog');
      await LoggerConfig.initialize();

      _updateStatus('splashInitVersion');
      await AppConstants.init();

      _updateStatus('splashInitSystem');
      await Bootstrap.initialize();

      _updateStatus('splashInitAuth');
      await _initAuthClient();

      _updateStatus('splashLoadPrefs');
      await SystemPrefsService.instance.loadCache();

      _updateStatus('splashInitUpdate');
      await UpdateConfigService.instance.initialize();
      await AppUpdateService.instance.initialize();

      _updateStatus('splashLoadTheme');
      await _initThemeAndLocale();

      _updateStatus('splashAlmostReady');
      await Future.delayed(const Duration(milliseconds: 200));

      _initNearbyTransfer();
      _initAuthKit();

      isReady.value = true;
      DeepLinkService.instance.onBootReady();
      AppUpdateService.instance.onBootReady();
      // Only start delivering user actions on native notifications after the main UI is ready (including clicks during a cold start)
      unawaited(NativeNotificationCenter.instance.onBootReady());
    } catch (e, st) {
      _logger.severe('Startup initialization failed', e, st);
      bootFailed.value = true;
      bootError.value = '$e';
      statusMessage.value = 'splashBootFailed';
    } finally {
      _booting = false;
    }
  }

  void _updateStatus(String key) {
    statusMessage.value = key;
  }

  Future<void> _initAuthClient() async {
    try {
      final serverAddress = RemoteApiService.serverAddress;
      final authClient = AuthClient();
      await authClient.initialize(serverAddress: serverAddress);
      RemoteApiService.instance.setAuthClient(authClient);
      AuthTokenRefreshService.instance.initialize();

      // Set when the refresh at start-up failed only temporarily (offline, DNS, server error):
      // the saved session is kept and the refresh is retried in the background.
      var retryRefreshInBackground = false;
      if (authClient.isAuthenticated) {
        final token = authClient.currentToken;
        if (token != null && token.isExpired) {
          final result = await RemoteApiService.instance.refreshAccessToken();
          switch (result) {
            case TokenRefreshResult.refreshed:
              break;
            case TokenRefreshResult.sessionExpired:
              _logger.warning('Token refresh at startup was rejected by the server, clearing the local session');
              await authClient.logoutLocal();
            case TokenRefreshResult.failedTemporarily:
              _logger.warning('Token refresh at startup failed temporarily (network or server error), keeping the session and retrying later');
              retryRefreshInBackground = true;
          }
        }
      }

      if (authClient.isAuthenticated) {
        eventBus.emit<AuthEvent>(AuthLoginEvent());
        if (retryRefreshInBackground) {
          AuthTokenRefreshService.instance.scheduleRetry();
        }
      }

      _sessionExpiredSubscription ??=
          eventBus.on<AuthEvent>().listen((event) {
        if (event is AuthSessionExpiredEvent) {
          NotificationService.instance.warning(
            'sessionExpiredTitle'.tr,
            'sessionExpiredMsg'.tr,
          );
        }
      });

      _nearbyAuthSubscription ??=
          eventBus.on<AuthEvent>().listen((event) {
        if (event is AuthLoginEvent) {
          _syncUserProfileToRuntime();
        } else if (event is AuthLogoutEvent) {
          _clearUserProfileFromRuntime();
        }
      });

      _tokenRefreshSubscription ??=
          eventBus.on<AuthEvent>().listen((event) {
        if (event is AuthTokenRefreshedEvent) {
          syncUserProfileThrottled();
        }
      });

      if (authClient.isAuthenticated) {
        _syncUserProfileToRuntime();
      }
    } catch (e) {
      _logger.warning('Failed to initialize the auth client at startup: $e');
    }
  }

  @override
  void onClose() {
    _sessionExpiredSubscription?.cancel();
    _nearbyAuthSubscription?.cancel();
    _tokenRefreshSubscription?.cancel();
    _nearbyIncomingSub?.cancel();
    _nearbyPairingSub?.cancel();
    unawaited(NearbyReceiveTracker.instance.detach());
    super.onClose();
  }

  static String get _defaultSaveDir {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.systemTemp.path;
    return '$home${Platform.pathSeparator}Downloads';
  }

  Future<void> _initNearbyTransfer() async {
    final prefs = SystemPrefsService.instance;
    final enabled = prefs.getBool(_nearbyTransferPrefsKey) ?? false;
    final autoAccept = prefs.getBool(_nearbyAutoAcceptKey) ?? true;
    final saveDir = prefs.getString(_nearbySaveDirKey) ?? _defaultSaveDir;
    try {
      final locator = GatewayHost.instance.serviceLocator;
      locator.setReceivePolicy(
        autoAccept
            ? FileReceivePolicy.autoAccept
            : FileReceivePolicy.requireConfirm,
      );
      locator.setSaveDirectory(saveDir);
      locator.setNearbyTransferEnabled(enabled);
      // Subscribe whether or not nearby transfer was enabled at startup: when the user later turns the switch on in the app,
      // the "accept or not" confirmation popup and the pairing request popup likewise need someone to show them.
      // These event streams of the runtime do not become invalid when the nearby transfer service is rebuilt.
      _listenIncomingTransfers(locator, saveDir);
      _listenPairingRequests(locator);
      if (enabled) {
        await locator.nearbyReady;
      }
    } catch (_) {}
  }

  void _listenIncomingTransfers(RuntimeServiceLocator locator, String saveDir) {
    _nearbyIncomingSub?.cancel();
    // Receive sessions are tracked for the whole app lifetime (not only while the nearby transfer window is open),
    // so a transfer that happens while the window is closed is still shown when the window is opened later.
    NearbyReceiveTracker.instance.attach(
      progressStream: locator.fileTransferProgressStream,
      peers: () => locator.discoveredPeers,
      cancelReceive: locator.cancelReceiveSession,
    );
    _nearbyIncomingSub = locator.pendingTransferRequestStream?.listen((request) async {
      // Record the session first (synchronously), before any notification handling can await.
      NearbyReceiveTracker.instance.track(request);

      final currentSaveDir =
          SystemPrefsService.instance.getString(_nearbySaveDirKey) ?? saveDir;

      // The display of requests / progress / results is orchestrated uniformly by NearbyTransferNotifier:
      // macOS pins the window in front and pops up an in-app card at the top-right, while also sending a system notification (routed by scenario on click);
      // on other platforms system notifications come first, and fall back to the card when unavailable (permission off / turned off in settings / delivery failed).
      await NearbyTransferNotifier.instance.handleIncoming(
        request: request,
        locator: locator,
        saveDir: currentSaveDir,
      );
    });
  }

  void _listenPairingRequests(RuntimeServiceLocator locator) {
    _nearbyPairingSub?.cancel();
    _nearbyPairingSub = locator.pairingRequestStream?.listen((pending) async {
      await NearbyTransferNotifier.instance.handlePairing(
        pending: pending,
        onAccepted: _savePairedDeviceFromRequest,
      );
    });
  }

  void _savePairedDeviceFromRequest(PairingRequest request) {
    try {
      final device = FavoriteDevice(
        ip: request.host,
        name: request.alias,
        deviceName: request.deviceModel,
        deviceId: request.fingerprint,
        port: request.port,
        avatarUrl: request.avatarUrl,
        alias: request.alias.isNotEmpty ? request.alias : null,
        addedAt: DateTime.now(),
      );

      if (Get.isRegistered<NearbyTransferController>()) {
        // Controller is registered: update both the reactive list and prefs through addFavorite
        Get.find<NearbyTransferController>().addFavorite(device);
      } else {
        // Controller is not registered: write to prefs directly, and load automatically the next time the page is opened
        final prefs = SystemPrefsService.instance;
        final raw = prefs.getString(_nearbyPairedDevicesKey);
        List<Map<String, dynamic>> list = [];
        if (raw != null && raw.isNotEmpty) {
          try {
            list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
          } catch (_) {}
        }
        list.removeWhere((d) => d['ip'] == request.host);
        list.insert(0, device.toJson());
        prefs.setString(_nearbyPairedDevicesKey, jsonEncode(list));
      }
      // The pairing success hint is handled uniformly by NearbyTransferNotifier (system notification + in-app hint),
      // so no popup is shown again here.
    } catch (e) {
      _logger.warning('Failed to save paired device: $e');
    }
  }

  /// Wire up the AuthKit flow (the authorization authority is the AgentOS Server).
  void _initAuthKit() {
    AuthKitAuthorizationService.instance.configure(
      remote: _buildAuthKitRemote(),
      presenter: const DesktopAuthKitPresenter(),
    );

    final bridge = GatewayHost.instance.authKitBridge;
    if (bridge == null) {
      _logger.warning('Gateway does not provide AuthKitBridge, the SDK delivery entry is unavailable');
      return;
    }
    bridge.registerHandler(AuthKitAuthorizationService.instance.handleDelivery);
  }

  AuthKitRemote _buildAuthKitRemote() {
    return ServerAuthKitRemote(
      baseUrlProvider: () {
        final service = RemoteApiService.instance;
        return service.isAuthenticated ? service.apiBaseUrl : null;
      },
      accessTokenProvider: () =>
          RemoteApiService.instance.authClient?.currentToken?.accessToken,
    );
  }

  /// Path of the locally cached avatar file
  String? _cachedAvatarPath;

  /// Local cache of the current user's avatar, for UI display (such as the nearby transfer sidebar).
  ///
  /// `path` being null means not logged in or no avatar available; the avatar file name is fixed,
  /// and when the content under the same path is updated, `revision` is incremented to trigger a UI rebuild.
  final myAvatar = Rx<({String? path, int revision})>((path: null, revision: 0));

  /// Publish the final result of [_cachedAvatarPath] to [myAvatar].
  ///
  /// During the download [_cachedAvatarPath] is temporarily cleared, and it is published only once here after the result is settled,
  /// to avoid the UI avatar flickering; the old image's ImageCache is also cleared, making sure the newly downloaded content is shown.
  Future<void> _publishMyAvatar() async {
    final path = _cachedAvatarPath;
    if (path != null) {
      await FileImage(File(path)).evict();
    }
    myAvatar.value = (path: path, revision: myAvatar.value.revision + 1);
  }

  Future<void> _syncUserProfileToRuntime() async {
    try {
      final account = await RemoteApiService.instance.getUserInfo();
      final fullAvatarUrl = resolveRemoteFileUrl(
        RemoteApiService.instance.authClient?.currentServerAddress,
        account.avatar,
      );
      GatewayHost.instance.serviceLocator.setUserProfile(
        UserProfile(
          name: account.name,
          avatarUrl: fullAvatarUrl,
        ),
      );
      // Download the avatar locally, then inject an AvatarProvider that reads from local
      await _downloadAndCacheAvatar(fullAvatarUrl);
      _setupAvatarProviderFromLocal();
      await _publishMyAvatar();
      await GatewayHost.instance.authKitService?.setLoginId(account.email);
      _lastProfileSyncTime = DateTime.now();
    } catch (e) {
      _logger.fine('Failed to sync UserProfile to Runtime: $e');
    }
  }

  /// Get the local avatar cache directory
  String get _avatarCacheDir {
    final hiveDir = HiveStorage.hiveDir;
    final baseDir = hiveDir != null
        ? Directory(hiveDir).parent.path
        : Directory.systemTemp.path;
    return '$baseDir${Platform.pathSeparator}avatar_cache';
  }

  /// Download the avatar image to a local file using authenticated HTTP.
  /// Validate the image through the file header magic number (the server Content-Type may be application/octet-stream).
  Future<void> _downloadAndCacheAvatar(String? avatarUrl) async {
    _cachedAvatarPath = null;
    if (avatarUrl == null || avatarUrl.isEmpty) return;

    try {
      final authClient = RemoteApiService.instance.authClient;
      final token = authClient?.currentToken?.accessToken;
      final client = HttpClient();
      try {
        client.badCertificateCallback = (_, __, ___) => true;
        client.connectionTimeout = const Duration(seconds: 10);
        final request = await client.getUrl(Uri.parse(avatarUrl));
        if (token != null) {
          request.headers.set('Authorization', 'Bearer $token');
        }
        final response = await request.close();

        if (response.statusCode != 200) {
          await response.drain<void>();
          _logger.info('Avatar download skipped: status=${response.statusCode}');
          return;
        }

        final bytes = <int>[];
        await for (final chunk in response) {
          bytes.addAll(chunk);
        }
        if (bytes.length < 100) {
          _logger.info('Avatar data too small (${bytes.length} bytes), skipping cache');
          return;
        }

        // Identify the image type through the file header magic number (the server may return application/octet-stream)
        final ext = _detectImageExtension(bytes);
        if (ext == null) {
          _logger.info('Avatar data is not a valid image (first 8 bytes: ${bytes.take(8).map((b) => b.toRadixString(16).padLeft(2, "0")).join(" ")})');
          return;
        }

        final cacheDir = Directory(_avatarCacheDir);
        if (!cacheDir.existsSync()) {
          cacheDir.createSync(recursive: true);
        }
        final file = File('${cacheDir.path}${Platform.pathSeparator}my_avatar$ext');
        await file.writeAsBytes(bytes);
        _cachedAvatarPath = file.path;
        _logger.info('Avatar cached locally: ${file.path} (${bytes.length} bytes)');
      } finally {
        client.close();
      }
    } catch (e) {
      _logger.info('Avatar download failed: $e');
    }
  }

  /// Detect the image type through the file header magic number and return the file extension; returns null for non-images.
  static String? _detectImageExtension(List<int> bytes) {
    if (bytes.length < 8) return null;
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) {
      return '.png';
    }
    // JPEG: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return '.jpg';
    }
    // GIF: 47 49 46 38
    if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38) {
      return '.gif';
    }
    // WebP: 52 49 46 46 xx xx xx xx 57 45 42 50
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 &&
        bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50) {
      return '.webp';
    }
    // BMP: 42 4D
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return '.bmp';
    }
    return null;
  }

  /// Set the AvatarProvider to read avatar data from the local cache file.
  /// On a P2P avatar request, it returns the local file content directly without accessing the remote server again.
  void _setupAvatarProviderFromLocal() {
    final localPath = _cachedAvatarPath;
    if (localPath == null) {
      GatewayHost.instance.serviceLocator.setAvatarProvider(null);
      return;
    }
    GatewayHost.instance.serviceLocator.setAvatarProvider(() async {
      try {
        final file = File(localPath);
        if (!file.existsSync()) return null;
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) return null;

        final lower = localPath.toLowerCase();
        final mimeType = lower.endsWith('.jpg') || lower.endsWith('.jpeg')
            ? 'image/jpeg'
            : lower.endsWith('.gif')
                ? 'image/gif'
                : lower.endsWith('.webp')
                    ? 'image/webp'
                    : 'image/png';

        return (bytes: bytes.toList(), mimeType: mimeType);
      } catch (e) {
        _logger.fine('Failed to read local avatar: $e');
        return null;
      }
    });
  }

  /// Throttled sync of user information to the Runtime (at least 5 minutes apart).
  void syncUserProfileThrottled() {
    final last = _lastProfileSyncTime;
    if (last != null &&
        DateTime.now().difference(last) < _profileSyncMinInterval) {
      return;
    }
    _syncUserProfileToRuntime();
  }

  void _clearUserProfileFromRuntime() {
    try {
      GatewayHost.instance.serviceLocator.setUserProfile(null);
      GatewayHost.instance.serviceLocator.setAvatarProvider(null);
      _cachedAvatarPath = null;
    } catch (_) {}
    unawaited(_publishMyAvatar());
    GatewayHost.instance.authKitService?.setLoginId(null);
  }

  Future<void> _initThemeAndLocale() async {
    final prefs = await SystemPrefsService.instance.loadThemePrefs();
    final initialMode = switch (prefs.mode) {
      ThemeModePreference.light => ThemeMode.light,
      ThemeModePreference.dark => ThemeMode.dark,
      ThemeModePreference.system => ThemeMode.system,
    };

    final themeController = Get.put(ThemeController(initialMode));
    await themeController.syncAppearance();
    Get.put(WallpaperController.fromPrefs(prefs));

    final localeStr = await SystemPrefsService.instance.loadLocale();
    final AppLocale initialLocale;
    switch (localeStr) {
      case 'en':
        initialLocale = AppLocale.en;
        break;
      case 'zh':
        initialLocale = AppLocale.zh;
        break;
      default:
        initialLocale = AppLocale.system;
    }
    Get.put(LocaleController(initialLocale));
    if (Get.isRegistered<AppRootRebuild>()) {
      Get.find<AppRootRebuild>().notifyShell();
    }
  }
}
