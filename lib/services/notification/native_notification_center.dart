import 'dart:async';

import 'package:agentos_api/agentos_api.dart' show NotifyKitService;
import 'package:logging/logging.dart';

import '../../shared/logging/app_logger.dart';
import 'native_notification_presenter.dart';
import 'nearby_transfer_notifier.dart';
import 'notification_activation_router.dart';
import 'notification_icon_cache.dart';
import 'notifykit_bridge.dart';

/// Assembly entry point of native system notifications on desktop.
///
/// Startup order:
/// 1. [initialize] (Bootstrap): initialize the native bridge, and attach the NotifyKit forwarding and user action routing;
/// 2. [onBootReady] (after BootController is ready): tell the native layer to start delivering user actions,
///    guaranteeing that a notification click during a cold start can also be handled once the app is ready.
class NativeNotificationCenter {
  NativeNotificationCenter._();

  static final NativeNotificationCenter instance = NativeNotificationCenter._();

  static final Logger _logger = AppLogger.getLogger('NativeNotificationCenter');

  bool _initialized = false;

  Future<void> initialize({required NotifyKitService notifyKit}) async {
    final presenter = NativeNotificationPresenter.instance;
    try {
      await presenter.initialize();
    } catch (e, st) {
      _logger.warning('Native notification initialization failed, falling back to in-app notifications', e, st);
    }
    NotificationActivationRouter.instance.attach(presenter.events);
    NearbyTransferNotifier.instance.registerBridgeActions();
    // Attach even if the native bridge is unavailable: the presenter rejects uniformly and lets the caller fall back, at negligible cost.
    NotifyKitBridge.instance.attach(notifyKit);
    unawaited(NotificationIconCache.instance.pruneOld());
    _initialized = true;
  }

  /// Called after the main UI is ready.
  Future<void> onBootReady() async {
    if (!_initialized) return;
    await NativeNotificationPresenter.instance.ready();
  }

  Future<void> dispose() async {
    await NotifyKitBridge.instance.detach();
  }
}
