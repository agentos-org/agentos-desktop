import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../kernel/boot/boot_controller.dart';
import '../nearby_transfer_controller.dart';
import '../nearby_transfer_utils.dart';

/// Nearby transfer sidebar
class NearbySidebar extends StatelessWidget {
  const NearbySidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final controller = Get.find<NearbyTransferController>();
    final sidebarBg = isDark ? const Color(0xFF1C2022) : const Color(0xFFF5F5F7);
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);

    return Container(
      width: 220,
      color: sidebarBg,
      child: Column(
        children: [
          _buildHeader(isDark, titleColor),
          Divider(color: isDark ? Colors.white12 : Colors.grey.shade200, height: 1),
          Expanded(
            child: _buildNavItems(context, isDark, titleColor, controller),
          ),
          Divider(color: isDark ? Colors.white12 : Colors.grey.shade200, height: 1),
          _buildSelfInfo(isDark, titleColor, controller),
        ],
      ),
    );
  }

  /// Bottom information of this device: avatar + name + device name, i.e. the "me" that other devices see in their nearby list
  Widget _buildSelfInfo(bool isDark, Color titleColor, NearbyTransferController controller) {
    const avatarSize = 36.0;
    final subtitleColor = isDark ? Colors.white54 : Colors.grey.shade600;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Obx(() {
        final name = controller.selfName.value;
        final deviceName = controller.selfDeviceName.value;
        final showDeviceName = deviceName.isNotEmpty && deviceName != name;

        return Tooltip(
          message: showDeviceName ? '$name\n$deviceName' : name,
          waitDuration: const Duration(milliseconds: 500),
          child: Row(
            children: [
              _buildSelfAvatar(avatarSize, isDark),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    buildMiddleEllipsisText(
                      name,
                      textAlign: TextAlign.start,
                      style: TextStyle(
                        color: titleColor,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (showDeviceName) ...[
                      const SizedBox(height: 2),
                      buildMiddleEllipsisText(
                        deviceName,
                        textAlign: TextAlign.start,
                        style: TextStyle(color: subtitleColor, fontSize: 11),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      }),
    );
  }

  /// This device's avatar: reads the logged-in user's local avatar cache, and shows the default icon like other devices when it is missing
  Widget _buildSelfAvatar(double size, bool isDark) {
    final fallback = buildDefaultAvatarIcon(size: size, isDark: isDark);
    if (!Get.isRegistered<BootController>()) {
      return buildAvatarFrame(size: size, isDark: isDark, child: fallback);
    }

    return Obx(() {
      final avatar = Get.find<BootController>().myAvatar.value;
      final path = avatar.path;

      return buildAvatarFrame(
        size: size,
        isDark: isDark,
        child: path == null
            ? fallback
            : ClipOval(
                child: Image.file(
                  File(path),
                  key: ValueKey('$path#${avatar.revision}'),
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => fallback,
                ),
              ),
      );
    });
  }

  Widget _buildHeader(bool isDark, Color titleColor) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFF5AC8FA),
              borderRadius: BorderRadius.circular(10),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF5AC8FA).withValues(alpha: 0.4),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: const Icon(Icons.wifi_tethering, color: Colors.white, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'nearbyTransfer'.tr,
              style: TextStyle(
                color: titleColor,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNavItems(BuildContext context, bool isDark, Color titleColor, NearbyTransferController controller) {
    final navItems = [
      _NavItem(icon: Icons.upload_rounded, labelKey: 'nearbyNavSend'),
      _NavItem(
        icon: Icons.download_rounded,
        labelKey: 'nearbyNavReceive',
        showReceiveStatus: true,
      ),
      _NavItem(icon: Icons.settings, labelKey: 'nearbyNavSettings'),
    ];

    return Obx(() {
      return ListView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: navItems.asMap().entries.map((entry) {
          final index = entry.key;
          final item = entry.value;
          final isSelected = controller.currentNavIndex.value == index;

          return _buildNavItemTile(
            context: context,
            index: index,
            item: item,
            isSelected: isSelected,
            isDark: isDark,
            titleColor: titleColor,
            controller: controller,
          );
        }).toList(),
      );
    });
  }

  Widget _buildNavItemTile({
    required BuildContext context,
    required int index,
    required _NavItem item,
    required bool isSelected,
    required bool isDark,
    required Color titleColor,
    required NearbyTransferController controller,
  }) {
    final textColor = isDark
        ? (isSelected ? Colors.white : Colors.white70)
        : (isSelected ? Colors.white : const Color(0xFF1D1D1F));
    final iconColor = isSelected
        ? Colors.white
        : (isDark ? Colors.white70 : const Color(0xFF6E6E73));

    return InkWell(
      onTap: () {
        controller.currentNavIndex.value = index;
        controller.sendShowHistory.value = false;
        controller.receiveShowHistory.value = false;
      },
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFF5AC8FA)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(item.icon, color: iconColor, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                item.labelKey.tr,
                style: TextStyle(
                  color: textColor,
                  fontSize: 14,
                  fontWeight: isSelected ? FontWeight.w500 : FontWeight.normal,
                ),
              ),
            ),
            if (item.showReceiveStatus)
              _ReceiveStatusIndicator(
                controller: controller,
                isSelected: isSelected,
              ),
          ],
        ),
      ),
    );
  }
}

class _NavItem {
  final IconData icon;
  final String labelKey;

  /// Whether to show the receive task count on the right of the label (enabled only for the "Receive" item)
  final bool showReceiveStatus;

  const _NavItem({
    required this.icon,
    required this.labelKey,
    this.showReceiveStatus = false,
  });
}

/// Live task counts on the right of the "Receive" label: receiving / receive complete; items with a count of 0 are not shown.
class _ReceiveStatusIndicator extends StatelessWidget {
  final NearbyTransferController controller;
  final bool isSelected;

  const _ReceiveStatusIndicator({
    required this.controller,
    required this.isSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final receiving = controller.receivingReceiveCount.value;
      final completed = controller.completedReceiveCount.value;
      if (receiving == 0 && completed == 0) return const SizedBox.shrink();

      // The selected-state background is a solid cyan-blue, so white is used uniformly and the two states are distinguished by the icon shape
      final receivingColor = isSelected ? Colors.white : const Color(0xFF007AFF);
      final completedColor = isSelected ? Colors.white : const Color(0xFF34C759);

      final tooltipParts = <String>[
        if (receiving > 0) '${'nearbyReceiveStatusReceiving'.tr} $receiving',
        if (completed > 0) '${'nearbyReceiveStatusCompleted'.tr} $completed',
      ];

      return Tooltip(
        message: tooltipParts.join(' · '),
        waitDuration: const Duration(milliseconds: 500),
        child: Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (receiving > 0)
                _StatusCount(
                  icon: Icons.downloading_rounded,
                  count: receiving,
                  color: receivingColor,
                ),
              if (receiving > 0 && completed > 0) const SizedBox(width: 8),
              if (completed > 0)
                _StatusCount(
                  icon: Icons.check_circle_rounded,
                  count: completed,
                  color: completedColor,
                ),
            ],
          ),
        ),
      );
    });
  }
}

/// Minimal count item of icon + number
class _StatusCount extends StatelessWidget {
  final IconData icon;
  final int count;
  final Color color;

  const _StatusCount({
    required this.icon,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 3),
        Text(
          count > 99 ? '99+' : '$count',
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
