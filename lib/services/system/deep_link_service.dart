import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dart:ui' show Size;

import 'package:agentos_api/agentos_api.dart'
    show AuthKitLaunchUri;
import 'package:agentos_auth/agentos_auth.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:logging/logging.dart';
import 'package:window_manager/window_manager.dart';

import '../../apps/app_store/controllers/app_installer_controller.dart';
import '../../desktop/window_manager/system_provider.dart';
import '../../kernel/boot/boot_controller.dart';
import '../../shared/logging/app_logger.dart';
import '../authkit/authkit_authorization_service.dart';
import '../notification/notification_activation_router.dart';
import 'nearby_send_service.dart';

/// Handle the `agentos://` custom protocol deep links.
///
/// Currently supported:
/// - `agentos://open` - bring up the app (such as the OAuth loopback success page)
/// - `agentos://oauth2/authorize?request_id=...` - third-party app login authorization entry
/// - `agentos://agent-store/apps/{appId}` - open the Agent Store and show the app details
/// - `agentos://nearby-send?files=<base64>` - send files to nearby devices from the system context menu
/// - `agentos://notification/open?app=...&bundle=...&id=...` - landing point after clicking a notification
class DeepLinkService {
  DeepLinkService._();

  static final DeepLinkService instance = DeepLinkService._();

  static const _channel = MethodChannel('dev.agentos.desktop/deep_link');
  static const _agentStoreAppId = 'app_installer';

  static final Logger _logger = AppLogger.getLogger('DeepLinkService');

  final List<String> _pendingUrls = [];
  bool _initialized = false;
  bool _bootReady = false;
  bool _processing = false;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler(_onMethodCall);

    try {
      final initial = await _channel.invokeMethod<String>('getInitialLink');
      if (initial != null && initial.isNotEmpty) {
        _enqueue(initial);
      }
    } catch (e) {
      _logger.fine('getInitialLink unavailable: $e');
    }

    for (final arg in Platform.executableArguments) {
      if (_looksLikeAgentOSUri(arg)) {
        _enqueue(arg);
      }
    }
  }

  /// Called by [BootController] after the startup flow completes, to start handling the queued links.
  void onBootReady() {
    _bootReady = true;
    unawaited(_flushPending());
  }

  Future<void> _onMethodCall(MethodCall call) async {
    if (call.method == 'onDeepLink') {
      final url = call.arguments as String?;
      if (url != null && url.isNotEmpty) {
        _enqueue(url);
      }
    }
  }

  void _enqueue(String url) {
    final normalized = url.trim();
    if (normalized.isEmpty) return;
    if (_pendingUrls.contains(normalized)) return;
    _pendingUrls.add(normalized);
    if (_bootReady) {
      unawaited(_flushPending());
    }
  }

  Future<void> _flushPending() async {
    if (_processing || !_bootReady) return;
    _processing = true;
    try {
      while (_pendingUrls.isNotEmpty) {
        final url = _pendingUrls.removeAt(0);
        await _handleUrl(url);
      }
    } finally {
      _processing = false;
    }
  }

  Future<void> _handleUrl(String raw) async {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'agentos') {
      _logger.fine('Ignoring non-agentos link: $raw');
      return;
    }

    if (AuthKitLaunchUri.matches(uri)) {
      // Do not print the full link: request_id belongs to this authorization context and does not go into logs
      _logger.info('Handling third-party login authorization deep link');
      await _waitForBoot();
      await AuthKitAuthorizationService.instance.handleLaunchUri(raw);
      return;
    }

    if (_isNotificationLink(uri)) {
      _logger.info('Handling notification deep link');
      await _waitForBoot();
      await NotificationActivationRouter.instance.activatePayload(
        _notificationPayload(uri),
      );
      return;
    }

    if (_isNearbySendLink(uri)) {
      _logger.info('Handling nearby transfer deep link: $raw');
      await _waitForBoot();
      await _bringAppToForeground();
      _handleNearbySend(uri);
      return;
    }

    final appId = _parseAgentStoreAppId(uri);
    if (appId == null) {
      if (_isForegroundLink(uri)) {
        _logger.fine('Activating app: $raw');
        await _bringAppToForeground();
        return;
      }
      _logger.warning('Cannot parse deep link: $raw');
      return;
    }

    _logger.info('Handling deep link, app id=$appId');
    await _waitForBoot();
    await _bringAppToForeground();
    await _openAgentStoreDetail(appId);
  }

  static bool _isForegroundLink(Uri uri) {
    return const OAuthConfig().matchesForegroundLink(uri);
  }

  /// `agentos://agent-store/apps/{appId}`
  static String? _parseAgentStoreAppId(Uri uri) {
    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();

    if (host == 'agent-store') {
      if (segments.length >= 2 && segments[0] == 'apps') {
        return Uri.decodeComponent(segments[1]);
      }
      return null;
    }

    // Compatible with variants such as `agentos:///apps/{id}`
    if (segments.length >= 2 && segments[0] == 'apps') {
      return Uri.decodeComponent(segments[1]);
    }
    if (segments.length >= 3 &&
        segments[0] == 'agent-store' &&
        segments[1] == 'apps') {
      return Uri.decodeComponent(segments[2]);
    }
    return null;
  }

  static bool _looksLikeAgentOSUri(String value) {
    final v = value.trim().toLowerCase();
    return v.startsWith('agentos://');
  }

  /// `agentos://notification/open?app=<appId>&bundle=<bundleId>&id=<notificationId>&event=<type>&subject=<id>`
  ///
  /// Landing point after clicking a notification (equivalent to a click on a native notification). This entry can also serve as a fallback for
  /// notification implementations that cannot call back into Dart (such as toasts that only support protocol activation).
  static bool _isNotificationLink(Uri uri) {
    return uri.host.toLowerCase() == 'notification' ||
        (uri.pathSegments.isNotEmpty &&
            uri.pathSegments.first.toLowerCase() == 'notification');
  }

  static Map<String, Object?> _notificationPayload(Uri uri) {
    String? param(String key) {
      final value = uri.queryParameters[key];
      return (value == null || value.isEmpty) ? null : value;
    }

    return <String, Object?>{
      'appId': param('app'),
      'route': param('route'),
      'bundleId': param('bundle'),
      'notificationId': param('id'),
      'eventType': param('event'),
      'subjectId': param('subject'),
    };
  }

  /// `agentos://nearby-send?files=<base64-json>`
  static bool _isNearbySendLink(Uri uri) {
    return uri.host.toLowerCase() == 'nearby-send' ||
        (uri.pathSegments.isNotEmpty &&
            uri.pathSegments.first.toLowerCase() == 'nearby-send');
  }

  Future<void> _handleNearbySend(Uri uri) async {
    final filesParam = _extractQueryParam(uri, 'files');
    if (filesParam == null || filesParam.isEmpty) {
      _logger.warning('nearby-send link is missing the files parameter');
      return;
    }
    try {
      final percentDecoded = Uri.decodeComponent(filesParam);
      final decoded = utf8.decode(base64Decode(percentDecoded));
      final paths = (jsonDecode(decoded) as List).cast<String>();
      if (paths.isEmpty) return;
      _logger.info('Received ${paths.length} file(s) from the system context menu');
      NearbySendService.instance.enqueueFiles(paths);
      await _openNearbyTransferPanel();
    } catch (e) {
      _logger.warning('Failed to parse the nearby-send files parameter: $e');
    }
  }

  /// Extract parameter values from the raw URI query, to avoid `+` being interpreted as a space by [Uri.queryParameters].
  static String? _extractQueryParam(Uri uri, String key) {
    final query = uri.query;
    if (query.isEmpty) return null;
    final prefix = '$key=';
    for (final part in query.split('&')) {
      if (part.startsWith(prefix)) {
        return part.substring(prefix.length);
      }
    }
    return null;
  }

  Future<void> _openNearbyTransferPanel() async {
    await _waitForSystemController();
    if (!Get.isRegistered<SystemController>()) {
      _logger.warning('SystemController is not ready, cannot open the nearby transfer panel');
      return;
    }

    final system = Get.find<SystemController>();
    Size screenSize = Size.zero;
    try {
      screenSize = await windowManager.getSize();
    } catch (_) {}

    await system.launchApp('nearby_transfer', screenSize);
  }

  Future<void> _waitForBoot() async {
    if (Get.isRegistered<BootController>()) {
      final boot = Get.find<BootController>();
      if (!boot.isReady.value) {
        await boot.isReady.stream.firstWhere((ready) => ready);
      }
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }

  Future<void> _bringAppToForeground() async {
    try {
      await windowManager.show();
      await windowManager.focus();
    } catch (e) {
      _logger.fine('Failed to bring window to front: $e');
    }
  }

  Future<void> _openAgentStoreDetail(String appId) async {
    await _waitForSystemController();
    if (!Get.isRegistered<SystemController>()) {
      _logger.warning('SystemController is not ready, cannot open Agent Store');
      return;
    }

    final system = Get.find<SystemController>();
    Size screenSize = Size.zero;
    try {
      screenSize = await windowManager.getSize();
    } catch (_) {}

    await system.launchApp(_agentStoreAppId, screenSize);
    await _waitForAppInstallerController();
    final controller = Get.find<AppInstallerController>();
    await controller.openCatalogDetailByDeepLink(appId);
  }

  Future<void> _waitForSystemController({
    int maxAttempts = 100,
  }) async {
    for (var i = 0; i < maxAttempts; i++) {
      if (Get.isRegistered<SystemController>()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    _logger.warning('Timed out waiting for SystemController');
  }

  Future<void> _waitForAppInstallerController({
    int maxAttempts = 80,
  }) async {
    for (var i = 0; i < maxAttempts; i++) {
      if (Get.isRegistered<AppInstallerController>()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    _logger.warning('Timed out waiting for AppInstallerController');
  }
}
