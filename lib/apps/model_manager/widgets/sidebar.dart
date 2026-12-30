import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/model_manager_controller.dart';

/// Model management sidebar
class ModelManagerSidebar extends StatelessWidget {
  const ModelManagerSidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final decoration = isDark
        ? const BoxDecoration(
            color: Color(0xFF1C2022),
          )
        : const BoxDecoration(
            color: Color(0xFFF5F5F7),
          );

    return Container(
      width: 200,
      decoration: decoration,
      child: Column(
        children: [
          // Logo
          Container(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF667eea), Color(0xFF764ba2)],
                    ),
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF667eea).withValues(alpha: 0.4),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.psychology, color: Colors.white, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'modelManager'.tr,
                    style: TextStyle(
                      color: isDark ? Colors.white : const Color(0xFF1D1D1F),
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(color: isDark ? Colors.white12 : Colors.grey.shade200, height: 1),
          // Navigation menu
          Expanded(
            child: Obx(() {
              final controller = Get.find<ModelManagerController>();
              final hasSettingsIssue = controller.cacheDirNotAccessible.value;
              return ListView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                children: [
                  _buildNavItem(context, 0, Icons.explore_rounded, 'modelLibrary'.tr, controller),
                  _buildNavItem(context, 1, Icons.folder_rounded, 'localModels'.tr, controller),
                  _buildNavItem(context, 2, Icons.cloud_rounded, 'remoteModels'.tr, controller),
                  _buildNavItem(context, 3, Icons.apps_rounded, 'appModels'.tr, controller),
                  _buildNavItem(context, 4, Icons.settings_rounded, 'settings'.tr, controller, showBadge: hasSettingsIssue),
                ],
              );
            }),
          ),
          _buildRunningStatus(context),
        ],
      ),
    );
  }

  Widget _buildNavItem(BuildContext context, int index, IconData icon, String label, ModelManagerController controller, {bool showBadge = false}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSelected = controller.currentTab.value == index && controller.apiDocsModel.value == null;
    final textColor = isDark
        ? (isSelected ? Colors.white : Colors.white70)
        : (isSelected ? Colors.white : const Color(0xFF1D1D1F));
    final iconColor = isSelected ? Colors.white : (isDark ? Colors.white70 : const Color(0xFF6E6E73));

    return InkWell(
      onTap: () {
        controller.closeApiDocs();
        controller.currentTab.value = index;
      },
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          gradient: isSelected
              ? const LinearGradient(
                  colors: [Color(0xFF667eea), Color(0xFF764ba2)],
                )
              : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(icon, color: iconColor, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: textColor,
                  fontSize: 14,
                  fontWeight: isSelected ? FontWeight.w500 : FontWeight.normal,
                ),
              ),
            ),
            if (showBadge)
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: Color(0xFFFF3B30),
                  shape: BoxShape.circle,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRunningStatus(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final panelBg = isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04);
    final borderDefault = isDark ? Colors.white12 : Colors.grey.shade300;

    return Obx(() {
      final controller = Get.find<ModelManagerController>();
      final runningModels = controller.runningModels;
      final hasRunning = runningModels.isNotEmpty;

      return Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: panelBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: hasRunning
                ? const Color(0xFF34C759).withValues(alpha: 0.5)
                : borderDefault,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: hasRunning ? const Color(0xFF34C759) : Colors.grey,
                    shape: BoxShape.circle,
                    boxShadow: hasRunning
                        ? [
                            BoxShadow(
                              color: const Color(0xFF34C759).withValues(alpha: 0.5),
                              blurRadius: 6,
                            ),
                          ]
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final isDark = Theme.of(context).brightness == Brightness.dark;
                      final statusColor = isDark ? Colors.white.withValues(alpha: 0.7) : Colors.grey.shade700;
                      return Text(
                        hasRunning ? 'runningCount'.trParams({'count': '${runningModels.length}'}) : 'noServiceStarted'.tr,
                        style: TextStyle(
                          color: statusColor,
                          fontSize: 11,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      );
                    },
                  ),
                ),
              ],
            ),
            if (hasRunning) ...[
              const SizedBox(height: 8),
              ...runningModels.take(3).map((model) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 4,
                        height: 4,
                        decoration: const BoxDecoration(
                          color: Color(0xFF34C759),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Builder(
                          builder: (context) {
                            final isDark = Theme.of(context).brightness == Brightness.dark;
                            return Text(
                              model.displayName,
                              style: TextStyle(
                                color: isDark ? Colors.white : const Color(0xFF1D1D1F),
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                );
              }),
              if (runningModels.length > 3)
                GestureDetector(
                  onTap: () {
                    controller.closeApiDocs();
                    controller.currentTab.value = 1;
                  },
                  child: Builder(
                    builder: (context) {
                      final isDark = Theme.of(context).brightness == Brightness.dark;
                      return Text(
                        'moreModels'.trParams({'count': '${runningModels.length - 3}'}),
                        style: TextStyle(
                          color: isDark ? Colors.white.withValues(alpha: 0.5) : Colors.grey.shade600,
                          fontSize: 10,
                        ),
                      );
                    },
                  ),
                ),
            ],
          ],
        ),
      );
    });
  }
}
