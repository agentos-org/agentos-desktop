import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../app_store_colors.dart';
import 'catalog_install_progress_button.dart';

/// Action area of a "My apps" list row: open; optional update (download icon / ring progress); optional uninstall.
class MyAppListActionButton extends StatelessWidget {
  const MyAppListActionButton({
    super.key,
    required this.onOpen,
    this.onUpdate,
    this.updateCatalogAppId,
    this.isUpdateBusy = false,
    this.onUninstall,
  });

  final VoidCallback onOpen;
  final VoidCallback? onUpdate;
  final String? updateCatalogAppId;
  final bool isUpdateBusy;
  final VoidCallback? onUninstall;

  static const double _height = 42;
  static const double _sideActionWidth = 42;
  static const BorderRadius _radius = BorderRadius.all(Radius.circular(8));

  static const TextStyle _openLabelStyle = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w600,
    color: Colors.white,
  );

  @override
  Widget build(BuildContext context) {
    final hasUpdate = onUpdate != null;
    final hasUninstall = onUninstall != null;
    if (!hasUpdate && !hasUninstall) {
      return _OpenOnlyButton(onOpen: onOpen);
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final trailingBg = isDark ? const Color(0xFF3A3A3C) : Colors.white;

    BorderRadius segmentRadius({required bool leading, required bool trailing}) {
      if (leading && trailing) return _radius;
      if (leading) {
        return const BorderRadius.horizontal(left: Radius.circular(8));
      }
      if (trailing) {
        return const BorderRadius.horizontal(right: Radius.circular(8));
      }
      return BorderRadius.zero;
    }

    final trailingSlots = <String>[
      if (hasUpdate) 'update',
      if (hasUninstall) 'uninstall',
    ];
    final lastSlot = trailingSlots.isEmpty ? null : trailingSlots.last;

    Widget sideCell({
      required Widget child,
      required VoidCallback? onTap,
      required String slot,
      required String tooltip,
    }) {
      final trailing = lastSlot == slot;
      return Tooltip(
        message: tooltip,
        child: Material(
          color: trailingBg,
          borderRadius: segmentRadius(leading: false, trailing: trailing),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: _sideActionWidth,
              height: _height,
              child: Center(child: child),
            ),
          ),
        ),
      );
    }

    Widget groupDivider() {
      return const ColoredBox(
        color: AppStoreColors.primary,
        child: SizedBox(width: 1),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: AppStoreColors.primary, width: 1),
        borderRadius: _radius,
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: AppStoreColors.primary,
              borderRadius: segmentRadius(leading: true, trailing: false),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onOpen,
                child: Container(
                  height: _height,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.center,
                  child: Text('open'.tr, style: _openLabelStyle),
                ),
              ),
            ),
            if (trailingSlots.isNotEmpty) groupDivider(),
            if (hasUpdate)
              sideCell(
                slot: 'update',
                tooltip: 'appUpdateAction'.tr,
                onTap: isUpdateBusy ? null : onUpdate,
                child: isUpdateBusy && updateCatalogAppId != null
                    ? CatalogPausableProgressRing(
                        catalogAppId: updateCatalogAppId!,
                        size: 20,
                      )
                    : Icon(
                        Icons.download_outlined,
                        size: 20,
                        color: AppStoreColors.primary,
                      ),
              ),
            if (hasUpdate && hasUninstall) groupDivider(),
            if (hasUninstall)
              sideCell(
                slot: 'uninstall',
                tooltip: 'uninstall'.tr,
                onTap: onUninstall,
                child: const Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: AppStoreColors.destructive,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Cannot be uninstalled and has no update: the whole block is the brand red "Open"
class _OpenOnlyButton extends StatelessWidget {
  const _OpenOnlyButton({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppStoreColors.primary,
      borderRadius: MyAppListActionButton._radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Container(
          height: MyAppListActionButton._height,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          child: Text('open'.tr, style: MyAppListActionButton._openLabelStyle),
        ),
      ),
    );
  }
}
