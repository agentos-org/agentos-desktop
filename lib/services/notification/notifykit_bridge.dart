import 'dart:async';

import 'package:agentos_api/agentos_api.dart'
    show NotifyKitLevel, NotifyKitNotification, NotifyKitService;
import 'package:get/get.dart';
import 'package:logging/logging.dart';

import '../../shared/logging/app_logger.dart';
import 'native_notification_models.dart';
import 'native_notification_presenter.dart';
import 'notification_preferences.dart';
import 'notification_target_resolver.dart';

/// Provide action buttons for NotifyKit notifications of a given source.
typedef NotificationActionProvider =
    List<NativeNotificationAction> Function(NotifyKitNotification notification);

/// Handle an action click on a notification of a given source; [payload] is the full payload returned by the native layer.
typedef NotificationActionHandler =
    Future<void> Function(Map<String, Object?> payload, String actionId);

class _ActionSource {
  const _ActionSource(this.provider, this.handler);

  final NotificationActionProvider provider;
  final NotificationActionHandler handler;
}

/// Forwarding policy of a given source (unregistered sources use the default policy: no native notification when the window is in the foreground).
class NotificationSourcePolicy {
  const NotificationSourcePolicy({
    this.respectForeground = true,
    this.onNotDelivered,
    this.routeFor,
  });

  /// Whether to suppress the native notification when the main window is in the foreground.
  ///
  /// For sources with no other in-app display (for example the results of nearby transfer), it should be set to false.
  final bool respectForeground;

  /// Callback when the native notification was not delivered (permission denied, turned off in settings, platform unsupported, delivery failed, etc.),
  /// used to let the source fall back to in-app display by itself.
  final void Function(NotifyKitNotification notification, NativePresentResult result)?
  onNotDelivered;

  /// Identifier of the in-app page to open the target app and jump to after clicking a notification of this source; returning null means only open the app.
  ///
  /// The identifier is interpreted by the target app through `NotificationActivationRouter.registerRouteHandler`.
  final String? Function(NotifyKitNotification notification)? routeFor;
}

/// NotifyKit -> native system notification forwarding bridge.
///
/// Only consumes the incremental stream [NotifyKitService.published]:
/// - by default no native notification is sent when the window is in the foreground (decided uniformly by [NativeNotificationPresenter]),
///   sources with no other in-app display can override it through [NotificationSourcePolicy] and fall back by themselves when the native
///   notification is not delivered;
/// - the master switch / per-source mute / privacy mode / global rate limit are likewise handled uniformly by the presenter;
/// - the payload carries its own click target, so a click after a cold start can still be located.
class NotifyKitBridge {
  NotifyKitBridge._({
    NativeNotificationPresenter? presenter,
    NotificationTargetResolver? resolver,
    NotificationPreferences? preferences,
  }) : _presenter = presenter ?? NativeNotificationPresenter.instance,
       _resolver = resolver ?? const NotificationTargetResolver(),
       _prefs = preferences ?? NotificationPreferences.instance;

  static final NotifyKitBridge instance = NotifyKitBridge._();

  /// Test construction entry point.
  factory NotifyKitBridge.forTesting({
    required NativeNotificationPresenter presenter,
    required NotificationTargetResolver resolver,
    NotificationPreferences? preferences,
  }) => NotifyKitBridge._(
    presenter: presenter,
    resolver: resolver,
    preferences: preferences,
  );

  static final Logger _logger = AppLogger.getLogger('NotifyKitBridge');

  /// Native notification id prefix.
  static const String idPrefix = 'nk-';

  final NativeNotificationPresenter _presenter;
  final NotificationTargetResolver _resolver;
  final NotificationPreferences _prefs;
  final Map<String, _ActionSource> _actionSources = <String, _ActionSource>{};
  final Map<String, NotificationSourcePolicy> _policies =
      <String, NotificationSourcePolicy>{};
  StreamSubscription<NotifyKitNotification>? _subscription;

  /// Start forwarding notifications published by [service]. Repeated calls cancel the previous subscription first.
  void attach(NotifyKitService service) {
    unawaited(_subscription?.cancel());
    _subscription = service.published.listen(
      (notification) => unawaited(forward(notification)),
      onError: (Object e, StackTrace st) {
        _logger.warning('NotifyKit forward stream error', e, st);
      },
    );
  }

  Future<void> detach() async {
    await _subscription?.cancel();
    _subscription = null;
  }

  /// Register action buttons and their handler for notifications of [source] (for example "Open containing folder" of nearby transfer).
  void registerActions({
    required String source,
    required NotificationActionProvider provider,
    required NotificationActionHandler handler,
  }) {
    _actionSources[source] = _ActionSource(provider, handler);
  }

  /// Register a forwarding policy (foreground suppression, undelivered fallback) for [source]. Repeated registration overrides it.
  void registerSourcePolicy(String source, NotificationSourcePolicy policy) {
    _policies[source] = policy;
  }

  /// Handle an action on a native notification; returning true means a handler has taken over.
  Future<bool> handleAction(NativeNotificationEvent event) async {
    final actionId = event.actionId;
    final source = event.payload['source'] as String?;
    if (actionId == null || source == null) return false;
    final registered = _actionSources[source];
    if (registered == null) return false;
    try {
      await registered.handler(event.payload, actionId);
    } catch (e, st) {
      _logger.warning('Failed to handle notification action: $source/$actionId', e, st);
    }
    return true;
  }

  /// Convert a NotifyKit notification and hand it to the presenter.
  Future<NativePresentResult> forward(NotifyKitNotification n) async {
    unawaited(_prefs.recordSource(n.source));

    final target = _resolver.resolve(n.source, sourceType: n.sourceType);
    final policy = _policies[n.source];
    final route = _routeFor(policy, n);
    final request = NativeNotificationRequest(
      id: '$idPrefix${n.id}',
      title: n.count > 1 ? '${n.title} (×${n.count})' : n.title,
      body: n.message,
      redactedTitle: target.displayName,
      redactedBody: 'notifHiddenBody'.tr,
      subtitle: target.displayName,
      groupId: n.source,
      level: _mapLevel(n.level),
      actions: _actionSources[n.source]?.provider(n) ?? const [],
      payload: <String, Object?>{
        'kind': 'notifykit',
        'source': n.source,
        'sourceType': n.sourceType,
        'notificationId': n.id,
        'eventType': n.eventType,
        if (n.subjectId != null) 'subjectId': n.subjectId,
        if (target.appId != null) 'appId': target.appId,
        if (route != null) 'route': route,
        // Only third-party App sources receive notification.activated.
        if (n.sourceType == 'app' && target.appKitBundleId != null)
          'bundleId': target.appKitBundleId,
      },
      silent: n.level == NotifyKitLevel.info || n.level == NotifyKitLevel.success,
    );
    final result = await _presenter.present(
      request,
      source: n.source,
      respectForeground: policy?.respectForeground ?? true,
    );
    if (policy?.onNotDelivered != null &&
        result.inAppFallback != InAppFallback.none) {
      try {
        policy!.onNotDelivered!(n, result);
      } catch (e, st) {
        _logger.warning('Source fallback handling failed: ${n.source}', e, st);
      }
    }
    return result;
  }

  String? _routeFor(NotificationSourcePolicy? policy, NotifyKitNotification n) {
    final resolver = policy?.routeFor;
    if (resolver == null) return null;
    try {
      final route = resolver(n);
      return (route == null || route.isEmpty) ? null : route;
    } catch (e, st) {
      _logger.warning('Failed to resolve notification click page: ${n.source}', e, st);
      return null;
    }
  }

  static NativeNotificationLevel _mapLevel(NotifyKitLevel level) =>
      switch (level) {
        NotifyKitLevel.info => NativeNotificationLevel.info,
        NotifyKitLevel.success => NativeNotificationLevel.success,
        NotifyKitLevel.warning => NativeNotificationLevel.warning,
        NotifyKitLevel.error => NativeNotificationLevel.error,
      };
}
