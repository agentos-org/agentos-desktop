import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../notification/received_file_opener.dart';

/// macOS-style notification service
/// Shown from the top-right corner of the screen, sliding in from right to left
class NotificationService {
  static NotificationService? _instance;
  static NotificationService get instance => _instance ??= NotificationService._();

  NotificationService._();

  OverlayEntry? _transferOverlay;

  /// Show a success notification
  void success(String title, String message) {
    _show(
      title: title,
      message: message,
      backgroundColor: const Color(0xFF1D1D1F).withValues(alpha: 0.9),
      icon: Icons.check_circle_outline,
      iconColor: const Color(0xFF34C759),
    );
  }

  /// Show an error notification
  void error(String title, String message) {
    _show(
      title: title,
      message: message,
      backgroundColor: const Color(0xFF1D1D1F).withValues(alpha: 0.9),
      icon: Icons.error_outline,
      iconColor: const Color(0xFFFF3B30),
      duration: const Duration(seconds: 4),
    );
  }

  /// Show a warning notification
  void warning(String title, String message) {
    _show(
      title: title,
      message: message,
      backgroundColor: const Color(0xFF1D1D1F).withValues(alpha: 0.9),
      icon: Icons.warning_amber_outlined,
      iconColor: const Color(0xFFFF9500),
    );
  }

  /// Show an info notification
  void info(String title, String message) {
    _show(
      title: title,
      message: message,
      backgroundColor: const Color(0xFF1D1D1F).withValues(alpha: 0.9),
      icon: Icons.info_outline,
      iconColor: const Color(0xFF007AFF),
    );
  }

  /// Core method for showing notifications
  void _show({
    required String title,
    required String message,
    required Color backgroundColor,
    required IconData icon,
    required Color iconColor,
    Duration duration = const Duration(seconds: 2),
  }) {
    Get.snackbar(
      title,
      message,
      // Position: top-right corner
      snackPosition: SnackPosition.TOP,
      // Slide in from right to left
      snackStyle: SnackStyle.FLOATING,
      // Width limit
      maxWidth: 320,
      // Margin: top-right corner
      margin: const EdgeInsets.only(top: 16, right: 16),
      // Corner radius
      borderRadius: 12,
      // Background color
      backgroundColor: backgroundColor,
      // Text color
      colorText: Colors.white,
      // Title style
      titleText: Row(
        children: [
          Icon(icon, color: iconColor, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      // Message style
      messageText: Padding(
        padding: const EdgeInsets.only(left: 28),
        child: Text(
          message,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.8),
            fontSize: 13,
          ),
        ),
      ),
      // Duration
      duration: duration,
      // Animation duration
      animationDuration: const Duration(milliseconds: 300),
      // Shadow
      boxShadows: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.3),
          blurRadius: 20,
          offset: const Offset(0, 4),
        ),
      ],
      // Can be clicked to close
      isDismissible: true,
      dismissDirection: DismissDirection.horizontal,
      // Foreground color
      forwardAnimationCurve: Curves.easeOutCubic,
      reverseAnimationCurve: Curves.easeInCubic,
    );
  }

  /// AirDrop-style transfer request notification
  void showTransferRequest({
    required String senderName,
    required int fileCount,
    VoidCallback? onAccept,
    VoidCallback? onDecline,
    Stream<double>? progressStream,
    String? saveDir,
    String? senderAvatarUrl,
    bool autoAccepted = false,
    List<String>? fileNames,
    Stream<bool>? externalDecision,
  }) {
    dismissTransferNotification();
    final overlay = Get.key.currentState?.overlay;
    if (overlay == null) return;

    _transferOverlay = OverlayEntry(
      builder: (_) => _TransferNotificationWidget(
        senderName: senderName,
        fileCount: fileCount,
        onAccept: onAccept,
        onDecline: onDecline,
        progressStream: progressStream,
        onDismiss: dismissTransferNotification,
        saveDir: saveDir,
        avatarUrl: senderAvatarUrl,
        autoAccepted: autoAccepted,
        fileNames: fileNames,
        externalDecision: externalDecision,
      ),
    );
    overlay.insert(_transferOverlay!);
  }

  void dismissTransferNotification() {
    _transferOverlay?.remove();
    _transferOverlay = null;
  }

  OverlayEntry? _pairingOverlay;

  /// Pairing request notification (styled after the incoming file notification)
  void showPairingRequest({
    required String senderName,
    required String deviceName,
    String? senderAvatarUrl,
    VoidCallback? onAccept,
    VoidCallback? onDecline,
    Stream<bool>? externalDecision,
  }) {
    dismissPairingNotification();
    final overlay = Get.key.currentState?.overlay;
    if (overlay == null) return;

    _pairingOverlay = OverlayEntry(
      builder: (_) => _PairingNotificationWidget(
        senderName: senderName,
        deviceName: deviceName,
        avatarUrl: senderAvatarUrl,
        onAccept: onAccept,
        onDecline: onDecline,
        externalDecision: externalDecision,
        onDismiss: dismissPairingNotification,
      ),
    );
    overlay.insert(_pairingOverlay!);
  }

  void dismissPairingNotification() {
    _pairingOverlay?.remove();
    _pairingOverlay = null;
  }
}

/// Global shortcut methods
void showNotification(String title, String message, {NotificationType type = NotificationType.info}) {
  switch (type) {
    case NotificationType.success:
      NotificationService.instance.success(title, message);
      break;
    case NotificationType.error:
      NotificationService.instance.error(title, message);
      break;
    case NotificationType.warning:
      NotificationService.instance.warning(title, message);
      break;
    case NotificationType.info:
      NotificationService.instance.info(title, message);
      break;
  }
}

enum NotificationType {
  success,
  error,
  warning,
  info,
}

enum _TransferNotificationState { pending, receiving, completed, cancelled }

/// Sentinel value in the receive progress stream: this transfer was cancelled by the peer (the sender).
const double kTransferProgressCancelledByPeer = -1.0;

/// Sentinel value in the receive progress stream: this transfer was cancelled by this device (the receiving user).
const double kTransferProgressCancelledByLocal = -2.0;

class _TransferNotificationWidget extends StatefulWidget {
  final String senderName;
  final int fileCount;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;
  final Stream<double>? progressStream;
  final VoidCallback onDismiss;
  final String? saveDir;
  final String? avatarUrl;
  final bool autoAccepted;
  final List<String>? fileNames;

  /// Sync channel for when the decision is made outside the card (native notification button / request timeout):
  /// `true` = accepted (switch to receiving), `false` = declined or invalid (collapse the card).
  /// When an event is received, [onAccept] / [onDecline] are no longer triggered, to avoid a duplicate decision.
  final Stream<bool>? externalDecision;

  const _TransferNotificationWidget({
    required this.senderName,
    required this.fileCount,
    this.onAccept,
    this.onDecline,
    this.progressStream,
    required this.onDismiss,
    this.saveDir,
    this.avatarUrl,
    this.autoAccepted = false,
    this.fileNames,
    this.externalDecision,
  });

  @override
  State<_TransferNotificationWidget> createState() => _TransferNotificationWidgetState();
}

class _TransferNotificationWidgetState extends State<_TransferNotificationWidget>
    with SingleTickerProviderStateMixin {
  _TransferNotificationState _state = _TransferNotificationState.pending;
  double _progress = 0.0;
  bool _cancelledByLocal = false;
  StreamSubscription<double>? _progressSub;
  StreamSubscription<bool>? _externalDecisionSub;
  late AnimationController _slideController;
  late Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(1.0, 0.0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _slideController, curve: Curves.easeOutCubic));
    _slideController.forward();

    if (widget.autoAccepted) {
      _state = _TransferNotificationState.receiving;
      _subscribeProgress();
    }

    _externalDecisionSub = widget.externalDecision?.listen(_onExternalDecision);
  }

  /// The decision has already been made outside the card: only sync the UI, and no longer call back onAccept / onDecline.
  void _onExternalDecision(bool accepted) {
    if (!mounted) return;
    if (_state != _TransferNotificationState.pending) return;
    if (accepted) {
      setState(() => _state = _TransferNotificationState.receiving);
      _subscribeProgress();
    } else {
      _dismiss();
    }
  }

  void _subscribeProgress() {
    _progressSub = widget.progressStream?.listen(
      (p) {
        if (!mounted) return;
        if (p < 0) {
          _onTransferCancelled(
            byLocal: p == kTransferProgressCancelledByLocal,
          );
          return;
        }
        setState(() => _progress = p);
        if (p >= 1.0) {
          _onTransferCompleted();
        }
      },
      onDone: () {
        if (!mounted) return;
        if (_state != _TransferNotificationState.completed &&
            _state != _TransferNotificationState.cancelled) {
          setState(() {
            _state = _TransferNotificationState.completed;
            _progress = 1.0;
          });
          _startAutoDismissTimer();
        }
      },
    );
  }

  @override
  void dispose() {
    _progressSub?.cancel();
    _externalDecisionSub?.cancel();
    _slideController.dispose();
    super.dispose();
  }

  void _accept() {
    widget.onAccept?.call();
    setState(() => _state = _TransferNotificationState.receiving);
    _subscribeProgress();
  }

  void _onTransferCompleted() {
    if (!mounted) return;
    setState(() => _state = _TransferNotificationState.completed);
    _startAutoDismissTimer();
  }

  void _onTransferCancelled({required bool byLocal}) {
    if (!mounted) return;
    setState(() {
      _cancelledByLocal = byLocal;
      _state = _TransferNotificationState.cancelled;
    });
    _startAutoDismissTimer();
  }

  void _startAutoDismissTimer() {
    Future.delayed(const Duration(seconds: 5), () {
      if (mounted) _dismiss();
    });
  }

  void _openReceivedFile() async {
    final saveDir = widget.saveDir;
    if (saveDir == null) return;
    await ReceivedFileOpener.reveal(saveDir, widget.fileNames);
  }

  void _decline() {
    widget.onDecline?.call();
    _dismiss();
  }

  void _dismiss() {
    _slideController.reverse().then((_) => widget.onDismiss());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark
        ? const Color(0xFF1D1D1F).withValues(alpha: 0.95)
        : Colors.white.withValues(alpha: 0.97);
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.12);
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark
        ? Colors.white.withValues(alpha: 0.7)
        : const Color(0xFF1D1D1F).withValues(alpha: 0.6);
    final tertiaryColor = isDark
        ? Colors.white.withValues(alpha: 0.5)
        : const Color(0xFF1D1D1F).withValues(alpha: 0.45);
    final closeColor = isDark
        ? Colors.white.withValues(alpha: 0.4)
        : const Color(0xFF1D1D1F).withValues(alpha: 0.3);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.15)
        : const Color(0xFF1D1D1F).withValues(alpha: 0.12);
    final secondaryTextColor = isDark
        ? Colors.white.withValues(alpha: 0.85)
        : const Color(0xFF1D1D1F).withValues(alpha: 0.75);
    final progressBgColor = isDark
        ? Colors.white.withValues(alpha: 0.1)
        : const Color(0xFF007AFF).withValues(alpha: 0.12);
    final statusTextColor = isDark
        ? Colors.white.withValues(alpha: 0.6)
        : const Color(0xFF1D1D1F).withValues(alpha: 0.5);
    final folderIconColor = isDark
        ? Colors.white.withValues(alpha: 0.8)
        : const Color(0xFF1D1D1F).withValues(alpha: 0.65);
    final avatarBgColor = isDark
        ? const Color(0xFF007AFF).withValues(alpha: 0.1)
        : const Color(0xFF007AFF).withValues(alpha: 0.08);
    final avatarBorderColor = isDark
        ? const Color(0xFF007AFF).withValues(alpha: 0.2)
        : const Color(0xFF007AFF).withValues(alpha: 0.15);

    return Positioned(
      top: 16,
      right: 16,
      child: SlideTransition(
        position: _slideAnimation,
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: 320,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(color: shadowColor, blurRadius: 24, offset: const Offset(0, 8)),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 0),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: avatarBgColor,
                          border: Border.all(color: avatarBorderColor, width: 1.5),
                        ),
                        child: widget.avatarUrl != null && widget.avatarUrl!.isNotEmpty
                            ? ClipOval(
                                child: _PeerAvatarWidget(
                                  url: widget.avatarUrl!,
                                  size: 36,
                                  fallback: const Icon(Icons.computer, size: 16, color: Color(0xFF007AFF)),
                                ),
                              )
                            : const Icon(Icons.computer, color: Color(0xFF007AFF), size: 16),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.autoAccepted ? 'nearbyAutoReceiveTitle'.tr : 'nearbyIncomingTitle'.tr,
                              style: TextStyle(color: titleColor, fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'nearbyIncomingFrom'.trParams({'sender': widget.senderName}),
                              style: TextStyle(color: subtitleColor, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      InkWell(
                        onTap: _dismiss,
                        borderRadius: BorderRadius.circular(10),
                        child: Icon(Icons.close, size: 18, color: closeColor),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(64, 2, 16, 0),
                  child: Text(
                    'nearbyIncomingFiles'.trParams({'count': widget.fileCount.toString()}),
                    style: TextStyle(color: tertiaryColor, fontSize: 12),
                  ),
                ),
                if (_state == _TransferNotificationState.pending) ...[
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: _decline,
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              decoration: BoxDecoration(
                                border: Border.all(color: borderColor),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                'nearbyIncomingDecline'.tr,
                                style: TextStyle(color: secondaryTextColor, fontSize: 12, fontWeight: FontWeight.w400),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: InkWell(
                            onTap: _accept,
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFF007AFF),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                'nearbyIncomingAccept'.tr,
                                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_state == _TransferNotificationState.receiving) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: Row(
                      children: [
                        Text('nearbyReceiving'.tr, style: TextStyle(color: statusTextColor, fontSize: 12)),
                        const Spacer(),
                        Text('${(_progress * 100).toInt()}%', style: TextStyle(color: statusTextColor, fontSize: 12)),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: _progress,
                        minHeight: 4,
                        backgroundColor: progressBgColor,
                        valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF007AFF)),
                      ),
                    ),
                  ),
                ],
                if (_state == _TransferNotificationState.completed) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle, color: Color(0xFF34C759), size: 18),
                        const SizedBox(width: 8),
                        Text(
                          'nearbyReceiveComplete'.tr,
                          style: const TextStyle(color: Color(0xFF34C759), fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                  if (widget.saveDir != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: InkWell(
                        onTap: _openReceivedFile,
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          decoration: BoxDecoration(
                            border: Border.all(color: borderColor),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          alignment: Alignment.center,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.folder_open, size: 14, color: folderIconColor),
                              const SizedBox(width: 6),
                              Text(
                                'nearbyOpenSaveDir'.tr,
                                style: TextStyle(color: folderIconColor, fontSize: 12, fontWeight: FontWeight.w400),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
                if (_state == _TransferNotificationState.cancelled) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: Row(
                      children: [
                        const Icon(Icons.cancel_outlined, color: Color(0xFFFF9500), size: 18),
                        const SizedBox(width: 8),
                        Text(
                          _cancelledByLocal
                              ? 'nearbyReceiveCancelledByUser'.tr
                              : 'nearbyReceiveCancelledBySender'.tr,
                          style: const TextStyle(color: Color(0xFFFF9500), fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Load the P2P avatar through a custom HttpClient (supports self-signed certificates)
class _PeerAvatarWidget extends StatefulWidget {
  final String url;
  final double size;
  final Widget fallback;

  const _PeerAvatarWidget({
    required this.url,
    required this.size,
    required this.fallback,
  });

  @override
  State<_PeerAvatarWidget> createState() => _PeerAvatarWidgetState();
}

class _PeerAvatarWidgetState extends State<_PeerAvatarWidget> {
  Uint8List? _imageBytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final client = HttpClient();
      client.badCertificateCallback = (_, __, ___) => true;
      client.connectionTimeout = const Duration(seconds: 5);
      try {
        final request = await client.getUrl(Uri.parse(widget.url));
        final response = await request.close();
        if (response.statusCode != 200) {
          if (mounted) setState(() => _failed = true);
          return;
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          bytes.addAll(chunk);
        }
        if (bytes.isEmpty) {
          if (mounted) setState(() => _failed = true);
          return;
        }
        if (mounted) setState(() => _imageBytes = Uint8List.fromList(bytes));
      } finally {
        client.close();
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failed || _imageBytes == null) return widget.fallback;
    return Image.memory(
      _imageBytes!,
      width: widget.size,
      height: widget.size,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => widget.fallback,
    );
  }
}

/// Pairing request notification component (styled after _TransferNotificationWidget)
class _PairingNotificationWidget extends StatefulWidget {
  final String senderName;
  final String deviceName;
  final String? avatarUrl;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;
  final VoidCallback onDismiss;

  /// Collapse the card when the decision is made outside the card (native notification button / request timeout);
  /// when an event is received, [onAccept] / [onDecline] are no longer triggered.
  final Stream<bool>? externalDecision;

  const _PairingNotificationWidget({
    required this.senderName,
    required this.deviceName,
    this.avatarUrl,
    this.onAccept,
    this.onDecline,
    required this.onDismiss,
    this.externalDecision,
  });

  @override
  State<_PairingNotificationWidget> createState() =>
      _PairingNotificationWidgetState();
}

class _PairingNotificationWidgetState extends State<_PairingNotificationWidget>
    with SingleTickerProviderStateMixin {
  StreamSubscription<bool>? _externalDecisionSub;
  late AnimationController _slideController;
  late Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(1.0, 0.0),
      end: Offset.zero,
    ).animate(
        CurvedAnimation(parent: _slideController, curve: Curves.easeOutCubic));
    _slideController.forward();

    // The decision has already been made elsewhere (native notification button / timeout): collapse the card directly
    _externalDecisionSub = widget.externalDecision?.listen((_) {
      if (mounted) _dismiss();
    });

    // Disappears automatically after 30 seconds
    Future.delayed(const Duration(seconds: 30), () {
      if (mounted) _dismiss();
    });
  }

  @override
  void dispose() {
    _externalDecisionSub?.cancel();
    _slideController.dispose();
    super.dispose();
  }

  void _accept() {
    widget.onAccept?.call();
    _dismiss();
  }

  void _decline() {
    widget.onDecline?.call();
    _dismiss();
  }

  void _dismiss() {
    _slideController.reverse().then((_) => widget.onDismiss());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark
        ? const Color(0xFF1D1D1F).withValues(alpha: 0.95)
        : Colors.white.withValues(alpha: 0.97);
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.12);
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark
        ? Colors.white.withValues(alpha: 0.7)
        : const Color(0xFF1D1D1F).withValues(alpha: 0.6);
    final closeColor = isDark
        ? Colors.white.withValues(alpha: 0.4)
        : const Color(0xFF1D1D1F).withValues(alpha: 0.3);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.15)
        : const Color(0xFF1D1D1F).withValues(alpha: 0.12);
    final secondaryTextColor = isDark
        ? Colors.white.withValues(alpha: 0.85)
        : const Color(0xFF1D1D1F).withValues(alpha: 0.75);
    final avatarBgColor = isDark
        ? const Color(0xFF007AFF).withValues(alpha: 0.1)
        : const Color(0xFF007AFF).withValues(alpha: 0.08);
    final avatarBorderColor = isDark
        ? const Color(0xFF007AFF).withValues(alpha: 0.2)
        : const Color(0xFF007AFF).withValues(alpha: 0.15);

    return Positioned(
      top: 16,
      right: 16,
      child: SlideTransition(
        position: _slideAnimation,
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: 320,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                    color: shadowColor,
                    blurRadius: 24,
                    offset: const Offset(0, 8)),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 0),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: avatarBgColor,
                          border:
                              Border.all(color: avatarBorderColor, width: 1.5),
                        ),
                        child: widget.avatarUrl != null &&
                                widget.avatarUrl!.isNotEmpty
                            ? ClipOval(
                                child: _PeerAvatarWidget(
                                  url: widget.avatarUrl!,
                                  size: 36,
                                  fallback: const Icon(Icons.link,
                                      size: 16, color: Color(0xFF007AFF)),
                                ),
                              )
                            : const Icon(Icons.link,
                                color: Color(0xFF007AFF), size: 16),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'nearbyPairingIncomingTitle'.tr,
                              style: TextStyle(
                                  color: titleColor,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'nearbyPairingIncomingFrom'
                                  .trParams({'sender': widget.senderName}),
                              style:
                                  TextStyle(color: subtitleColor, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      InkWell(
                        onTap: _decline,
                        borderRadius: BorderRadius.circular(10),
                        child: Icon(Icons.close, size: 18, color: closeColor),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(64, 2, 16, 0),
                  child: Text(
                    'nearbyPairingIncomingDesc'
                        .trParams({'device': widget.deviceName}),
                    style: TextStyle(
                        color: subtitleColor.withValues(alpha: 0.7),
                        fontSize: 12),
                  ),
                ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: _decline,
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            decoration: BoxDecoration(
                              border: Border.all(color: borderColor),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              'nearbyPairingDecline'.tr,
                              style: TextStyle(
                                  color: secondaryTextColor,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w400),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: InkWell(
                          onTap: _accept,
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFF007AFF),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              'nearbyPairingAccept'.tr,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

