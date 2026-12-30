import 'dart:async';
import 'dart:ui' show Size;

import 'package:agentos_runtime/agentos_runtime.dart'
    show GatewayHost;
import 'package:get/get.dart';
import 'package:logging/logging.dart';
import 'package:window_manager/window_manager.dart';

import '../../desktop/window_manager/system_provider.dart';
import '../../shared/logging/app_logger.dart';
import 'live_prompt_service.dart';
import 'native_notification_models.dart';
import 'notification_window.dart';
import 'notifykit_bridge.dart';

/// Unified landing point for user actions on native notifications (body click / button click / dismiss).
///
/// - buttons: handed to LivePrompt first (agree / decline), then to the handler registered by the NotifyKit source;
/// - body click: bring the main window to the foreground -> open the source app -> push `notification.activated` to the third-party App.
class NotificationActivationRouter {
  NotificationActivationRouter._();

  static final NotificationActivationRouter instance =
      NotificationActivationRouter._();

  static final Logger _logger = AppLogger.getLogger(
    'NotificationActivationRouter',
  );

  StreamSubscription<NativeNotificationEvent>? _subscription;
  final Map<String, void Function(String route)> _routeHandlers =
      <String, void Function(String route)>{};

  void attach(Stream<NativeNotificationEvent> events) {
    unawaited(_subscription?.cancel());
    _subscription = events.listen(
      (event) => unawaited(handle(event)),
      onError: (Object e, StackTrace st) {
        _logger.warning('Native notification event stream error', e, st);
      },
    );
  }

  Future<void> handle(NativeNotificationEvent event) async {
    try {
      switch (event.type) {
        case NativeNotificationEventType.dismissed:
          LivePromptService.instance.handleEvent(event);
        case NativeNotificationEventType.action:
          if (LivePromptService.instance.handleEvent(event)) return;
          final handled = await NotifyKitBridge.instance.handleAction(event);
          if (!handled) {
            // A button click that nobody claims degrades to a "body click".
            await activatePayload(event.payload);
          }
        case NativeNotificationEventType.activated:
          LivePromptService.instance.handleEvent(event);
          await activatePayload(event.payload);
      }
    } catch (e, st) {
      _logger.warning('Failed to handle native notification event: ${event.type.name}/${event.id}', e, st);
    }
  }

  /// Register a page route handler for the desktop app [appId]: when a notification is clicked and the payload carries a `route` field,
  /// it is handed here before the app is opened (the handler should only record/execute the navigation intent and not block).
  void registerRouteHandler(
    String appId,
    void Function(String route) handler,
  ) {
    _routeHandlers[appId] = handler;
  }

  /// Landing point after clicking the notification body; also reused by the `agentos://notification/open` deep link.
  ///
  /// Payload fields: `appId` (desktop app id), `route` (target in-app page identifier),
  /// `bundleId` (AppKit bundleId), `notificationId`, `eventType`, `subjectId`.
  Future<void> activatePayload(Map<String, Object?> payload) async {
    await NotificationWindow.bringToFront();

    final appId = payload['appId'] as String?;
    if (appId != null && appId.isNotEmpty) {
      final route = payload['route'] as String?;
      if (route != null && route.isNotEmpty) {
        _dispatchRoute(appId, route);
      }
      await _launchApp(appId);
    }

    final bundleId = payload['bundleId'] as String?;
    final notificationId = payload['notificationId'] as String?;
    if (bundleId != null &&
        bundleId.isNotEmpty &&
        notificationId != null &&
        notificationId.isNotEmpty) {
      final appKit = GatewayHost.instance.appKitService;
      if (appKit == null) {
        _logger.fine('AppKit is not ready, cannot push notification.activated');
        return;
      }
      final subjectId = payload['subjectId'] as String?;
      appKit.publishNotificationActivated(
        bundleId,
        notificationId: notificationId,
        eventType: (payload['eventType'] as String?) ?? '',
        subjectId: (subjectId == null || subjectId.isEmpty) ? null : subjectId,
      );
    }
  }

  void _dispatchRoute(String appId, String route) {
    final handler = _routeHandlers[appId];
    if (handler == null) {
      _logger.fine('App $appId has no page route handler registered, ignoring route=$route');
      return;
    }
    try {
      handler(route);
    } catch (e, st) {
      _logger.warning('Failed to handle notification page route: $appId/$route', e, st);
    }
  }

  Future<void> _launchApp(String appId) async {
    for (var i = 0; i < 100 && !Get.isRegistered<SystemController>(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (!Get.isRegistered<SystemController>()) {
      _logger.warning('SystemController is not ready, cannot open app $appId');
      return;
    }
    Size screenSize = Size.zero;
    try {
      screenSize = await windowManager.getSize();
    } catch (_) {}
    await Get.find<SystemController>().launchApp(appId, screenSize);
  }
}
