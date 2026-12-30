import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../_framework/app_info.dart';
import 'app_store_colors.dart';
import 'controllers/app_installer_controller.dart';
import 'widgets/ellipsis_tooltip_text.dart';

void showAppInstallerOverwriteDialog(
  BuildContext context,
  AppInstallerController ctrl,
  AppInfo existingApp,
) {
  final isNativeInstaller = ctrl.hasPendingCatalogOverwrite
      ? ctrl.pendingCatalogOverwriteIsNativeInstaller
      : existingApp.isNativeInstallerCatalogDelivery;
  final titleKey =
      isNativeInstaller ? 'catalogInstallerExists' : 'appExists';
  final msgKey =
      isNativeInstaller ? 'catalogInstallerExistsMsg' : 'appExistsMsg';

  showDialog(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(titleKey.tr),
      content: Text(msgKey.trParams({'name': existingApp.name})),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            ctrl.clearPendingInstall();
          },
          child: Text('cancel'.tr),
        ),
        TextButton(
          onPressed: () async {
            Navigator.of(context).pop();
            if (ctrl.hasPendingCatalogOverwrite) {
              await ctrl.confirmCatalogOverwriteInstall();
            } else {
              await ctrl.confirmOverwriteInstall();
            }
            if (!context.mounted) return;
            if (ctrl.deferEditDescriptionUntilMyAppsScroll) return;
            final recentApp = ctrl.recentlyInstalledApp;
            if (recentApp != null) {
              ctrl.clearRecentlyInstalledApp();
              if (ctrl.canEditAppDescription(recentApp)) {
                showAppInstallerEditDescriptionDialog(context, ctrl, recentApp, autoFocus: true);
              }
            }
          },
          style: TextButton.styleFrom(foregroundColor: AppStoreColors.primary),
          child: Text('overwriteInstall'.tr),
        ),
      ],
    ),
  );
}

void showAppInstallerEditDescriptionDialog(
  BuildContext context,
  AppInstallerController controller,
  AppInfo app, {
  bool autoFocus = false,
}) {
  final textController = TextEditingController(text: app.description ?? '');
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final dialogBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
  final primaryColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
  final secondaryColor = isDark ? Colors.white70 : const Color(0xFF86868B);
  final inputBg = isDark ? const Color(0xFF1C2022) : Colors.white;
  final inputBorder = isDark ? Colors.white12 : const Color(0xFFE5E5EA);
  final cancelBtnBg = isDark ? Colors.white12 : const Color(0xFFE5E5EA);

  showDialog(
    context: context,
    barrierColor: Colors.black38,
    builder: (context) => Dialog(
      backgroundColor: Colors.transparent,
      child: Container(
        width: 420,
        decoration: BoxDecoration(
          color: dialogBg,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.2),
              blurRadius: 20,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      'editDescription'.tr,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: primaryColor,
                        height: 1.35,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: EllipsisTooltipText(
                      text: app.name,
                      maxLines: 1,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 13,
                        color: secondaryColor,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                decoration: BoxDecoration(
                  color: inputBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: inputBorder),
                ),
                child: TextField(
                  controller: textController,
                  autofocus: autoFocus,
                  maxLines: 3,
                  style: TextStyle(
                    fontSize: 14,
                    color: primaryColor,
                  ),
                  decoration: InputDecoration(
                    hintText: 'enterAppDescription'.tr,
                    hintStyle: TextStyle(
                      color: isDark ? Colors.white38 : const Color(0xFFC7C7CC),
                      fontSize: 14,
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: TextButton.styleFrom(
                        backgroundColor: cancelBtnBg,
                        foregroundColor: primaryColor,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        'cancel'.tr,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextButton(
                      onPressed: () async {
                        final description = textController.text.trim();
                        Navigator.of(context).pop();
                        await controller.updateAppDescription(app.id, description);
                      },
                      style: TextButton.styleFrom(
                        backgroundColor: AppStoreColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        'confirm'.tr,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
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
  );
}

/// Dialog handling after the primary button (install / update / open) on the app store detail page completes
Future<void> handleCatalogDetailPrimary(
  BuildContext context,
  AppInstallerController controller,
) async {
  final needsOverwrite = await controller.runCatalogDetailPrimary();
  if (!context.mounted) return;
  if (needsOverwrite) {
    final existing = controller.pendingExistingApp;
    if (existing != null) {
      showAppInstallerOverwriteDialog(context, controller, existing);
    }
  } else {
    final recent = controller.recentlyInstalledApp;
    if (recent != null) {
      controller.clearRecentlyInstalledApp();
      if (controller.canEditAppDescription(recent)) {
        showAppInstallerEditDescriptionDialog(context, controller, recent, autoFocus: true);
      }
    }
  }
}
