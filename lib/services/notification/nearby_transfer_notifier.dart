import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;

import 'package:agentos_api/agentos_api.dart'
    show
        NotifyKitLevel,
        NotifyKitNotification,
        TransferCancelSource,
        TransferSession,
        TransferState;
import 'package:agentos_runtime/agentos_runtime.dart'
    hide RuntimeTrString, AppLogger;
import 'package:get/get.dart';
import 'package:logging/logging.dart';

import '../../apps/nearby_transfer/nearby_transfer_navigation.dart';
import '../../kernel/boot/bootstrap.dart';
import '../../shared/logging/app_logger.dart';
import '../system/notification_service.dart';
import 'live_prompt_service.dart';
import 'native_notification_models.dart';
import 'native_notification_presenter.dart';
import 'notification_activation_router.dart';
import 'notification_icon_cache.dart';
import 'notification_window.dart';
import 'notifykit_bridge.dart';
import 'received_file_opener.dart';

/// Notification orchestration of nearby transfer.
///
/// Layering principles (consistent with the NotifyKit contract):
/// - **decision / progress** (agree/decline, receive progress) carry local callbacks and go through [LivePromptService];
/// - **results** (complete / fail / cancel / expire / pairing success) are stateless events and go through NotifyKit,
///   which [NotifyKitBridge] then turns into native notifications;
/// - requests / pairing / progress / results all send macOS / Windows system notifications, and are not subject to
///   the "main window in the foreground" suppression;
///
/// Platform differences:
/// - **macOS**: it was measured that system notifications have no "agree / decline" buttons or progress bar, only a message body, so
///   **the old behavior is always triggered** - first bring the main window to the foreground, then pop up the in-app top-right card
///   ([NotificationService]), with the system notification as an extra reminder; where a click on the notification body lands:
///   - file request (auto-receive not on): only open AgentOS, and re-pop the card if the request is still pending;
///   - receiving / complete / failed / cancelled / expired: open AgentOS and the nearby transfer app, and jump to the "Receive" page;
///   - others (pairing request / pairing success): open the nearby transfer app;
/// - **other platforms (Windows not verified yet, kept as is)**: native system notifications come first, and the in-app card is only a fallback
///   (when system notifications are unavailable, bring the window to the front first and then pop the card); clicking the body of a decision notification also pops the card.
class NearbyTransferNotifier {
  NearbyTransferNotifier._();

  static final NearbyTransferNotifier instance = NearbyTransferNotifier._();

  static final Logger _logger = AppLogger.getLogger('NearbyTransferNotifier');

  /// NotifyKit source identifier and desktop app id.
  static const String source = 'nearby_transfer';

  static const String actionAccept = 'accept';
  static const String actionDecline = 'decline';
  static const String actionOpenFolder = 'open_folder';

  /// Consistent with the 60 second wait of `requireConfirm` on the runtime side and the 30 second window of pairing.
  static const Duration transferDecisionTtl = Duration(seconds: 60);
  static const Duration pairingDecisionTtl = Duration(seconds: 30);

  static const int _maxRememberedReceives = 32;

  /// Identifier of the page to jump to inside the nearby transfer app after clicking the notification (interpreted by [_handleRoute]).
  static const String routeReceive = 'receive';

  /// Whether to suppress native notifications when the window is in the foreground.
  ///
  /// macOS always brings the window to the foreground first, and if suppression applied in the foreground the system notification would almost never appear;
  /// on other platforms the system notification is the preferred entry and must be sent in the foreground too. So it is never suppressed.
  static const bool _respectForeground = false;

  /// macOS always triggers the old behavior (window to front + in-app card), and enables click routing.
  static bool get _macOSLegacyCard => Platform.isMacOS;

  final LinkedHashMap<String, _ReceivedInfo> _received =
      LinkedHashMap<String, _ReceivedInfo>();

  /// Subjects for which an in-app card was shown recently (transfer sessionId / pairing fingerprint), bounded.
  ///
  /// When native delivery of a result notification fails, if the subject already has a card on display, the card presents the result itself,
  /// and no extra toast is needed.
  final LinkedHashSet<String> _cardSubjects = LinkedHashSet<String>();
  bool _bridgeRegistered = false;

  /// Register the "Open containing folder" action and the source policy with the NotifyKit forwarding bridge (idempotent).
  void registerBridgeActions() {
    if (_bridgeRegistered) return;
    _bridgeRegistered = true;
    NotifyKitBridge.instance.registerActions(
      source: source,
      provider: _actionsFor,
      handler: _handleAction,
    );
    NotifyKitBridge.instance.registerSourcePolicy(
      source,
      NotificationSourcePolicy(
        respectForeground: _respectForeground,
        // macOS always pops the card and needs no undelivered fallback; other platforms keep "fall back only when unavailable".
        onNotDelivered: _macOSLegacyCard ? null : _onResultNotDelivered,
        routeFor: _macOSLegacyCard ? _routeFor : null,
      ),
    );
    NotificationActivationRouter.instance.registerRouteHandler(
      source,
      _handleRoute,
    );
  }

  /// Clicking a result notification (complete / fail / cancel / expire) jumps to the "Receive" page; others only open the app.
  static String? _routeFor(NotifyKitNotification n) => switch (n.eventType) {
    'transfer.completed' ||
    'transfer.failed' ||
    'transfer.cancelled' ||
    'transfer.expired' => routeReceive,
    _ => null,
  };

  static void _handleRoute(String route) {
    if (route == routeReceive) {
      NearbyTransferNavigation.request(NearbyTransferNavigation.receive);
    }
  }

  void _rememberCardSubject(String subject) {
    _cardSubjects.remove(subject);
    _cardSubjects.add(subject);
    while (_cardSubjects.length > _maxRememberedReceives) {
      _cardSubjects.remove(_cardSubjects.first);
    }
  }

  /// Fallback when a result notification (complete / fail / cancel / expire / pairing success) did not get delivered as a system notification.
  static void _onResultNotDelivered(
    NotifyKitNotification n,
    NativePresentResult result,
  ) {
    final subject = n.subjectId;
    // The result of a transfer is presented by the in-app card itself; the pairing card collapses right after agreeing and has no result state,
    // so pairing success still needs an in-app hint (consistent with the old behavior).
    if (n.eventType != 'transfer.pairing.succeeded' &&
        subject != null &&
        instance._cardSubjects.contains(subject)) {
      return;
    }
    final type = switch (n.level) {
      NotifyKitLevel.success => NotificationType.success,
      NotifyKitLevel.warning => NotificationType.warning,
      NotifyKitLevel.error => NotificationType.error,
      NotifyKitLevel.info => NotificationType.info,
    };
    showNotification(n.title, n.message, type: type);
  }

  List<NativeNotificationAction> _actionsFor(NotifyKitNotification n) {
    final subject = n.subjectId;
    if (n.eventType == 'transfer.completed' &&
        subject != null &&
        _received.containsKey(subject)) {
      return <NativeNotificationAction>[
        NativeNotificationAction(
          id: actionOpenFolder,
          title: 'nearbyOpenSaveDir'.tr,
        ),
      ];
    }
    return const <NativeNotificationAction>[];
  }

  Future<void> _handleAction(
    Map<String, Object?> payload,
    String actionId,
  ) async {
    if (actionId != actionOpenFolder) return;
    final info = _received[payload['subjectId']];
    if (info == null) return;
    await ReceivedFileOpener.reveal(info.saveDir, info.fileNames);
  }

  void _remember(String sessionId, _ReceivedInfo info) {
    _received.remove(sessionId);
    _received[sessionId] = info;
    while (_received.length > _maxRememberedReceives) {
      _received.remove(_received.keys.first);
    }
  }

  void _publishResult({
    required String sessionId,
    required String eventType,
    required NotifyKitLevel level,
    required String title,
    required String message,
  }) {
    try {
      Bootstrap.agentosRuntime?.notifyKit.publishSystem(
        source: source,
        eventType: eventType,
        title: title,
        message: message.isEmpty ? title : message,
        level: level,
        subjectId: sessionId,
      );
    } catch (e, st) {
      _logger.warning('Failed to publish transfer result notification: $eventType', e, st);
    }
  }

  /// An incoming device-to-device file transfer request.
  ///
  /// [saveDir] is the current save directory.
  Future<void> handleIncoming({
    required PendingTransferRequest request,
    required RuntimeServiceLocator locator,
    required String saveDir,
  }) async {
    final sessionId = request.sessionId;
    final presenter = NativeNotificationPresenter.instance;
    final legacyCard = _macOSLegacyCard;

    var displayName = request.senderAlias;
    String? avatarUrl;
    for (final peer in locator.discoveredPeers) {
      if (peer.deviceId == request.senderDeviceId) {
        displayName = peer.name.isNotEmpty ? peer.name : request.senderHost;
        // Use the P2P avatar URL, fetching the avatar directly from the peer device
        if (peer.avatarUrl != null && peer.avatarUrl!.isNotEmpty) {
          avatarUrl =
              'https://${peer.host}:${peer.port}/api/localsend/v2/avatar';
        }
        break;
      }
    }
    if (displayName.isEmpty) displayName = request.senderHost;

    final fileNames = request.files.map((f) => f.fileName).toList();
    final summary = _summary(displayName, fileNames);

    final progress = _ReplaySubject<double>();
    final externalDecision = _ReplaySubject<bool>();
    StreamSubscription<TransferSession>? recvProgressSub;
    LivePromptHandle? decisionPrompt;
    LivePromptHandle? progressPrompt;
    StreamSubscription<String>? nativeActionSub;
    StreamSubscription<void>? nativeActivationSub;
    var decided = request.autoAccepted;
    var accepted = request.autoAccepted;
    var finished = false;
    var cardShown = false;

    void finish() {
      if (finished) return;
      finished = true;
      unawaited(recvProgressSub?.cancel());
      unawaited(nativeActionSub?.cancel());
      unawaited(nativeActivationSub?.cancel());
      unawaited(decisionPrompt?.retire());
      unawaited(progressPrompt?.retire());
      unawaited(progress.close());
      unawaited(externalDecision.close());
    }

    void startProgressListening() {
      unawaited(recvProgressSub?.cancel());
      recvProgressSub = locator.fileTransferProgressStream?.listen((session) {
        if (session.transferId != sessionId) return;
        switch (session.state) {
          case TransferState.cancelled:
            // Distinguish whether the local receiver cancelled actively or the sender cancelled: the wording differs.
            final cancelledByLocal =
                session.cancelSource == TransferCancelSource.local;
            progress.add(cancelledByLocal
                ? kTransferProgressCancelledByLocal
                : kTransferProgressCancelledByPeer);
            _publishResult(
              sessionId: sessionId,
              eventType: 'transfer.cancelled',
              level: NotifyKitLevel.warning,
              title: cancelledByLocal
                  ? 'nearbyReceiveCancelledByUser'.tr
                  : 'nearbyReceiveCancelledBySender'.tr,
              message: summary,
            );
            finish();
          case TransferState.completed:
            progress.add(1.0);
            _remember(sessionId, _ReceivedInfo(saveDir, fileNames));
            _publishResult(
              sessionId: sessionId,
              eventType: 'transfer.completed',
              level: NotifyKitLevel.success,
              title: 'nearbyReceiveComplete'.tr,
              message: summary,
            );
            finish();
          case TransferState.failed:
            // The in-app card keeps the old behavior (treated as completed), while the result notification marks it as failed truthfully.
            progress.add(1.0);
            _publishResult(
              sessionId: sessionId,
              eventType: 'transfer.failed',
              level: NotifyKitLevel.error,
              title: 'nearbyReceiveFailed'.tr,
              message: summary,
            );
            finish();
          default:
            progress.add(session.progress);
            progressPrompt?.updateProgress(session.progress);
        }
      });
    }

    Future<NativePresentResult> presentProgress({String? iconPath}) async {
      final handle = await LivePromptService.instance.present(
        LivePromptSpec(
          subjectId: sessionId,
          source: source,
          kind: NativeNotificationKind.progress,
          title: 'nearbyAutoReceiveTitle'.tr,
          body: summary,
          redactedTitle: 'nearbyTransfer'.tr,
          redactedBody: 'notifHiddenBody'.tr,
          subtitle: 'nearbyTransfer'.tr,
          iconPath: iconPath,
          // Open the nearby transfer app after clicking; macOS further jumps to the "Receive" page.
          targetAppId: source,
          targetRoute: legacyCard ? routeReceive : null,
          initialProgress: 0.0,
          respectForeground: _respectForeground,
        ),
      );
      if (finished) {
        unawaited(handle.retire());
      } else {
        progressPrompt = handle;
      }
      return handle.result;
    }

    // In-app card: always popped on macOS; on other platforms only a fallback (or the entry when the user clicks the body of a decision notification).
    // It references acceptRequest / declineRequest mutually, so it is declared first and assigned later.
    late final void Function({bool force}) showCard;
    late final Future<void> Function(NativePresentResult result)
    fallbackIfNeeded;

    void acceptRequest({required bool fromNative}) {
      if (decided) return;
      decided = true;
      accepted = true;
      request.accept();
      startProgressListening();
      unawaited(decisionPrompt?.retire());
      if (fromNative) {
        externalDecision.add(true);
        // The macOS card is already showing the receive progress, so no extra progress notification is sent;
        // on other platforms there is no in-app card: the decision notification is replaced by a progress notification (Windows in-place progress bar).
        if (!legacyCard) {
          unawaited(presentProgress().then(fallbackIfNeeded));
        }
      }
    }

    void declineRequest({required bool fromNative}) {
      if (decided) return;
      decided = true;
      request.decline();
      if (fromNative) externalDecision.add(false);
      finish();
    }

    void expireRequest() {
      if (decided || finished) return;
      decided = true;
      // The runtime itself already handled it as "decline" after 60 seconds; here it is made up once idempotently and the in-app card is collapsed.
      request.decline();
      externalDecision.add(false);
      _publishResult(
        sessionId: sessionId,
        eventType: 'transfer.expired',
        level: NotifyKitLevel.warning,
        title: 'nearbyRequestExpired'.tr,
        message: summary,
      );
      finish();
    }

    showCard = ({bool force = false}) {
      // force: the card may have been closed by the user, and it must be popped again when the request is still pending.
      if (cardShown && !force) return;
      // A declined / expired request no longer needs an in-app decision entry.
      if (decided && !accepted) return;
      cardShown = true;
      _rememberCardSubject(sessionId);
      NotificationService.instance.showTransferRequest(
        senderName: displayName,
        fileCount: request.files.length,
        saveDir: saveDir,
        senderAvatarUrl: avatarUrl,
        autoAccepted: request.autoAccepted,
        onAccept: request.autoAccepted
            ? null
            : () => acceptRequest(fromNative: false),
        onDecline: request.autoAccepted
            ? null
            : () => declineRequest(fromNative: false),
        progressStream: progress.stream,
        fileNames: fileNames,
        externalDecision: externalDecision.stream,
      );
    };

    fallbackIfNeeded = (result) async {
      if (result.inAppFallback == InAppFallback.none) return;
      if (cardShown || (decided && !accepted)) return;
      if (result.inAppFallback == InAppFallback.windowAndCard) {
        // Old behavior: bring the window to the foreground first, then pop the card.
        await NotificationWindow.bringToFront();
      }
      showCard();
    };

    if (request.autoAccepted) {
      startProgressListening();
    }

    // 1) macOS: always trigger the old behavior - first bring the main window to the foreground, then pop the in-app card.
    if (legacyCard) {
      await NotificationWindow.bringToFront();
      showCard();
    }

    // 2) native system notification (sent even when the window is in the foreground).
    String? iconPath;
    if (avatarUrl != null &&
        await presenter.shouldPresent(
          source,
          respectForeground: _respectForeground,
        )) {
      iconPath = await NotificationIconCache.instance.fetch(avatarUrl);
    }

    NativePresentResult result;
    if (request.autoAccepted) {
      result = await presentProgress(iconPath: iconPath);
    } else {
      final handle = await LivePromptService.instance.present(
        LivePromptSpec(
          subjectId: sessionId,
          source: source,
          kind: NativeNotificationKind.decision,
          title: 'nearbyIncomingTitle'.tr,
          body: summary,
          redactedTitle: 'nearbyTransfer'.tr,
          redactedBody: 'notifHiddenBody'.tr,
          subtitle: 'nearbyTransfer'.tr,
          iconPath: iconPath,
          // Clicking the body only brings the main window to the foreground (and pops the decision card), without opening the nearby transfer app.
          targetAppId: null,
          ttl: transferDecisionTtl,
          onExpired: expireRequest,
          silent: false,
          respectForeground: _respectForeground,
          actions: <NativeNotificationAction>[
            NativeNotificationAction(
              id: actionAccept,
              title: 'nearbyIncomingAccept'.tr,
            ),
            NativeNotificationAction(
              id: actionDecline,
              title: 'nearbyIncomingDecline'.tr,
              destructive: true,
            ),
          ],
        ),
      );
      result = handle.result;
      if (decided || finished) {
        // Already handled while waiting for native delivery: this native notification no longer needs to exist.
        unawaited(handle.retire());
      } else {
        decisionPrompt = handle;
        nativeActionSub = handle.actions.listen((actionId) {
          if (actionId == actionAccept) {
            acceptRequest(fromNative: true);
          } else if (actionId == actionDecline) {
            declineRequest(fromNative: true);
          }
        });
        // The user clicked the body instead of a button (the router has already brought the window to the foreground):
        // macOS re-pops the card while the request is still pending (it may have been closed);
        // on other platforms, after the system notification is removed, the decision entry moves to the in-app card.
        nativeActivationSub = handle.activations.listen((_) {
          if (legacyCard && decided) return;
          showCard(force: legacyCard);
        });
      }
    }

    // 3) fallback on other platforms: the system notification is unavailable (permission off / turned off in settings / platform unsupported / delivery failed),
    //    in which case the old behavior of popping the in-app card is kept; macOS always pops it and needs no fallback.
    if (!legacyCard) await fallbackIfNeeded(result);
  }

  /// A device pairing request. [onAccepted] is called when the user agrees (used to save the paired device).
  Future<void> handlePairing({
    required PendingPairingRequest pending,
    required void Function(PairingRequest request) onAccepted,
  }) async {
    final request = pending.request;
    final presenter = NativeNotificationPresenter.instance;
    final legacyCard = _macOSLegacyCard;
    final senderName = request.alias.isNotEmpty ? request.alias : request.host;
    final deviceName = request.deviceModel.isNotEmpty
        ? request.deviceModel
        : request.host;
    String? avatarUrl;
    if (request.avatarUrl != null && request.avatarUrl!.isNotEmpty) {
      avatarUrl = request.avatarUrl;
    } else if (request.host.isNotEmpty) {
      avatarUrl =
          'https://${request.host}:${request.port}/api/localsend/v2/avatar';
    }

    // A pairing request has no sessionId; the fingerprint serves as the subject, and a repeated request from the same device replaces the old notification.
    final subject = request.fingerprint.isNotEmpty
        ? request.fingerprint
        : '${request.host}:${request.port}';
    final externalDecision = _ReplaySubject<bool>();
    LivePromptHandle? prompt;
    StreamSubscription<String>? nativeActionSub;
    StreamSubscription<void>? nativeActivationSub;
    var decided = false;
    var cardShown = false;

    void cleanup() {
      unawaited(nativeActionSub?.cancel());
      unawaited(nativeActivationSub?.cancel());
      unawaited(prompt?.retire());
      unawaited(externalDecision.close());
    }

    void accept({required bool fromNative}) {
      if (decided) return;
      decided = true;
      pending.accept();
      onAccepted(request);
      _publishResult(
        sessionId: subject,
        eventType: 'transfer.pairing.succeeded',
        level: NotifyKitLevel.success,
        title: 'nearbyPairingSuccess'.tr,
        message: senderName,
      );
      // macOS always takes the old behavior: the pairing card collapses right after agreeing, and an in-app success hint is still shown
      // (on other platforms the NotifyKit result notification carries it, falling back in _onResultNotDelivered when not delivered).
      if (legacyCard) {
        NotificationService.instance.success(
          'nearbyTransfer'.tr,
          'nearbyPairingSuccess'.tr,
        );
      }
      if (fromNative) externalDecision.add(true);
      cleanup();
    }

    void decline({required bool fromNative}) {
      if (decided) return;
      decided = true;
      pending.decline();
      if (fromNative) externalDecision.add(false);
      cleanup();
    }

    void expire() {
      if (decided) return;
      decided = true;
      pending.decline();
      externalDecision.add(false);
      cleanup();
    }

    // In-app card: always popped on macOS; on other platforms only a fallback (or the entry when the user clicks the body of a decision notification).
    void showCard() {
      if (cardShown || decided) return;
      cardShown = true;
      _rememberCardSubject(subject);
      NotificationService.instance.showPairingRequest(
        senderName: senderName,
        deviceName: deviceName,
        senderAvatarUrl: avatarUrl,
        onAccept: () => accept(fromNative: false),
        onDecline: () => decline(fromNative: false),
        externalDecision: externalDecision.stream,
      );
    }

    // 1) macOS: always trigger the old behavior - first bring the main window to the foreground, then pop the pairing card.
    if (legacyCard) {
      await NotificationWindow.bringToFront();
      showCard();
    }

    // 2) native system notification (sent even when the window is in the foreground).
    String? iconPath;
    if (avatarUrl != null &&
        await presenter.shouldPresent(
          source,
          respectForeground: _respectForeground,
        )) {
      iconPath = await NotificationIconCache.instance.fetch(avatarUrl);
    }

    final handle = await LivePromptService.instance.present(
      LivePromptSpec(
        subjectId: 'pairing-$subject',
        source: source,
        kind: NativeNotificationKind.decision,
        title: 'nearbyPairingIncomingTitle'.tr,
        body:
            '${'nearbyPairingIncomingFrom'.trParams({'sender': senderName})} · '
            '${'nearbyPairingIncomingDesc'.trParams({'device': deviceName})}',
        redactedTitle: 'nearbyTransfer'.tr,
        redactedBody: 'notifHiddenBody'.tr,
        subtitle: 'nearbyTransfer'.tr,
        iconPath: iconPath,
        // macOS: clicking the body opens the nearby transfer app; other platforms only bring the main window to the foreground (and pop the decision card).
        targetAppId: legacyCard ? source : null,
        ttl: pairingDecisionTtl,
        onExpired: expire,
        silent: false,
        respectForeground: _respectForeground,
        actions: <NativeNotificationAction>[
          NativeNotificationAction(
            id: actionAccept,
            title: 'nearbyPairingAccept'.tr,
          ),
          NativeNotificationAction(
            id: actionDecline,
            title: 'nearbyPairingDecline'.tr,
            destructive: true,
          ),
        ],
      ),
    );

    if (decided) {
      unawaited(handle.retire());
      return;
    }
    prompt = handle;
    nativeActionSub = handle.actions.listen((actionId) {
      if (actionId == actionAccept) {
        accept(fromNative: true);
      } else if (actionId == actionDecline) {
        decline(fromNative: true);
      }
    });
    // Other platforms: the user clicked the body instead of a button, the system removes the notification, and the decision entry moves to the in-app card.
    // The macOS card is already always popped, and where a click on the body lands is handled by the router (opening the nearby transfer app).
    if (!legacyCard) {
      nativeActivationSub = handle.activations.listen((_) => showCard());
    }

    // 3) fallback on other platforms: when the system notification is unavailable the old behavior is kept, bringing the window to the front first and then popping the in-app card.
    if (legacyCard) return;
    final fallback = handle.result.inAppFallback;
    if (fallback == InAppFallback.none || decided) return;
    if (fallback == InAppFallback.windowAndCard) {
      await NotificationWindow.bringToFront();
    }
    showCard();
  }

  /// Native notification body: `From X · file name` or `From X · N files`.
  static String _summary(String sender, List<String> fileNames) {
    final from = 'nearbyIncomingFrom'.trParams({'sender': sender});
    if (fileNames.isEmpty) return from;
    final files = fileNames.length == 1
        ? _baseName(fileNames.first)
        : 'nearbyIncomingFiles'.trParams({'count': '${fileNames.length}'});
    return '$from · $files';
  }

  static String _baseName(String name) {
    final i = name.lastIndexOfAny(const ['/', '\\']);
    return i < 0 ? name : name.substring(i + 1);
  }
}

class _ReceivedInfo {
  const _ReceivedInfo(this.saveDir, this.fileNames);

  final String saveDir;
  final List<String> fileNames;
}

/// Broadcast stream with "replay the last value".
///
/// When the main window is hidden the in-app card may not have been built yet; when the card mounts later it needs the latest state immediately,
/// otherwise it would stay on a "pending" state that is no longer valid.
class _ReplaySubject<T> {
  final StreamController<T> _controller = StreamController<T>.broadcast();
  T? _last;
  bool _hasLast = false;
  bool _closed = false;

  void add(T value) {
    if (_closed) return;
    _last = value;
    _hasLast = true;
    _controller.add(value);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _controller.close();
  }

  Stream<T> get stream async* {
    if (_hasLast) yield _last as T;
    if (_closed) return;
    yield* _controller.stream;
  }
}

extension on String {
  int lastIndexOfAny(List<String> chars) {
    var best = -1;
    for (final c in chars) {
      final i = lastIndexOf(c);
      if (i > best) best = i;
    }
    return best;
  }
}
