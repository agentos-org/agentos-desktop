import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:agentos_api/agentos_api.dart' show TransferHistoryRecord, TransferDirection;

import '../nearby_transfer_controller.dart';
import '../nearby_transfer_utils.dart';

/// Transfer history page, filterable by direction
class NearbyHistoryPage extends StatelessWidget {
  final TransferDirection? direction;
  final VoidCallback? onBack;

  const NearbyHistoryPage({super.key, this.direction, this.onBack});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final controller = Get.find<NearbyTransferController>();
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final accentColor = isDark ? Colors.blueAccent : Colors.blue;

    final String titleKey;
    final IconData titleIcon;
    if (direction == TransferDirection.send) {
      titleKey = 'nearbyHistorySend';
      titleIcon = Icons.upload;
    } else if (direction == TransferDirection.receive) {
      titleKey = 'nearbyHistoryReceive';
      titleIcon = Icons.download;
    } else {
      titleKey = 'nearbyHistory';
      titleIcon = Icons.history;
    }

    return Obx(() {
      // Read historyVersion to trigger a UI rebuild after the history is cleared
      controller.historyVersion.value;

      var history = controller.getTransferHistory();
      if (direction != null) {
        history = history.where((r) => r.direction == direction).toList();
      }

      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (onBack != null) ...[
                  IconButton(
                    icon: Icon(Icons.arrow_back_ios_new, size: 18, color: accentColor),
                    onPressed: onBack,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  ),
                  const SizedBox(width: 4),
                ] else ...[
                  Icon(titleIcon, size: 24, color: titleColor),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    titleKey.tr,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                  ),
                ),
                if (history.isNotEmpty)
                  TextButton.icon(
                    icon: Icon(Icons.delete_sweep, size: 18, color: subtitleColor),
                    label: Text(
                      'nearbyHistoryClearAll'.tr,
                      style: TextStyle(fontSize: 13, color: subtitleColor),
                    ),
                    onPressed: () => _confirmClearAllHistory(context, isDark, controller),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: history.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.history, size: 48, color: subtitleColor.withValues(alpha: 0.5)),
                          const SizedBox(height: 12),
                          Text(
                            'nearbyHistoryEmpty'.tr,
                            style: TextStyle(fontSize: 15, color: subtitleColor),
                          ),
                        ],
                      ),
                    )
                  : Container(
                      decoration: panelDecoration(isDark),
                      child: ListView.separated(
                        itemCount: history.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          color: isDark ? Colors.white12 : Colors.grey.shade200,
                        ),
                        itemBuilder: (context, index) {
                          final record = history[index];
                          return _buildHistoryItem(
                              record, isDark, titleColor, subtitleColor, accentColor, controller);
                        },
                      ),
                    ),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildHistoryItem(
    TransferHistoryRecord record,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
    NearbyTransferController controller,
  ) {
    final isSend = record.direction == TransferDirection.send;
    final dirIcon = isSend ? Icons.upload : Icons.download;
    final dirColor = isSend ? Colors.orange : Colors.green;
    final dirLabel = isSend ? 'nearbyHistoryTo'.tr : 'nearbyHistoryFrom'.tr;
    final timeStr = formatHistoryTime(record.timestamp);
    final hasOpenPath = _resolveHistoryOpenPath(record) != null;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: dirColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(dirIcon, color: dirColor, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$dirLabel ${record.peerName}',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: titleColor,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  '${'nearbyHistoryFileCount'.trParams({'count': '${record.files.length}'})} · $timeStr',
                  style: TextStyle(fontSize: 12, color: subtitleColor),
                ),
                if (record.files.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  ...record.files.take(3).map((f) => Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Row(
                          children: [
                            Icon(fileIcon(f.fileName),
                                size: 14, color: subtitleColor),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                f.fileName,
                                style: TextStyle(
                                    fontSize: 12, color: subtitleColor),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      )),
                  if (record.files.length > 3)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '... +${record.files.length - 3}',
                        style: TextStyle(
                            fontSize: 11, color: subtitleColor),
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              if (hasOpenPath) ...[
                buildSmallButton(
                  label: 'nearbyHistoryOpen'.tr,
                  icon: Icons.folder_open,
                  color: accentColor,
                  onTap: () => controller.revealInExplorer(_resolveHistoryOpenPath(record)!),
                ),
                const SizedBox(height: 6),
              ],
              Text(
                formatFileSize(record.totalSize),
                style: TextStyle(fontSize: 12, color: subtitleColor),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String? _resolveHistoryOpenPath(TransferHistoryRecord record) {
    if (record.files.length == 1) {
      final fp = record.files.first.filePath;
      if (fp != null && fp.isNotEmpty) return fp;
    }
    final sd = record.savedDir;
    if (sd != null && sd.isNotEmpty) return sd;
    return null;
  }

  void _confirmClearAllHistory(BuildContext context, bool isDark, NearbyTransferController controller) {
    final confirmText = direction == TransferDirection.send
        ? 'nearbyHistoryClearSendConfirm'.tr
        : direction == TransferDirection.receive
            ? 'nearbyHistoryClearReceiveConfirm'.tr
            : 'nearbyHistoryClearConfirm'.tr;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('nearbyHistoryClearAll'.tr),
        content: Text(confirmText),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('nearbySaveDirCancel'.tr),
          ),
          TextButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              if (direction != null) {
                await controller.clearTransferHistoryByDirection(direction!);
              } else {
                await controller.clearTransferHistory();
              }
            },
            child: Text(
              'nearbyHistoryClearAll'.tr,
              style: TextStyle(color: Colors.red.shade400),
            ),
          ),
        ],
      ),
    );
  }
}
