/// Data model of native system notifications (macOS Notification Center / Windows Toast).
///
/// These models only describe "what to show" and contain no policy (whether muted, whether the window is in the foreground, etc.),
/// and policy is decided uniformly by `NativeNotificationPresenter`.
library;

import 'dart:convert';

/// Notification level (decides whether there is a sound and the scenario on Windows).
enum NativeNotificationLevel { info, success, warning, error }

/// Notification purpose.
enum NativeNotificationKind {
  /// Ordinary result notification (may carry action buttons, such as "Open containing folder").
  info,

  /// Notification that needs the user's decision (agree / decline), which stays on Windows until handled.
  decision,

  /// Progress notification (shows a progress bar and can update on Windows; macOS only shows the start state).
  progress,
}

/// An action button on the notification.
class NativeNotificationAction {
  const NativeNotificationAction({
    required this.id,
    required this.title,
    this.destructive = false,
    this.foreground = false,
  });

  /// Action identifier, returned to Dart as is.
  final String id;
  final String title;

  /// macOS: shown in destructive style (red).
  final bool destructive;

  /// Whether the app needs to be brought to the foreground after clicking (otherwise it completes in the background, such as "Decline").
  final bool foreground;

  Map<String, Object?> toMap() => <String, Object?>{
    'id': id,
    'title': title,
    'destructive': destructive,
    'foreground': foreground,
  };
}

/// Ask the native layer to show (or replace the one with the same id) a notification.
class NativeNotificationRequest {
  const NativeNotificationRequest({
    required this.id,
    required this.title,
    required this.body,
    required this.redactedTitle,
    required this.redactedBody,
    this.subtitle,
    this.groupId,
    this.level = NativeNotificationLevel.info,
    this.kind = NativeNotificationKind.info,
    this.actions = const <NativeNotificationAction>[],
    this.progress,
    this.iconPath,
    this.payload = const <String, Object?>{},
    this.silent = true,
    this.ttl,
  });

  /// Unique notification id; showing again with the same id means replacing.
  final String id;
  final String title;
  final String body;

  /// Title / body shown in privacy mode (without any business content).
  final String redactedTitle;
  final String redactedBody;
  final String? subtitle;

  /// Thread / group id (macOS threadIdentifier, Windows toast group).
  final String? groupId;
  final NativeNotificationLevel level;
  final NativeNotificationKind kind;
  final List<NativeNotificationAction> actions;

  /// 0..1; null means there is no progress bar.
  final double? progress;

  /// Local image file path (avatar, etc.); not sent in privacy mode.
  final String? iconPath;

  /// Payload returned as is, so the click target can still be located after a cold start.
  final Map<String, Object?> payload;
  final bool silent;

  /// The native layer withdraws it automatically after this duration (used for decision-type notifications).
  final Duration? ttl;

  Map<String, Object?> toMap({required bool redact}) => <String, Object?>{
    'id': id,
    'title': redact ? redactedTitle : title,
    'body': redact ? redactedBody : body,
    if (subtitle != null && !redact) 'subtitle': subtitle,
    if (groupId != null) 'groupId': groupId,
    'level': level.name,
    'kind': kind.name,
    'actions': <Map<String, Object?>>[for (final a in actions) a.toMap()],
    if (progress != null) 'progress': progress!.clamp(0.0, 1.0),
    if (iconPath != null && !redact) 'iconPath': iconPath,
    'payload': payload,
    'silent': silent,
    if (ttl != null) 'ttlMs': ttl!.inMilliseconds,
  };
}

/// Native layer capabilities (returned by `initialize`).
class NativeNotificationCapabilities {
  const NativeNotificationCapabilities({
    required this.supported,
    this.supportsProgressUpdate = false,
    this.supportsActions = false,
  });

  const NativeNotificationCapabilities.unsupported() : this(supported: false);

  final bool supported;

  /// Whether progress can be updated in place (Windows toast data binding).
  final bool supportsProgressUpdate;

  /// Whether action buttons can be shown.
  final bool supportsActions;
}

/// Native layer delivery result.
enum NativeDeliveryStatus {
  /// Submitted to the system notification center.
  delivered,

  /// The user denied the notification permission in system settings.
  denied,

  /// Not supported by the platform or runtime form (for example not macOS / Windows).
  unavailable,

  /// Other failures.
  failed,
}

/// Type of user action returned by the native layer.
enum NativeNotificationEventType { activated, action, dismissed }

class NativeNotificationEvent {
  const NativeNotificationEvent({
    required this.type,
    required this.id,
    this.actionId,
    this.payload = const <String, Object?>{},
  });

  final NativeNotificationEventType type;
  final String id;
  final String? actionId;
  final Map<String, Object?> payload;

  /// `kind` in the payload (`notifykit` / `live_prompt`).
  String? get payloadKind => payload['kind'] as String?;

  static NativeNotificationEvent? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final typeName = raw['type'] as String?;
    final id = raw['id'] as String?;
    if (typeName == null || id == null || id.isEmpty) return null;
    final type = NativeNotificationEventType.values
        .where((t) => t.name == typeName)
        .firstOrNull;
    if (type == null) return null;
    return NativeNotificationEvent(
      type: type,
      id: id,
      actionId: raw['actionId'] as String?,
      payload: _decodePayload(raw),
    );
  }

  /// The payload has two forms: macOS returns a Map directly (`payload`);
  /// Windows stuffs the payload into the toast activation arguments and returns a JSON string (`payloadJSON`).
  static Map<String, Object?> _decodePayload(Map<Object?, Object?> raw) {
    final payloadRaw = raw['payload'];
    if (payloadRaw is Map) {
      return Map<String, Object?>.from(payloadRaw);
    }
    final json = raw['payloadJSON'];
    if (json is String && json.isNotEmpty) {
      try {
        final decoded = jsonDecode(json);
        if (decoded is Map) return Map<String, Object?>.from(decoded);
      } catch (_) {}
    }
    return const <String, Object?>{};
  }
}
