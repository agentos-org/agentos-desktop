import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../nearby_transfer_controller.dart';
import '../nearby_transfer_utils.dart';

/// Nearby transfer settings page
class NearbySettingsPage extends StatelessWidget {
  const NearbySettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final controller = Get.find<NearbyTransferController>();
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.settings, size: 24, color: titleColor),
              const SizedBox(width: 10),
              Text(
                'nearbyNavSettings'.tr,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: titleColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildToggleCard(isDark, titleColor, subtitleColor, controller),
                  const SizedBox(height: 16),
                  _buildAutoAcceptCard(isDark, titleColor, subtitleColor, controller),
                  const SizedBox(height: 16),
                  _buildSaveDirCard(isDark, titleColor, subtitleColor, controller),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToggleCard(
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    NearbyTransferController controller,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: panelDecoration(isDark),
      child: Obx(() => Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'nearbyTransferToggle'.tr,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'nearbyTransferToggleDesc'.tr,
                  style: TextStyle(fontSize: 13, color: subtitleColor),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 28,
            width: 44,
            child: FittedBox(
              fit: BoxFit.contain,
              child: Switch(
                value: controller.enabled.value,
                activeTrackColor: const Color(0xFF34C759),
                onChanged: controller.toggleEnabled,
              ),
            ),
          ),
        ],
      )),
    );
  }

  Widget _buildAutoAcceptCard(
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    NearbyTransferController controller,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: panelDecoration(isDark),
      child: Obx(() => Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'nearbyAutoAccept'.tr,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'nearbyAutoAcceptDesc'.tr,
                  style: TextStyle(fontSize: 13, color: subtitleColor),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 28,
            width: 44,
            child: FittedBox(
              fit: BoxFit.contain,
              child: Switch(
                value: controller.autoAccept.value,
                activeTrackColor: const Color(0xFF34C759),
                onChanged: controller.toggleAutoAccept,
              ),
            ),
          ),
        ],
      )),
    );
  }

  Widget _buildSaveDirCard(
    bool isDark,
    Color titleColor,
    Color subtitleColor,
    NearbyTransferController controller,
  ) {
    final accentColor = isDark ? const Color(0xFF6CB4EE) : const Color(0xFF007AFF);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: panelDecoration(isDark),
      child: Obx(() {
        final hasPendingChange = controller.hasPendingSaveDirChange;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'nearbySaveDir'.tr,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: titleColor,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'nearbySaveDirDesc'.tr,
                        style: TextStyle(fontSize: 13, color: subtitleColor),
                      ),
                    ],
                  ),
                ),
                buildSmallButton(
                  label: 'nearbySaveDirOpen'.tr,
                  icon: Icons.open_in_new,
                  color: subtitleColor,
                  onTap: controller.openSaveDirInExplorer,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF3A3A3C)
                          : const Color(0xFFF2F2F7),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      controller.pendingSaveDir.value,
                      style: TextStyle(
                        fontSize: 13,
                        color: hasPendingChange
                            ? accentColor
                            : titleColor,
                        fontFamily: 'monospace',
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                buildSmallButton(
                  label: 'nearbySaveDirModify'.tr,
                  icon: Icons.folder_open,
                  color: subtitleColor,
                  onTap: controller.pickSaveDir,
                ),
                const SizedBox(width: 8),
                buildSmallButton(
                  label: 'nearbySaveDirDefault'.tr,
                  icon: Icons.restore,
                  color: subtitleColor,
                  onTap: controller.restoreDefaultSaveDir,
                ),
              ],
            ),
            if (hasPendingChange)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    buildSmallButton(
                      label: 'nearbySaveDirConfirm'.tr,
                      icon: Icons.check,
                      color: accentColor,
                      onTap: controller.confirmSaveDir,
                    ),
                    const SizedBox(width: 8),
                    buildSmallButton(
                      label: 'nearbySaveDirCancel'.tr,
                      icon: Icons.close,
                      color: subtitleColor,
                      onTap: controller.cancelSaveDir,
                    ),
                  ],
                ),
              ),
          ],
        );
      }),
    );
  }
}
