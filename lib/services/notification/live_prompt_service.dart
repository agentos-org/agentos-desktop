import 'dart:async';

import 'native_notification_models.dart';
import 'native_notification_presenter.dart';

/// Description of a "live" native notification: one that needs the user's decision on the spot (agree / decline) or shows progress.
///
/// Unlike the "result events" of NotifyKit, these notifications carry local callbacks (for example
/// `Completer<TransferDecision>`), and cannot and should not go through the stateless pipeline of NotifyKit.
class LivePromptSpec {
  const LivePromptSpec({
    required this.subjectId,
    required this.source,
    required this.kind,
    required this.title,
    required this.body,
    required this.redactedTitle,
    required this.redactedBody,
    this.subtitle,
    this.actions = const <NativeNotificationAction>[],
    this.iconPath,
    this.ttl,
    this.onExpired,
    this.silent = true,
    this.targetAppId,
    this.targetRoute,
    this.level = NativeNotificationLevel.info,
    this.initialProgress,
    this.respectForeground = true,
  });

  /// Business subject id (for example the transfer sessionId), which together with [kind] determines the native notification id.
  final String subjectId;

  /// Source identifier (used for mute judgment), for example `nearby_transfer`.
  final String source;
  final NativeNotificationKind kind;
  final String title;
  final String body;
  final String redactedTitle;
  final String redactedBody;
  final String? subtitle;
  final List<NativeNotificationAction> actions;
  final String? iconPath;

  /// After expiry the native notification is withdrawn automatically and [onExpired] is called back (decision-type requests usually have a timeout).
  final Duration? ttl;
  final void Function()? onExpired;
  final bool silent;

  /// ID of the desktop app to open after clicking the notification body.
  final String? targetAppId;

  /// Identifier of the in-app page to jump to after opening [targetAppId] (interpreted by the route handler registered by that app).
  final String? targetRoute;
  final NativeNotificationLevel level;
  final double? initialProgress;

  /// Whether to suppress the native notification when the main window is in the foreground.
  ///
  /// Suppressed by default (it is already visible in the app). When the caller no longer provides an in-app display and the system notification is the only entry point
  /// (for example nearby transfer), it should be set to false, and the native notification must be sent even when the window is in the foreground.
  final bool respectForeground;
}

/// Handle returned by [LivePromptService.present].
class LivePromptHandle {
  LivePromptHandle._(this._service, this._prompt, this.result);

  final LivePromptService _service;
  final _LivePrompt _prompt;

  /// Native display result; when it is not [NativePresentResult.delivered], the caller should fall back to in-app display according to
  /// [NativePresentResult.inAppFallback].
  final NativePresentResult result;

  String get id => _prompt.id;

  /// Whether it has been delivered as a native notification.
  bool get deliveredNatively => _prompt.delivered;

  /// ID of the action the user clicked on the native notification (for example `accept` / `decline`).
  Stream<String> get actions => _prompt.actions.stream;

  /// The user clicked the notification body (rather than a button).
  ///
  /// Notification buttons on macOS only show on hover, and clicking the body makes the system remove the notification;
  /// the caller can use this to move the decision entry into the app.
  Stream<void> get activations => _prompt.activations.stream;

  /// Update progress (only Windows refreshes in place; with built-in throttling: >=1s and >=1% change).
  void updateProgress(double progress) => _service._updateProgress(_prompt, progress);

  /// Withdraw the native notification and release resources, idempotent.
  Future<void> retire() => _service._retire(_prompt);
}

class _LivePrompt {
  _LivePrompt({required this.id, required this.spec});

  final String id;
  final LivePromptSpec spec;
  final StreamController<String> actions = StreamController<String>.broadcast();
  final StreamController<void> activations = StreamController<void>.broadcast();
  Timer? ttlTimer;
  bool delivered = false;
  bool retired = false;
  DateTime? lastProgressAt;
  double lastProgress = -1;
}

/// Local LivePrompt registry: lifecycle and callback routing of decision / progress native notifications.
class LivePromptService {
  LivePromptService._();

  static final LivePromptService instance = LivePromptService._();

  /// Progress throttling parameters.
  static const Duration progressMinInterval = Duration(seconds: 1);
  static const double progressMinDelta = 0.01;

  NativeNotificationPresenter presenter = NativeNotificationPresenter.instance;
  DateTime Function() clock = DateTime.now;

  final Map<String, _LivePrompt> _active = <String, _LivePrompt>{};

  /// Notification id prefix, used to recognize native events of LivePrompt.
  static const String idPrefix = 'lp-';

  static String promptId(NativeNotificationKind kind, String subjectId) =>
      '$idPrefix${kind.name}-$subjectId';

  bool isLivePromptId(String id) => id.startsWith(idPrefix);

  Future<LivePromptHandle> present(LivePromptSpec spec) async {
    final id = promptId(spec.kind, spec.subjectId);

    // An old prompt with the same id is replaced directly by the native layer, and only local resources are released.
    final previous = _active.remove(id);
    if (previous != null) {
      _dispose(previous);
    }

    final prompt = _LivePrompt(id: id, spec: spec);
    _active[id] = prompt;

    final request = NativeNotificationRequest(
      id: id,
      title: spec.title,
      body: spec.body,
      redactedTitle: spec.redactedTitle,
      redactedBody: spec.redactedBody,
      subtitle: spec.subtitle,
      groupId: spec.source,
      level: spec.level,
      kind: spec.kind,
      actions: spec.actions,
      progress: spec.initialProgress,
      iconPath: spec.iconPath,
      payload: <String, Object?>{
        'kind': 'live_prompt',
        'subjectId': spec.subjectId,
        'source': spec.source,
        'promptKind': spec.kind.name,
        if (spec.targetAppId != null) 'appId': spec.targetAppId,
        if (spec.targetRoute != null) 'route': spec.targetRoute,
      },
      silent: spec.silent,
      ttl: spec.ttl,
    );

    final result = await presenter.present(
      request,
      source: spec.source,
      respectForeground: spec.respectForeground,
    );
    prompt.delivered = result == NativePresentResult.delivered;

    final ttl = spec.ttl;
    if (ttl != null && !prompt.retired) {
      prompt.ttlTimer = Timer(ttl, () {
        if (prompt.retired) return;
        final onExpired = spec.onExpired;
        unawaited(_retire(prompt));
        onExpired?.call();
      });
    }
    return LivePromptHandle._(this, prompt, result);
  }

  /// Handle a native event; returning true means the event belongs to some LivePrompt.
  bool handleEvent(NativeNotificationEvent event) {
    if (!isLivePromptId(event.id)) return false;
    final prompt = _active[event.id];
    if (prompt == null) return true; // Old notification left over after a cold start: it only needs to be ignored
    if (event.type == NativeNotificationEventType.action &&
        event.actionId != null &&
        !prompt.actions.isClosed) {
      prompt.actions.add(event.actionId!);
    } else if (event.type == NativeNotificationEventType.activated &&
        !prompt.activations.isClosed) {
      prompt.activations.add(null);
    }
    return true;
  }

  /// Whether there is a prompt still waiting for the user to handle (for tests / diagnostics).
  int get activeCount => _active.length;

  void _updateProgress(_LivePrompt prompt, double progress) {
    if (prompt.retired || !prompt.delivered) return;
    if (!presenter.supportsProgressUpdate) return;
    final value = progress.clamp(0.0, 1.0);
    final now = clock();
    final last = prompt.lastProgressAt;
    final isFinal = value >= 1.0;
    if (!isFinal && last != null) {
      if (now.difference(last) < progressMinInterval) return;
      if ((value - prompt.lastProgress).abs() < progressMinDelta) return;
    }
    prompt.lastProgressAt = now;
    prompt.lastProgress = value;
    unawaited(
      presenter.update(
        prompt.id,
        progress: value,
        statusText: '${(value * 100).round()}%',
      ),
    );
  }

  Future<void> _retire(_LivePrompt prompt) async {
    if (prompt.retired) return;
    final wasDelivered = prompt.delivered;
    _dispose(prompt);
    if (wasDelivered) {
      await presenter.remove(prompt.id);
    }
  }

  void _dispose(_LivePrompt prompt) {
    prompt.retired = true;
    prompt.ttlTimer?.cancel();
    prompt.ttlTimer = null;
    if (identical(_active[prompt.id], prompt)) {
      _active.remove(prompt.id);
    }
    if (!prompt.actions.isClosed) {
      unawaited(prompt.actions.close());
    }
    if (!prompt.activations.isClosed) {
      unawaited(prompt.activations.close());
    }
  }
}
