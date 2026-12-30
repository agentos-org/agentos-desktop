import 'package:agentos_runtime/kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;
import '../controllers/model_manager_controller.dart';
import 'dialogs.dart';

/// Settings page
class SettingsView extends StatelessWidget {
  const SettingsView({super.key});

  @override  
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final dropdownBg = isDark ? const Color(0xFF3A3A3C) : const Color(0xFFF2F2F7);

    return Align(
      alignment: Alignment.topLeft,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'settings'.tr,
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: titleColor),
            ),
            const SizedBox(height: 28),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
                    blurRadius: 12,
                  ),
                ],
              ),
              child: Obx(() {
                final controller = Get.find<ModelManagerController>();
                final currentMode = controller.kernelMode.value;
                return Column(
                  children: [
                    // Run mode
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'runMode'.tr,
                                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: titleColor),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _modeDescription(currentMode),
                                  style: TextStyle(fontSize: 13, color: subtitleColor),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: dropdownBg,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Theme(
                              data: Theme.of(context).copyWith(
                                popupMenuTheme: PopupMenuThemeData(
                                  color: cardColor,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                hoverColor: Colors.transparent,
                                highlightColor: Colors.transparent,
                                splashColor: Colors.transparent,
                                focusColor: Colors.transparent,
                              ),
                              child: PopupMenuButton<KernelMode>(
                                initialValue: currentMode,
                                onSelected: (mode) => controller.setKernelMode(mode),
                                offset: const Offset(0, 36),
                                position: PopupMenuPosition.under,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                color: cardColor,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 160),
                                popUpAnimationStyle: AnimationStyle(duration: const Duration(milliseconds: 150)),
                                itemBuilder: (_) => KernelMode.values.map((mode) {
                                  final isSelected = mode == currentMode;
                                  final accentColor = isDark ? const Color(0xFF6CB4EE) : const Color(0xFF007AFF);
                                  return PopupMenuItem<KernelMode>(
                                    value: mode,
                                    height: 36,
                                    padding: const EdgeInsets.symmetric(horizontal: 14),
                                    child: _ModeMenuItem(
                                      label: _modeLabel(mode),
                                      isSelected: isSelected,
                                      defaultColor: titleColor,
                                      hoverColor: accentColor,
                                    ),
                                  );
                                }).toList(),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _modeLabel(currentMode),
                                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: titleColor),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(Icons.unfold_more, size: 16, color: subtitleColor),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06)),
                    // Auto-run
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'autoRun'.tr,
                                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: titleColor),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'autoRunDesc'.tr,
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
                                value: controller.autoRunEnabled.value,
                                activeTrackColor: const Color(0xFF34C759),
                                onChanged: (value) => controller.setAutoRunEnabled(value),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              }),
            ),
            const SizedBox(height: 20),
            // Custom cache directory - an independent group
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
                    blurRadius: 12,
                  ),
                ],
              ),
              child: _CustomCacheDirSection(
                titleColor: titleColor,
                subtitleColor: subtitleColor,
                isDark: isDark,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _modeLabel(KernelMode mode) {
    switch (mode) {
      case KernelMode.economy:
        return 'economyMode'.tr;
      case KernelMode.balanced:
        return 'balancedMode'.tr;
      case KernelMode.performance:
        return 'performanceMode'.tr;
    }
  }

  String _modeDescription(KernelMode mode) {
    switch (mode) {
      case KernelMode.economy:
        return 'economyModeDesc'.tr;
      case KernelMode.balanced:
        return 'balancedModeDesc'.tr;
      case KernelMode.performance:
        return 'performanceModeDesc'.tr;
    }
  }
}

class _ModeMenuItem extends StatefulWidget {
  final String label;
  final bool isSelected;
  final Color defaultColor;
  final Color hoverColor;

  const _ModeMenuItem({
    required this.label,
    required this.isSelected,
    required this.defaultColor,
    required this.hoverColor,
  });

  @override
  State<_ModeMenuItem> createState() => _ModeMenuItemState();
}

class _ModeMenuItemState extends State<_ModeMenuItem> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final textColor = _hovering ? widget.hoverColor : widget.defaultColor;
    final checkColor = _hovering ? widget.hoverColor : widget.defaultColor;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Row(
        children: [
          if (widget.isSelected)
            Icon(Icons.check, size: 14, color: checkColor)
          else
            const SizedBox(width: 14),
          const SizedBox(width: 8),
          Text(
            widget.label,
            style: TextStyle(fontSize: 14, color: textColor),
          ),
        ],
      ),
    );
  }
}

/// Custom cache directory settings area
class _CustomCacheDirSection extends StatelessWidget {
  final Color titleColor;
  final Color subtitleColor;
  final bool isDark;

  const _CustomCacheDirSection({
    required this.titleColor,
    required this.subtitleColor,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();
    final accentColor = isDark ? const Color(0xFF6CB4EE) : const Color(0xFF007AFF);
    final dangerColor = isDark ? const Color(0xFFFF6B6B) : const Color(0xFFFF3B30);

    return Obx(() {
      final migrating = controller.isMigrating.value;
      final pendingDir = controller.customCacheDir.value;
      final currentDir = controller.currentCacheDir.value;
      final hasPendingTarget = pendingDir.isNotEmpty && pendingDir != currentDir;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Title + description
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'customCacheDir'.tr,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: titleColor),
                ),
                const SizedBox(height: 4),
                Text(
                  'customCacheDirDesc'.tr,
                  style: TextStyle(fontSize: 13, color: subtitleColor),
                ),
              ],
            ),
          ),

          // Path box + browse/default buttons
          if (!migrating)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF3A3A3C) : const Color(0xFFF2F2F7),
                        borderRadius: BorderRadius.circular(8),
                        border: controller.cacheDirNotAccessible.value
                            ? Border.all(color: dangerColor.withValues(alpha: 0.6))
                            : null,
                      ),
                      child: Text(
                        pendingDir.isNotEmpty ? pendingDir : currentDir,
                        style: TextStyle(
                          fontSize: 13,
                          color: hasPendingTarget ? accentColor : titleColor,
                          fontFamily: 'monospace',
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildSmallButton(
                    label: 'browse'.tr,
                    icon: Icons.folder_open,
                    color: subtitleColor,
                    onTap: () => controller.pickCustomCacheDir(),
                  ),
                  const SizedBox(width: 8),
                  _buildSmallButton(
                    label: 'restoreDefault'.tr,
                    icon: Icons.restore,
                    color: subtitleColor,
                    onTap: () => _handleRestoreDefault(controller),
                  ),
                ],
              ),
            ),

          // Red warning when the directory is inaccessible
          if (!migrating && controller.cacheDirNotAccessible.value)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Icon(Icons.error_outline, size: 14, color: dangerColor),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'cacheDirNotAccessibleHint'.tr,
                      style: TextStyle(
                        fontSize: 12,
                        color: dangerColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // Migrating
          if (migrating)
            _buildMigrationProgress(controller, accentColor, dangerColor)

          // When the path in the box differs from the currently effective path, show the migration actions
          else if (hasPendingTarget)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                children: [
                  _buildSmallButton(
                    label: 'migrateAndSwitch'.tr,
                    icon: Icons.drive_file_move_outlined,
                    color: accentColor,
                    onTap: () => controller.enableCustomCacheDir(),
                  ),
                  const SizedBox(width: 8),
                  _buildSmallButton(
                    label: 'switchOnly'.tr,
                    icon: Icons.swap_horiz,
                    color: subtitleColor,
                    onTap: () => controller.switchCacheDirWithoutMigration(),
                  ),
                  const SizedBox(width: 8),
                  _buildSmallButton(
                    label: 'cancel'.tr,
                    icon: Icons.close,
                    color: subtitleColor,
                    onTap: () => controller.cancelPendingCacheDir(),
                  ),
                ],
              ),
            )
          else
            const SizedBox(height: 4),
        ],
      );
    });
  }

  /// Click "Restore default": when the current cache directory is not the system default, a confirmation dialog pops up first;
  /// when it is already the default directory no confirmation is needed, and only the leftover pending target is cleaned up.
  Future<void> _handleRestoreDefault(ModelManagerController controller) async {
    final info = await controller.inspectCacheDirForRestore();
    if (info == null) {
      await controller.restoreDefaultCacheDir();
      return;
    }

    final action = await ModelManagerDialogs.showRestoreDefaultCacheDirDialog(
      currentDir: info.currentDir,
      defaultDir: info.defaultDir,
      accessible: info.accessible,
    );
    switch (action) {
      case RestoreDefaultCacheDirAction.cancel:
        return;
      case RestoreDefaultCacheDirAction.switchOnly:
        await controller.restoreDefaultCacheDir();
      case RestoreDefaultCacheDirAction.migrate:
        await controller.restoreDefaultCacheDir(migrate: true);
    }
  }

  Widget _buildMigrationProgress(
    ModelManagerController controller,
    Color accentColor,
    Color dangerColor,
  ) {
    final phase = controller.migrationPhase.value;
    final progress = controller.migrationProgress.value;
    final currentFile = controller.migrationCurrentFile.value;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              backgroundColor: isDark ? const Color(0xFF3A3A3C) : const Color(0xFFE5E5EA),
              valueColor: AlwaysStoppedAnimation<Color>(accentColor),
              minHeight: 6,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _phaseLabel(phase),
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: titleColor),
                    ),
                    if (currentFile.isNotEmpty)
                      Text(
                        currentFile,
                        style: TextStyle(fontSize: 11, color: subtitleColor, fontFamily: 'monospace'),
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              Text(
                '${(progress * 100).toStringAsFixed(1)}%',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: accentColor),
              ),
              const SizedBox(width: 12),
              _buildSmallButton(
                label: 'cancel'.tr,
                icon: Icons.close,
                color: dangerColor,
                onTap: () => controller.cancelMigration(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSmallButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: color.withValues(alpha: 0.3)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }

  String _phaseLabel(MigrationPhase phase) {
    switch (phase) {
      case MigrationPhase.preparing:
        return 'migrationPreparing'.tr;
      case MigrationPhase.copying:
        return 'migrationCopying'.tr;
      case MigrationPhase.verifying:
        return 'migrationVerifying'.tr;
      case MigrationPhase.switching:
        return 'migrationSwitching'.tr;
      case MigrationPhase.cleaning:
        return 'migrationCleaning'.tr;
      case MigrationPhase.completed:
        return 'migrationComplete'.tr;
      case MigrationPhase.failed:
        return 'migrationFailed'.tr;
      default:
        return '';
    }
  }
}
