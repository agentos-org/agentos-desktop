import 'dart:async';

import 'package:logging/logging.dart';

import '../../shared/logging/app_logger.dart';
import 'native_notification_channel.dart';
import 'native_notification_models.dart';
import 'notification_preferences.dart';
import 'notification_window.dart';

/// Result of one display request.
enum NativePresentResult {
  /// Submitted to the system notification center, and the caller should no longer grab the foreground.
  delivered,

  /// The main window is in the foreground and the user can already see the in-app display, so no native notification or foreground grab is needed.
  suppressedForeground,

  /// Blocked by user preferences (master switch off / source muted). Falls back to in-app display.
  suppressedByPolicy,

  /// Platform unsupported, permission denied or delivery failed. Falls back to the old behavior.
  failed;

  /// Whether the user has already been "notified", with no need to force showing the main window again.
  bool get userNotified => this == delivered || this == suppressedForeground;

  /// How the app should fall back to display when it is not covered by a native notification.
  InAppFallback get inAppFallback => switch (this) {
    delivered => InAppFallback.none,
    // The window is already in front of the user: only the in-app display is needed, with no need to grab the foreground again.
    suppressedForeground => InAppFallback.cardOnly,
    // The user turned off native notifications / muted / permission denied / platform unsupported / delivery failed:
    // keep the old behavior, bringing the main window to the foreground first and then showing the in-app card.
    suppressedByPolicy || failed => InAppFallback.windowAndCard,
  };
}

/// In-app fallback method when native notifications are unavailable.
enum InAppFallback {
  /// Already covered by a native notification, no in-app display needed.
  none,

  /// Only show the in-app card (the window is already in the foreground).
  cardOnly,

  /// Bring the main window to the foreground first, then show the in-app card (the old behavior).
  windowAndCard,
}

/// Unified exit of native notifications: handles policy (switch / mute / foreground suppression / privacy / rate limiting) before calling the native bridge.
class NativeNotificationPresenter {
  NativeNotificationPresenter._();

  static final NativeNotificationPresenter instance =
      NativeNotificationPresenter._();

  static final Logger _logger = AppLogger.getLogger(
    'NativeNotificationPresenter',
  );

  /// Global rate limit: the maximum number of native notifications delivered within a sliding window, to prevent an abnormal source from flooding.
  static const int _maxPerWindow = 8;
  static const Duration _rateWindow = Duration(seconds: 10);

  final NativeNotificationChannel _channel = NativeNotificationChannel.instance;
  final NotificationPreferences _prefs = NotificationPreferences.instance;
  final List<DateTime> _recentDeliveries = <DateTime>[];

  /// Replaceable in tests: returns whether the main window is in the foreground.
  Future<bool> Function() foregroundProbe = NotificationWindow.isForeground;

  /// Replaceable in tests: the current time.
  DateTime Function() clock = DateTime.now;

  NativeNotificationCapabilities get capabilities => _channel.capabilities;

  bool get available => _channel.capabilities.supported;

  /// Whether the native layer supports updating progress in place.
  bool get supportsProgressUpdate => _channel.capabilities.supportsProgressUpdate;

  Stream<NativeNotificationEvent> get events => _channel.events;

  Future<void> initialize() async {
    final caps = await _channel.initialize();
    _logger.info(
      'Native notification bridge: supported=${caps.supported}, '
      'progressUpdate=${caps.supportsProgressUpdate}, actions=${caps.supportsActions}',
    );
  }

  /// Called after the listener is ready, so the native layer starts delivering user actions (including those cached during a cold start).
  Future<void> ready() => _channel.ready();

  /// Whether a native notification for [source] would be let through now (rate limiting and delivery result not yet considered).
  ///
  /// The caller can use this to skip work that is costly to prepare (for example downloading an avatar).
  Future<bool> shouldPresent(String source, {bool respectForeground = true}) async {
    if (!available) return false;
    if (!_prefs.nativeEnabled || _prefs.isMuted(source)) return false;
    if (respectForeground && await foregroundProbe()) return false;
    return true;
  }

  /// Show [request] according to policy.
  ///
  /// [source] is used for mute judgment; when [respectForeground] is true no native notification is sent while the window is in the foreground.
  Future<NativePresentResult> present(
    NativeNotificationRequest request, {
    required String source,
    bool respectForeground = true,
  }) async {
    if (!available) return NativePresentResult.failed;
    if (!_prefs.nativeEnabled || _prefs.isMuted(source)) {
      return NativePresentResult.suppressedByPolicy;
    }
    if (respectForeground && await foregroundProbe()) {
      return NativePresentResult.suppressedForeground;
    }
    if (!_allowByRate()) {
      _logger.warning('Native notification globally rate-limited, dropped: ${request.id}');
      // A rate-limit drop does not equal "the user has been notified", and the caller can fall back to in-app display.
      return NativePresentResult.failed;
    }

    final status = await _channel.show(
      request.toMap(redact: _prefs.hideContent),
    );
    if (status == NativeDeliveryStatus.delivered) {
      return NativePresentResult.delivered;
    }
    _logger.info('Native notification not delivered: ${request.id} -> ${status.name}');
    return NativePresentResult.failed;
  }

  Future<void> update(String id, {double? progress, String? statusText}) =>
      _channel.update(id, progress: progress, statusText: statusText);

  Future<void> remove(String id) => _channel.remove(id);

  bool _allowByRate() {
    final now = clock();
    _recentDeliveries.removeWhere((t) => now.difference(t) > _rateWindow);
    if (_recentDeliveries.length >= _maxPerWindow) return false;
    _recentDeliveries.add(now);
    return true;
  }
}
