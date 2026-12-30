import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:agentos_api/agentos_api.dart' show TransferDirection;

import '../nearby_transfer_controller.dart';
import '../nearby_transfer_models.dart';
import '../nearby_transfer_utils.dart';
import 'nearby_history_page.dart';

/// Receive page: shows the list of active receive sessions and their progress, and a placeholder when idle
class NearbyReceivePage extends StatelessWidget {
  const NearbyReceivePage({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final controller = Get.find<NearbyTransferController>();
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;

    return Obx(() {
      if (controller.receiveShowHistory.value) {
        return NearbyHistoryPage(
          direction: TransferDirection.receive,
          onBack: () => controller.receiveShowHistory.value = false,
        );
      }

      final sessions = controller.activeReceiveSessions;

      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top title bar
            Row(
              children: [
                Icon(Icons.download_rounded, size: 24, color: titleColor),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'nearbyNavReceive'.tr,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                  ),
                ),
                if (sessions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF007AFF).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${sessions.where((s) => !s.isTerminal).length}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF007AFF),
                        ),
                      ),
                    ),
                  ),
                IconButton(
                  icon: Icon(Icons.history, size: 22, color: subtitleColor),
                  tooltip: 'nearbyHistory'.tr,
                  onPressed: () =>
                      controller.receiveShowHistory.value = true,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
              ],
            ),
            const SizedBox(height: 20),
            // Content area
            Expanded(
              child: sessions.isEmpty
                  ? _buildEmptyState(subtitleColor)
                  : _buildSessionList(sessions, controller, isDark),
            ),
          ],
        ),
      );
    });
  }

  /// Empty state placeholder
  Widget _buildEmptyState(Color subtitleColor) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.download_rounded,
            size: 64,
            color: subtitleColor.withValues(alpha: 0.2),
          ),
          const SizedBox(height: 16),
          Text(
            'nearbyReceivePlaceholder'.tr,
            style: TextStyle(
              fontSize: 15,
              color: subtitleColor.withValues(alpha: 0.6),
            ),
          ),
        ],
      ),
    );
  }

  /// Session list
  Widget _buildSessionList(
    List<ActiveReceiveSession> sessions,
    NearbyTransferController controller,
    bool isDark,
  ) {
    return ListView.separated(
      itemCount: sessions.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final session = sessions[index];
        return _ReceiveSessionCard(
          session: session,
          isDark: isDark,
          onDismiss: () => controller.dismissReceiveSession(session.sessionId),
          onCancel: () => controller.cancelReceiveSession(session.sessionId),
          onOpenFolder: () =>
              controller.openReceiveSessionDir(session.sessionId),
          onRevealFile: controller.revealInExplorer,
        );
      },
    );
  }
}

/// Card of a single receive session
class _ReceiveSessionCard extends StatefulWidget {
  final ActiveReceiveSession session;
  final bool isDark;
  final VoidCallback onDismiss;
  final VoidCallback onCancel;
  final VoidCallback onOpenFolder;
  final Future<void> Function(String path) onRevealFile;

  const _ReceiveSessionCard({
    required this.session,
    required this.isDark,
    required this.onDismiss,
    required this.onCancel,
    required this.onOpenFolder,
    required this.onRevealFile,
  });

  @override
  State<_ReceiveSessionCard> createState() => _ReceiveSessionCardState();
}

class _ReceiveSessionCardState extends State<_ReceiveSessionCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final isDark = widget.isDark;

    final cardBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final borderColor =
        isDark ? Colors.white.withValues(alpha: 0.08) : Colors.grey.shade200;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final tertiaryColor = isDark
        ? Colors.white.withValues(alpha: 0.45)
        : Colors.grey.shade500;

    final statusColor = _statusColor(s.state);
    final progressPercent = (s.progress * 100).round();

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.3)
                : Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header: sender information + status
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 0),
            child: Row(
              children: [
                // Sender avatar
                _buildSenderAvatar(s, isDark),
                const SizedBox(width: 12),
                // Sender information
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.senderAlias,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: titleColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${s.files.length} ${'nearbyReceiveFileCount'.trParams({
                              'count': '${s.files.length}'
                            }).replaceFirst('${s.files.length} ', '')} · ${formatFileSize(s.totalSize)}',
                        style: TextStyle(fontSize: 12, color: subtitleColor),
                      ),
                    ],
                  ),
                ),
                // Status label
                _buildStatusBadge(s.state, statusColor),
                if (s.state == ReceiveSessionState.receiving)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: IconButton(
                      icon: Icon(Icons.cancel_outlined, size: 16, color: const Color(0xFFFF3B30)),
                      onPressed: widget.onCancel,
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints(minWidth: 28, minHeight: 28),
                      tooltip: 'nearbyReceiveCancelTransfer'.tr,
                    ),
                  ),
                if (s.isTerminal)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: IconButton(
                      icon: Icon(Icons.close, size: 16, color: tertiaryColor),
                      onPressed: widget.onDismiss,
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints(minWidth: 28, minHeight: 28),
                      tooltip: 'nearbyReceiveDismiss'.tr,
                    ),
                  ),
              ],
            ),
          ),

          // Overall progress bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: s.progress.clamp(0.0, 1.0),
                          minHeight: 6,
                          backgroundColor: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : const Color(0xFF007AFF)
                                  .withValues(alpha: 0.1),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            s.isTerminal && s.state != ReceiveSessionState.completed
                                ? statusColor
                                : const Color(0xFF007AFF),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '$progressPercent%',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: s.isTerminal ? statusColor : const Color(0xFF007AFF),
                      ),
                    ),
                  ],
                ),
                if (!s.isTerminal)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        Text(
                          '${s.completedFileCount}/${s.files.length}',
                          style: TextStyle(fontSize: 11, color: tertiaryColor),
                        ),
                        const Spacer(),
                        Text(
                          _elapsedText(s.startTime),
                          style: TextStyle(fontSize: 11, color: tertiaryColor),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

          // File list expand/collapse
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    Icon(
                      _expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 18,
                      color: subtitleColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _expanded
                          ? 'nearbyReceiveCollapseFiles'.tr
                          : 'nearbyReceiveExpandFiles'.trParams({'count': '${s.files.length}'}),
                      style: TextStyle(fontSize: 12, color: subtitleColor),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // File list (shown when expanded)
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Column(
                children: s.files.map((f) {
                  return _buildFileRow(f, s, isDark, subtitleColor, tertiaryColor);
                }).toList(),
              ),
            ),

          // Bottom action buttons (shown when the transfer completes)
          if (s.state == ReceiveSessionState.completed)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  const Spacer(),
                  buildSmallButton(
                    label: 'nearbyReceiveOpenFolder'.tr,
                    icon: Icons.folder_open_rounded,
                    color: const Color(0xFF007AFF),
                    onTap: widget.onOpenFolder,
                  ),
                ],
              ),
            )
          else
            const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _buildSenderAvatar(ActiveReceiveSession s, bool isDark) {
    final size = 40.0;
    final hasAvatar = s.senderAvatarUrl != null && s.senderAvatarUrl!.isNotEmpty;
    final defaultIcon = Icon(
      Icons.person_rounded,
      size: size * 0.5,
      color: isDark ? Colors.white70 : const Color(0xFF007AFF),
    );

    // Status indicator
    final indicatorColor = _statusColor(s.state);
    final showIndicator = !s.isTerminal;

    return Stack(
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isDark
                ? Colors.white.withValues(alpha: 0.1)
                : const Color(0xFF007AFF).withValues(alpha: 0.08),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.15)
                  : const Color(0xFF007AFF).withValues(alpha: 0.2),
              width: 1.5,
            ),
          ),
          child: hasAvatar
              ? ClipOval(
                  child: PeerAvatarImage(
                    peerAvatarUrl: s.senderAvatarUrl!,
                    size: size,
                    fallback: defaultIcon,
                  ),
                )
              : defaultIcon,
        ),
        if (showIndicator)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: indicatorColor,
                border: Border.all(
                  color: isDark ? const Color(0xFF2C2C2E) : Colors.white,
                  width: 2,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildStatusBadge(ReceiveSessionState state, Color color) {
    String text;
    switch (state) {
      case ReceiveSessionState.receiving:
        text = 'nearbyReceiveStatusReceiving'.tr;
        break;
      case ReceiveSessionState.completed:
        text = 'nearbyReceiveStatusCompleted'.tr;
        break;
      case ReceiveSessionState.failed:
        text = 'nearbyReceiveStatusFailed'.tr;
        break;
      case ReceiveSessionState.cancelled:
        text = 'nearbyReceiveStatusCancelled'.tr;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _buildFileRow(
    ReceiveFileEntry file,
    ActiveReceiveSession session,
    bool isDark,
    Color subtitleColor,
    Color tertiaryColor,
  ) {
    final fileP = session.fileProgress[file.fileId] ?? 0.0;
    final fileS = session.fileStates[file.fileId] ?? ReceiveFileState.pending;
    final filePercent = (fileP * 100).round();

    final fileStateColor = switch (fileS) {
      ReceiveFileState.pending => tertiaryColor,
      ReceiveFileState.transferring => const Color(0xFF007AFF),
      ReceiveFileState.completed => const Color(0xFF34C759),
      ReceiveFileState.failed => const Color(0xFFFF3B30),
    };

    final fileStateIcon = switch (fileS) {
      ReceiveFileState.pending => Icons.hourglass_empty_rounded,
      ReceiveFileState.transferring => Icons.downloading_rounded,
      ReceiveFileState.completed => Icons.check_circle_rounded,
      ReceiveFileState.failed => Icons.error_rounded,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(fileIcon(file.fileName), size: 18, color: subtitleColor),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.fileName,
                  style: TextStyle(fontSize: 12, color: isDark ? Colors.white : const Color(0xFF1D1D1F)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: fileP.clamp(0.0, 1.0),
                          minHeight: 3,
                          backgroundColor: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : Colors.grey.shade200,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(fileStateColor),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      formatFileSize(file.size),
                      style: TextStyle(fontSize: 10, color: tertiaryColor),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          if (fileS == ReceiveFileState.transferring)
            Text(
              '$filePercent%',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: fileStateColor,
              ),
            )
          else
            Icon(fileStateIcon, size: 16, color: fileStateColor),
        ],
      ),
    );
  }

  Color _statusColor(ReceiveSessionState state) {
    return switch (state) {
      ReceiveSessionState.receiving => const Color(0xFF007AFF),
      ReceiveSessionState.completed => const Color(0xFF34C759),
      ReceiveSessionState.failed => const Color(0xFFFF3B30),
      ReceiveSessionState.cancelled => const Color(0xFFFF9500),
    };
  }

  String _elapsedText(DateTime startTime) {
    final elapsed = DateTime.now().difference(startTime);
    if (elapsed.inSeconds < 60) return '${elapsed.inSeconds}s';
    if (elapsed.inMinutes < 60) return '${elapsed.inMinutes}m ${elapsed.inSeconds % 60}s';
    return '${elapsed.inHours}h ${elapsed.inMinutes % 60}m';
  }
}
