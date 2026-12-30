import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:agentos_api/agentos_api.dart' show FileTransferState, TransferDirection;
import 'package:path/path.dart' as p;

import '../../../services/system/nearby_send_service.dart';
import '../../../services/system/notification_service.dart';
import '../nearby_transfer_controller.dart';
import '../nearby_transfer_models.dart';
import '../nearby_transfer_utils.dart';
import 'nearby_history_page.dart';

/// Send page: choose files first -> then choose devices -> click send (supports multi-device sequential transfer)
class NearbySendPage extends StatelessWidget {
  const NearbySendPage({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final controller = Get.find<NearbyTransferController>();
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final accentColor = isDark ? const Color(0xFF6CB4EE) : const Color(0xFF007AFF);

    return Obx(() {
      if (!controller.enabled.value) {
        return _buildDisabledView(isDark, titleColor, subtitleColor);
      }

      if (controller.sendShowHistory.value) {
        return NearbyHistoryPage(
          direction: TransferDirection.send,
          onBack: () => controller.sendShowHistory.value = false,
        );
      }

      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Page title
            Row(
              children: [
                Icon(Icons.upload_rounded, size: 24, color: titleColor),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'nearbyNavSend'.tr,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.history, size: 22, color: subtitleColor),
                  tooltip: 'nearbyHistory'.tr,
                  onPressed: () => controller.sendShowHistory.value = true,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
              ],
            ),
            const SizedBox(height: 20),
            // Send progress panel (shown when sending completes)
            if (controller.hasSendResults) ...[
              _buildSendResultsBanner(controller, isDark, titleColor, subtitleColor, accentColor),
              const SizedBox(height: 16),
            ],
            // Split top and bottom: file area + device area
            Expanded(
              child: Column(
                children: [
                  // File container
                  Expanded(
                    flex: 4,
                    child: _buildFileSection(controller, isDark, titleColor, subtitleColor, accentColor),
                  ),
                  const SizedBox(height: 16),
                  // Device selection area
                  Expanded(
                    flex: 6,
                    child: _buildDeviceSection(context, controller, isDark, titleColor, subtitleColor, accentColor),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            // Bottom: send button / send progress
            _buildBottomBar(controller, isDark, titleColor, subtitleColor, accentColor),
          ],
        ),
      );
    });
  }

  // ===========================================================
  // Disabled view
  // ===========================================================

  Widget _buildDisabledView(bool isDark, Color titleColor, Color subtitleColor) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.upload_rounded, size: 24, color: titleColor),
              const SizedBox(width: 10),
              Text(
                'nearbyNavSend'.tr,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: titleColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 48),
          Center(
            child: Column(
              children: [
                Icon(
                  Icons.wifi_tethering_off,
                  size: 64,
                  color: subtitleColor.withValues(alpha: 0.3),
                ),
                const SizedBox(height: 16),
                Text(
                  'nearbyTransferDisabled'.tr,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w500,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'nearbyTransferToggleDesc'.tr,
                  style: TextStyle(fontSize: 14, color: subtitleColor),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Text(
                  'nearbyEnableHint'.tr,
                  style: TextStyle(
                    fontSize: 13,
                    color: subtitleColor.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================
  // File area
  // ===========================================================

  Widget _buildFileSection(
    NearbyTransferController controller,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
  ) {
    return Obx(() {
      return DropTarget(
        enable: !controller.isSending.value,
        onDragEntered: (_) {
          controller.isFileSectionDragHovered.value = true;
        },
        onDragExited: (_) {
          controller.isFileSectionDragHovered.value = false;
        },
        child: Container(
          width: double.infinity,
          decoration: panelDecoration(isDark).copyWith(
            border: controller.isFileSectionDragHovered.value
                ? Border.all(color: accentColor, width: 2)
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // File area title bar
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    Icon(Icons.folder_open, size: 18, color: accentColor),
                    const SizedBox(width: 6),
                    Text(
                      'nearbySendFiles'.tr,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: titleColor,
                      ),
                    ),
                    if (controller.pendingFiles.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Builder(builder: (_) {
                        final fileCount = controller.pendingFiles.where((f) => !f.isDirectory).length;
                        final folderCount = controller.pendingFiles.where((f) => f.isDirectory).length;
                        final parts = <String>[];
                        if (fileCount > 0) parts.add('nearbyFileCount'.trParams({'count': '$fileCount'}));
                        if (folderCount > 0) parts.add('nearbyFolderCount'.trParams({'count': '$folderCount'}));
                        return Text(
                          parts.join(', '),
                          style: TextStyle(fontSize: 12, color: subtitleColor),
                        );
                      }),
                      const SizedBox(width: 6),
                      Text(
                        formatFileSize(
                          controller.pendingFiles.fold<int>(0, (sum, f) => sum + f.size),
                        ),
                        style: TextStyle(
                          fontSize: 12,
                          color: subtitleColor.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (!controller.isSending.value) ...[
                      buildSmallButton(
                        label: 'nearbyAddFiles'.tr,
                        icon: Icons.note_add_outlined,
                        color: accentColor,
                        onTap: controller.pickFiles,
                      ),
                      const SizedBox(width: 8),
                      buildSmallButton(
                        label: 'nearbyAddFolder'.tr,
                        icon: Icons.create_new_folder_outlined,
                        color: accentColor,
                        onTap: controller.pickFolder,
                      ),
                      if (controller.pendingFiles.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        buildSmallButton(
                          label: 'nearbyClearFiles'.tr,
                          icon: Icons.delete_outline,
                          color: subtitleColor,
                          onTap: controller.clearFiles,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              Divider(height: 1, color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.grey.shade200),
              // File list or empty-state drop zone
              Expanded(
                child: controller.pendingFiles.isEmpty
                    ? _buildEmptyDropZone(controller, isDark, subtitleColor, accentColor)
                    : _buildFileList(controller, isDark, titleColor, subtitleColor, accentColor),
              ),
            ],
          ),
        ),
      );
    });
  }

  Widget _buildEmptyDropZone(
    NearbyTransferController controller,
    bool isDark,
    Color subtitleColor,
    Color accentColor,
  ) {
    return Obx(() {
      final hovered = controller.isFileSectionDragHovered.value;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: (hovered ? accentColor : subtitleColor).withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.cloud_upload_outlined,
                size: 24,
                color: hovered ? accentColor : subtitleColor.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'nearbyDropFilesHint'.tr,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: hovered ? accentColor : subtitleColor,
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildFileList(
    NearbyTransferController controller,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
  ) {
    return Obx(() {
      // Read activeSession explicitly so Obx tracks its changes, to refresh the independent progress of each file
      controller.activeSession.value;
      return Scrollbar(
        controller: controller.fileListScrollController,
        thumbVisibility: true,
        child: ListView.builder(
          controller: controller.fileListScrollController,
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: controller.pendingFiles.length,
          itemBuilder: (context, index) {
            final file = controller.pendingFiles[index];
            return _buildFileEntry(controller, file, index, isDark, titleColor, subtitleColor, accentColor);
          },
        ),
      );
    });
  }

  Widget _buildFileEntry(
    NearbyTransferController controller,
    PendingFile file,
    int index,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
  ) {
    final info = controller.getFileTransferInfo(file);
    final fileState = info.state;
    final fileProgress = info.progress;
    final isCompleted = fileState == FileTransferState.completed;
    final isFailed = fileState == FileTransferState.failed;
    final isTransferring = fileState == FileTransferState.transferring;
    final filePercent = (fileProgress * 100).toInt();

    Widget trailing;
    if (isCompleted) {
      trailing = const Icon(Icons.check_circle, size: 18, color: Color(0xFF34C759));
    } else if (isFailed) {
      trailing = const Icon(Icons.error, size: 18, color: Color(0xFFFF3B30));
    } else if (controller.isSending.value && isTransferring) {
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              value: fileProgress,
              strokeWidth: 2,
              color: accentColor,
              backgroundColor: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.grey.shade300,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$filePercent%',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: accentColor),
          ),
        ],
      );
    } else if (controller.isSending.value) {
      trailing = Text(
        'nearbyPending'.tr,
        style: TextStyle(fontSize: 11, color: subtitleColor.withValues(alpha: 0.5)),
      );
    } else {
      trailing = InkWell(
        onTap: () => controller.removeFile(index),
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(Icons.close, size: 16, color: subtitleColor.withValues(alpha: 0.5)),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: (file.isDirectory
                  ? const Color(0xFFFFCC02)
                  : accentColor).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              file.isDirectory ? Icons.folder : fileIcon(file.name),
              size: 18,
              color: file.isDirectory
                  ? const Color(0xFFFFCC02)
                  : accentColor.withValues(alpha: 0.8),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: titleColor,
                  ),
                ),
                Text(
                  formatFileSize(file.size),
                  style: TextStyle(fontSize: 11, color: subtitleColor.withValues(alpha: 0.7)),
                ),
              ],
            ),
          ),
          trailing,
        ],
      ),
    );
  }

  // ===========================================================
  // Device selection area
  // ===========================================================

  Widget _buildDeviceSection(
    BuildContext context,
    NearbyTransferController controller,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
  ) {
    return Obx(() {
      return Container(
        width: double.infinity,
        decoration: panelDecoration(isDark),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Title bar
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  Icon(Icons.devices, size: 18, color: accentColor),
                  const SizedBox(width: 6),
                  Text(
                    'nearbySelectDevices'.tr,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                  ),
                  if (controller.selectedDeviceIds.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: accentColor.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${controller.selectedDeviceIds.length}',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: accentColor),
                      ),
                    ),
                  ],
                  const Spacer(),
                ],
              ),
            ),
            Divider(height: 1, color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.grey.shade200),
            // Device list: nearby on top, favorites below
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Nearby devices (upper part)
                    Row(
                      children: [
                        _buildSubSectionTitle('nearbyNearbyDevices'.tr, Icons.radar, isDark, subtitleColor),
                        if (!controller.isSending.value) ...[
                          const SizedBox(width: 6),
                          _buildScanningIndicator(isDark, subtitleColor, controller),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    _buildNearbyDeviceGrid(
                      context,
                      controller,
                      controller.scanResults.toList(),
                      isDark, titleColor, subtitleColor, accentColor,
                    ),
                    const SizedBox(height: 16),
                    // IP devices (lower part)
                    _buildSubSectionTitle('nearbyIpDevices'.tr, Icons.lan_outlined, isDark, subtitleColor),
                    const SizedBox(height: 8),
                    _buildFavoriteDeviceGrid(
                      context,
                      controller,
                      isDark, titleColor, subtitleColor, accentColor,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildSubSectionTitle(String title, IconData icon, bool isDark, Color subtitleColor) {
    return Row(
      children: [
        Icon(icon, size: 14, color: subtitleColor),
        const SizedBox(width: 4),
        Text(
          title,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: subtitleColor,
          ),
        ),
      ],
    );
  }

  Widget _buildScanningIndicator(bool isDark, Color subtitleColor, NearbyTransferController controller) {
    return Obx(() {
      if (controller.isScanning.value) {
        return CupertinoActivityIndicator(radius: 8, color: subtitleColor);
      }
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: controller.refreshScanning,
        child: Icon(Icons.refresh, size: 20, color: subtitleColor),
      );
    });
  }


  Widget _buildNearbyDeviceGrid(
    BuildContext context,
    NearbyTransferController controller,
    List<ScanResult> devices,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
  ) {
    if (devices.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Text(
            'noNearbyDevices'.tr,
            style: TextStyle(fontSize: 12, color: subtitleColor),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.start,
      children: devices.map((device) => DropTarget(
        enable: !controller.isSending.value,
        onDragEntered: (_) {
          controller.dragHoveredDeviceId.value = device.deviceId;
        },
        onDragExited: (_) {
          if (controller.dragHoveredDeviceId.value == device.deviceId) {
            controller.dragHoveredDeviceId.value = null;
          }
        },
        child: _buildSelectableDeviceCard(
          context, controller, device, isDark, titleColor, subtitleColor, accentColor,
        ),
      )).toList(),
    );
  }

  Widget _buildFavoriteDeviceGrid(
    BuildContext context,
    NearbyTransferController controller,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
  ) {
    return Obx(() {
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.start,
        children: [
          ...controller.favorites.asMap().entries.map((entry) {
            final fav = entry.value;
            final favIndex = entry.key;
            final scanResult = ScanResult(
              username: fav.alias ?? fav.name,
              deviceName: fav.ip,
              deviceId: fav.deviceId,
              host: fav.ip,
              port: fav.port,
              avatarUrl: fav.avatarUrl,
            );
            return DropTarget(
              enable: !controller.isSending.value,
              onDragEntered: (_) {
                controller.dragHoveredDeviceId.value = scanResult.deviceId;
              },
              onDragExited: (_) {
                if (controller.dragHoveredDeviceId.value == scanResult.deviceId) {
                  controller.dragHoveredDeviceId.value = null;
                }
              },
              child: _buildFavoriteDeviceCard(
                context, controller, scanResult, favIndex, fav,
                isDark, titleColor, subtitleColor, accentColor,
              ),
            );
          }),
          _buildAddDeviceButton(isDark, subtitleColor, context, controller),
        ],
      );
    });
  }

  /// Favorite device card: shows alias + IP when there is an alias and only the IP otherwise; supports a right-click menu to edit/delete
  /// Includes an online status indicator (green = online, gray = offline/unknown)
  Widget _buildFavoriteDeviceCard(
    BuildContext context,
    NearbyTransferController controller,
    ScanResult device,
    int favIndex,
    FavoriteDevice fav,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
  ) {
    return Obx(() {
      final isSelected = controller.isDeviceSelected(device.deviceId);
      final hasAlias = fav.alias != null && fav.alias!.isNotEmpty;
      final isDragHovered = controller.isDragging.value &&
          controller.dragHoveredDeviceId.value == device.deviceId;
      final onlineStatus = controller.favoriteOnlineStatus[device.deviceId];
      final isOnline = onlineStatus == true;

      DeviceSendStatus? deviceStatus;
      if (controller.isSending.value || controller.hasSendResults) {
        final idx = controller.deviceSendStatuses
            .indexWhere((s) => s.device.deviceId == device.deviceId);
        if (idx >= 0) deviceStatus = controller.deviceSendStatuses[idx];
      }

      final Color borderColor;
      final Color bgColor;
      if (isDragHovered) {
        borderColor = const Color(0xFF34C759);
        bgColor = const Color(0xFF34C759).withValues(alpha: 0.1);
      } else if (isSelected) {
        borderColor = accentColor;
        bgColor = accentColor.withValues(alpha: 0.06);
      } else {
        borderColor = Colors.transparent;
        bgColor = Colors.transparent;
      }

      return GestureDetector(
        onSecondaryTapUp: controller.isSending.value ? null : (details) {
          _showFavoriteContextMenu(
            context, details.globalPosition,
            controller, favIndex, fav, isDark,
          );
        },
        child: InkWell(
          onTap: controller.isSending.value ? null : () => controller.toggleDeviceSelection(device.deviceId),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 90,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor, width: 2),
              color: bgColor,
            ),
            child: Column(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Opacity(
                      opacity: (onlineStatus == false) ? 0.45 : 1.0,
                      child: buildAvatar(device, size: 48, isDark: isDark),
                    ),
                    // Online status dot (top-left corner)
                    if (onlineStatus != null)
                      Positioned(
                        left: 0,
                        top: 0,
                        child: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: isOnline
                                ? const Color(0xFF34C759)
                                : (isDark ? const Color(0xFF636366) : const Color(0xFFC7C7CC)),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isDark ? const Color(0xFF2C2C2E) : Colors.white,
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                    if (isDragHovered)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: const Color(0xFF34C759),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isDark ? const Color(0xFF2C2C2E) : Colors.white,
                              width: 2,
                            ),
                          ),
                          child: const Icon(Icons.file_download, size: 10, color: Colors.white),
                        ),
                      )
                    else if (isSelected && !controller.isSending.value)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 18, height: 18,
                          decoration: BoxDecoration(
                            color: accentColor, shape: BoxShape.circle,
                            border: Border.all(
                              color: isDark ? const Color(0xFF2C2C2E) : Colors.white, width: 2,
                            ),
                          ),
                          child: const Icon(Icons.check, size: 10, color: Colors.white),
                        ),
                      ),
                    if (deviceStatus != null)
                      Positioned(
                        right: 0, bottom: 0,
                        child: _buildDeviceStatusBadge(deviceStatus),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 30,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: [
                      buildMiddleEllipsisText(
                        hasAlias ? fav.alias! : fav.ip,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: (onlineStatus == false)
                              ? subtitleColor
                              : titleColor,
                        ),
                      ),
                      if (hasAlias)
                        buildMiddleEllipsisText(
                          fav.ip,
                          style: TextStyle(fontSize: 10, color: subtitleColor),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  void _showFavoriteContextMenu(
    BuildContext context,
    Offset position,
    NearbyTransferController controller,
    int favIndex,
    FavoriteDevice fav,
    bool isDark,
  ) {
    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx, position.dy, position.dx, position.dy,
      ),
      items: [
        PopupMenuItem<String>(
          value: 'edit',
          height: 36,
          child: Row(
            children: [
              const Icon(Icons.edit_outlined, size: 16),
              const SizedBox(width: 8),
              Text('nearbyEditDevice'.tr, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          height: 36,
          child: Row(
            children: [
              const Icon(Icons.delete_outline, size: 16, color: Color(0xFFFF3B30)),
              const SizedBox(width: 8),
              Text(
                'nearbyDeleteDevice'.tr,
                style: const TextStyle(fontSize: 13, color: Color(0xFFFF3B30)),
              ),
            ],
          ),
        ),
      ],
    ).then((value) {
      if (!context.mounted) return;
      if (value == 'edit') {
        _showEditFavoriteDialog(context, controller, favIndex, fav, isDark);
      } else if (value == 'delete') {
        _confirmRemoveFavorite(context, favIndex, isDark, controller);
      }
    });
  }

  void _showEditFavoriteDialog(
    BuildContext context,
    NearbyTransferController controller,
    int favIndex,
    FavoriteDevice fav,
    bool isDark,
  ) {
    final aliasController = TextEditingController(text: fav.alias ?? '');
    final ipController = TextEditingController(text: fav.ip);
    String? errorText;

    showCupertinoDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          void doSave() {
            final newIp = ipController.text.trim();
            if (!_isValidIp(newIp)) {
              setDialogState(() => errorText = 'nearbyInvalidIp'.tr);
              return;
            }
            final newAlias = aliasController.text.trim();
            final updated = fav.copyWith(
              ip: newIp,
              alias: newAlias.isEmpty ? '' : newAlias,
            );
            controller.updateFavorite(favIndex, updated);
            Navigator.of(ctx).pop();
          }

          return CupertinoAlertDialog(
            title: Text('nearbyEditDeviceTitle'.tr),
            content: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CupertinoTextField(
                    controller: ipController,
                    placeholder: 'nearbyInputIpPlaceholder'.tr,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
                    ],
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF3A3A3C) : CupertinoColors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: errorText != null
                            ? CupertinoColors.systemRed
                            : (isDark ? Colors.white24 : CupertinoColors.systemGrey4),
                      ),
                    ),
                    onSubmitted: (_) => doSave(),
                  ),
                  const SizedBox(height: 10),
                  CupertinoTextField(
                    controller: aliasController,
                    placeholder: 'nearbyAliasPlaceholder'.tr,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF3A3A3C) : CupertinoColors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isDark ? Colors.white24 : CupertinoColors.systemGrey4,
                      ),
                    ),
                  ),
                  if (errorText != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        errorText!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: CupertinoColors.systemRed,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text('nearbyEditDeviceCancel'.tr, style: const TextStyle(fontSize: 14)),
              ),
              CupertinoDialogAction(
                onPressed: doSave,
                child: Text('nearbyEditDeviceSave'.tr, style: const TextStyle(fontSize: 14)),
              ),
            ],
          );
        },
      ),
    );
  }

  void _confirmRemoveFavorite(
    BuildContext context,
    int index,
    bool isDark,
    NearbyTransferController controller,
  ) {
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('nearbyRemovePairedDevice'.tr),
        content: Text('nearbyRemovePairedDeviceConfirm'.tr),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('nearbySaveDirCancel'.tr),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(ctx).pop();
              controller.removeFavorite(index);
            },
            child: Text('nearbyRemovePairedDevice'.tr),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectableDeviceCard(
    BuildContext context,
    NearbyTransferController controller,
    ScanResult device,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
  ) {
    return Obx(() {
      final isSelected = controller.isDeviceSelected(device.deviceId);
      final showBothLines = device.username != device.deviceName;
      final isDragHovered = controller.isDragging.value &&
          controller.dragHoveredDeviceId.value == device.deviceId;

      DeviceSendStatus? deviceStatus;
      if (controller.isSending.value || controller.hasSendResults) {
        final idx = controller.deviceSendStatuses
            .indexWhere((s) => s.device.deviceId == device.deviceId);
        if (idx >= 0) deviceStatus = controller.deviceSendStatuses[idx];
      }

      final Color borderColor;
      final Color bgColor;
      if (isDragHovered) {
        borderColor = const Color(0xFF34C759);
        bgColor = const Color(0xFF34C759).withValues(alpha: 0.1);
      } else if (isSelected) {
        borderColor = accentColor;
        bgColor = accentColor.withValues(alpha: 0.06);
      } else {
        borderColor = Colors.transparent;
        bgColor = Colors.transparent;
      }

      return GestureDetector(
        onSecondaryTapUp: controller.isSending.value ? null : (details) {
          _showNearbyDeviceContextMenu(
            context, details.globalPosition,
            controller, device, isDark,
          );
        },
        child: InkWell(
          onTap: controller.isSending.value ? null : () => controller.toggleDeviceSelection(device.deviceId),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 90,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor, width: 2),
              color: bgColor,
            ),
            child: Column(
              children: [
                Stack(
                  children: [
                    buildAvatar(device, size: 48, isDark: isDark),
                    if (isDragHovered)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: const Color(0xFF34C759),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isDark ? const Color(0xFF2C2C2E) : Colors.white,
                              width: 2,
                            ),
                          ),
                          child: const Icon(Icons.file_download, size: 10, color: Colors.white),
                        ),
                      )
                    else if (isSelected && !controller.isSending.value)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: accentColor,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isDark ? const Color(0xFF2C2C2E) : Colors.white,
                              width: 2,
                            ),
                          ),
                          child: const Icon(Icons.check, size: 10, color: Colors.white),
                        ),
                      ),
                    if (deviceStatus != null)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: _buildDeviceStatusBadge(deviceStatus),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 30,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: [
                      buildMiddleEllipsisText(
                        showBothLines ? device.displayName : device.deviceName,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: titleColor,
                        ),
                      ),
                      if (showBothLines)
                        buildMiddleEllipsisText(
                          device.deviceName,
                          style: TextStyle(
                            fontSize: 10,
                            color: subtitleColor,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  void _showNearbyDeviceContextMenu(
    BuildContext context,
    Offset position,
    NearbyTransferController controller,
    ScanResult device,
    bool isDark,
  ) {
    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx, position.dy, position.dx, position.dy,
      ),
      items: [
        PopupMenuItem<String>(
          value: 'addToIp',
          height: 36,
          child: Row(
            children: [
              const Icon(Icons.add_circle_outline, size: 16),
              const SizedBox(width: 8),
              Text('nearbyAddToIpDevices'.tr, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ],
    ).then((value) {
      if (!context.mounted) return;
      if (value == 'addToIp') {
        if (controller.isIpInFavorites(device.host)) {
          NotificationService.instance.warning(
            'nearbyTransfer'.tr,
            'nearbyIpAlreadyExists'.tr,
          );
          return;
        }
        _showAddDeviceDialog(
          context, isDark, controller,
          nearbyDeviceIp: device.host,
          prefillAlias: device.displayName,
        );
      }
    });
  }

  Widget _buildDeviceStatusBadge(DeviceSendStatus status) {
    switch (status.state) {
      case DeviceSendState.completed:
        return Container(
          width: 18, height: 18,
          decoration: BoxDecoration(
            color: const Color(0xFF34C759), shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: const Icon(Icons.check, size: 10, color: Colors.white),
        );
      case DeviceSendState.failed:
        return Container(
          width: 18, height: 18,
          decoration: BoxDecoration(
            color: const Color(0xFFFF3B30), shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: const Icon(Icons.close, size: 10, color: Colors.white),
        );
      case DeviceSendState.cancelled:
        return Container(
          width: 18, height: 18,
          decoration: BoxDecoration(
            color: const Color(0xFFFF9500), shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: const Icon(Icons.remove, size: 10, color: Colors.white),
        );
      case DeviceSendState.sending:
      case DeviceSendState.connecting:
        return Container(
          width: 18, height: 18,
          decoration: BoxDecoration(
            color: const Color(0xFFFF9500), shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: const SizedBox(
            width: 10, height: 10,
            child: CircularProgressIndicator(strokeWidth: 1.5, color: Colors.white),
          ),
        );
      case DeviceSendState.pending:
      case DeviceSendState.skipped:
        return const SizedBox.shrink();
    }
  }

  Widget _buildAddDeviceButton(bool isDark, Color subtitleColor, BuildContext context, NearbyTransferController controller) {
    return InkWell(
      onTap: controller.isSending.value ? null : () => _showAddDeviceDialog(context, isDark, controller),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 90,
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.transparent, width: 2),
        ),
        child: Column(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.grey.shade100,
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.1)
                      : Colors.grey.shade300,
                  width: 1.5,
                  strokeAlign: BorderSide.strokeAlignInside,
                ),
              ),
              child: Icon(
                Icons.add,
                size: 22,
                color: isDark ? Colors.white54 : Colors.grey.shade500,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'nearbyAddDeviceBtn'.tr,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10, color: subtitleColor),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================
  // Bottom action bar
  // ===========================================================

  Widget _buildBottomBar(
    NearbyTransferController controller,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
  ) {
    return Obx(() {
      // Sending: show progress + cancel button
      if (controller.isSending.value) {
        return _buildSendingProgress(controller, isDark, titleColor, subtitleColor, accentColor);
      }

      // Ready: show the send button
      final canSend = controller.pendingFiles.isNotEmpty &&
          controller.selectedDeviceIds.isNotEmpty;
      final deviceCount = controller.selectedDeviceIds.length;

      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (NearbySendService.instance.hasActiveRequest)
            Expanded(
              child: _buildExternalRequestHint(isDark, titleColor, subtitleColor, accentColor),
            ),
          const Spacer(),
          InkWell(
            onTap: canSend ? controller.startMultiDeviceSending : null,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              decoration: BoxDecoration(
                color: canSend ? accentColor : accentColor.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.send_rounded, size: 18, color: Colors.white),
                  const SizedBox(width: 8),
                  Text(
                    deviceCount > 1
                        ? 'nearbySendToDevices'.trParams({'count': '$deviceCount'})
                        : 'nearbySendBtn'.tr,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    });
  }

  Widget _buildSendingProgress(
    NearbyTransferController controller,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
  ) {
    return Obx(() {
      final idx = controller.currentSendingDeviceIndex.value;
      final statuses = controller.deviceSendStatuses;
      final overallProgress = controller.activeSession.value?.progress ?? 0.0;
      final overallPercent = (overallProgress * 100).toInt();

      final currentDevice = (idx >= 0 && idx < statuses.length)
          ? statuses[idx].device
          : null;

      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: panelDecoration(isDark),
        child: Row(
          children: [
            SizedBox(
              width: 20, height: 20,
              child: CircularProgressIndicator(
                value: controller.activeSession.value != null ? overallProgress : null,
                strokeWidth: 2.5,
                color: accentColor,
                backgroundColor: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.grey.shade300,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    currentDevice != null
                        ? 'nearbySendingToDevice'.trParams({
                            'name': currentDevice.displayName,
                            'current': '${idx + 1}',
                            'total': '${statuses.length}',
                          })
                        : 'nearbySending'.tr,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: titleColor,
                    ),
                  ),
                  if (controller.activeSession.value != null)
                    Text(
                      '$overallPercent%',
                      style: TextStyle(fontSize: 11, color: subtitleColor),
                    ),
                ],
              ),
            ),
            // Device status thumbnail
            ...statuses.map((s) => Padding(
              padding: const EdgeInsets.only(left: 4),
              child: _buildMiniDeviceStatus(s),
            )),
            const SizedBox(width: 12),
            InkWell(
              onTap: controller.cancelMultiDeviceSending,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFFF3B30),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'nearbyCancelSend'.tr,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildMiniDeviceStatus(DeviceSendStatus status) {
    Color color;
    IconData? icon;
    switch (status.state) {
      case DeviceSendState.completed:
        color = const Color(0xFF34C759);
        icon = Icons.check;
        break;
      case DeviceSendState.failed:
        color = const Color(0xFFFF3B30);
        icon = Icons.close;
        break;
      case DeviceSendState.cancelled:
        color = const Color(0xFFFF9500);
        icon = Icons.remove;
        break;
      case DeviceSendState.sending:
      case DeviceSendState.connecting:
        color = const Color(0xFFFF9500);
        icon = null;
        break;
      case DeviceSendState.pending:
      case DeviceSendState.skipped:
        color = Colors.grey;
        icon = null;
        break;
    }
    return Container(
      width: 16, height: 16,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        shape: BoxShape.circle,
      ),
      child: icon != null
          ? Icon(icon, size: 10, color: color)
          : (status.state == DeviceSendState.sending || status.state == DeviceSendState.connecting)
              ? SizedBox(
                  width: 8, height: 8,
                  child: CircularProgressIndicator(strokeWidth: 1, color: color),
                )
              : Container(
                  width: 6, height: 6,
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.4), shape: BoxShape.circle),
                ),
    );
  }

  // ===========================================================
  // Send result banner
  // ===========================================================

  Widget _buildSendResultsBanner(
    NearbyTransferController controller,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    Color accentColor,
  ) {
    return Obx(() {
      final summary = controller.sendResultsSummary;
      final hasCancelled = summary.cancelled > 0;
      final hasFailed = summary.failed > 0;
      final allOk = !hasFailed && !hasCancelled;

      final Color bgColor;
      final Color fgColor;
      final IconData icon;
      final String text;

      if (hasCancelled && !hasFailed && summary.completed == 0) {
        // All cancelled
        bgColor = const Color(0xFFFF9500).withValues(alpha: 0.12);
        fgColor = const Color(0xFFFF9500);
        icon = Icons.cancel_outlined;
        // With a single device the specific reason is shown first (for example "The receiver cancelled"), otherwise generic text is used.
        text = summary.total > 1
            ? 'nearbySendAllCancelled'.trParams({'count': '${summary.total}'})
            : (controller.deviceSendStatuses.first.errorMessage ??
                'nearbySendCancelledResult'.tr);
      } else if (allOk) {
        bgColor = const Color(0xFF34C759).withValues(alpha: 0.12);
        fgColor = const Color(0xFF34C759);
        icon = Icons.check_circle_outline;
        text = summary.total > 1
            ? 'nearbySendAllComplete'.trParams({'count': '${summary.total}'})
            : 'nearbySendComplete'.tr;
      } else {
        bgColor = const Color(0xFFFF3B30).withValues(alpha: 0.12);
        fgColor = const Color(0xFFFF3B30);
        icon = Icons.warning_amber_rounded;
        text = 'nearbySendPartialFailed'.trParams({
            'completed': '${summary.completed}',
            'failed': '${summary.failed + summary.cancelled}',
            'total': '${summary.total}',
          });
      }

      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: fgColor),
            const SizedBox(width: 8),
            Expanded(
              child: summary.total == 1
                  ? Text(
                      text,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: fgColor),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          text,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: fgColor),
                        ),
                        ...controller.deviceSendStatuses.map((s) => Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Row(
                            children: [
                              _buildMiniDeviceStatus(s),
                              const SizedBox(width: 6),
                              Text(
                                s.device.displayName,
                                style: TextStyle(fontSize: 11, color: titleColor),
                              ),
                              if (s.errorMessage != null) ...[
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    s.errorMessage!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 10, color: subtitleColor),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        )),
                      ],
                    ),
            ),
            InkWell(
              onTap: controller.clearSendResults,
              borderRadius: BorderRadius.circular(10),
              child: Icon(Icons.close, size: 16, color: fgColor.withValues(alpha: 0.6)),
            ),
          ],
        ),
      );
    });
  }

  // ===========================================================
  // External send request hint
  // ===========================================================

  Widget _buildExternalRequestHint(bool isDark, Color titleColor, Color subtitleColor, Color accentColor) {
    final files = NearbySendService.instance.pendingFiles;
    if (files == null || files.isEmpty) return const SizedBox.shrink();
    final fileNames = files.map((f) => p.basename(f)).toList();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.info_outline, size: 14, color: accentColor),
        const SizedBox(width: 6),
        Text(
          'nearbySendExternalHint'.trParams({'count': '${fileNames.length}'}),
          style: TextStyle(fontSize: 12, color: accentColor),
        ),
      ],
    );
  }

  // ===========================================================
  // Add device dialog
  // ===========================================================

  void _showAddDeviceDialog(
    BuildContext context, bool isDark, NearbyTransferController controller, {
    String? prefillIp,
    String? prefillAlias,
    String? nearbyDeviceIp,
  }) {
    final isFromNearby = nearbyDeviceIp != null;
    final ipController = TextEditingController(
      text: isFromNearby ? '***************' : (prefillIp ?? ''),
    );
    final aliasController = TextEditingController(text: prefillAlias ?? '');
    final accentColor = isDark ? const Color(0xFF6CB4EE) : const Color(0xFF007AFF);
    bool isRequesting = false;
    String? errorText;

    showCupertinoDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          void doSubmit() async {
            final ip = nearbyDeviceIp ?? ipController.text.trim();
            if (!isFromNearby && !_isValidIp(ip)) {
              setDialogState(() => errorText = 'nearbyInvalidIp'.tr);
              return;
            }
            if (controller.isIpInFavorites(ip)) {
              setDialogState(() => errorText = 'nearbyIpAlreadyExists'.tr);
              return;
            }
            setDialogState(() {
              isRequesting = true;
              errorText = null;
            });
            final alias = aliasController.text.trim();
            await controller.sendPairingRequest(
              ip, ctx, setDialogState,
              (err) {
                setDialogState(() {
                  isRequesting = false;
                  errorText = err;
                });
              },
              alias: alias.isEmpty ? null : alias,
            );
          }

          return CupertinoAlertDialog(
            title: Text('nearbyInputIpTitle'.tr),
            content: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CupertinoTextField(
                    controller: ipController,
                    autofocus: !isFromNearby,
                    enabled: !isFromNearby && !isRequesting,
                    placeholder: 'nearbyInputIpPlaceholder'.tr,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
                    ],
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF3A3A3C) : CupertinoColors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: errorText != null
                            ? CupertinoColors.systemRed
                            : (isDark ? Colors.white24 : CupertinoColors.systemGrey4),
                      ),
                    ),
                    onSubmitted: isRequesting ? null : (_) => doSubmit(),
                  ),
                  if (isFromNearby)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'nearbyIpMaskedHint'.tr,
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark ? Colors.white38 : Colors.grey.shade500,
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  CupertinoTextField(
                    controller: aliasController,
                    autofocus: isFromNearby,
                    enabled: !isRequesting,
                    placeholder: 'nearbyAliasPlaceholder'.tr,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF3A3A3C) : CupertinoColors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isDark ? Colors.white24 : CupertinoColors.systemGrey4,
                      ),
                    ),
                  ),
                  if (errorText != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        errorText!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: CupertinoColors.systemRed,
                        ),
                      ),
                    ),
                  if (isRequesting)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CupertinoActivityIndicator(radius: 8, color: accentColor),
                          const SizedBox(width: 8),
                          Text(
                            'nearbyPairingRequesting'.tr,
                            style: TextStyle(fontSize: 12, color: accentColor),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: isRequesting ? null : () => Navigator.of(ctx).pop(),
                child: Text('nearbyInputIpCancel'.tr, style: const TextStyle(fontSize: 14)),
              ),
              CupertinoDialogAction(
                onPressed: isRequesting ? null : doSubmit,
                child: Text('nearbyInputIpConfirm'.tr, style: const TextStyle(fontSize: 14)),
              ),
            ],
          );
        },
      ),
    );
  }

  bool _isValidIp(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    for (final part in parts) {
      final n = int.tryParse(part);
      if (n == null || n < 0 || n > 255) return false;
    }
    return true;
  }
}
