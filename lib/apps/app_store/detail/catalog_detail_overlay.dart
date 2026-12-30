import 'package:flutter/material.dart';

import '../../../services/apps_catalog/apps_catalog_models.dart';
import '../app_store_colors.dart';
import '../controllers/app_installer_controller.dart';
import '../widgets/catalog_app_card.dart';
import 'catalog_app_version_history_panel.dart';
import 'catalog_detail_view.dart';
import '../widgets/catalog_image_lightbox.dart';

/// Left/right padding of the explore grid (consistent with the CatalogAppGrid wrapper in [AppInstallerPage])
const double kCatalogExploreGridHorizontalPadding = 24;

/// Available width of the explore grid (main content area minus the left/right padding).
double catalogDetailExploreGridWidth(double mainContentWidth) {
  return (mainContentWidth - kCatalogExploreGridHorizontalPadding * 2)
      .clamp(0.0, double.infinity);
}

/// When explore can fit more than 2 columns, use the right half-width details; with <=2 columns it stays full-width.
///
/// [mainContentWidth] is the main content area width to the right of the sidebar (do not use the full-screen MediaQuery).
bool catalogDetailUsesSplitLayout(double mainContentWidth) {
  return catalogAppGridCrossAxisCount(
        catalogDetailExploreGridWidth(mainContentWidth),
      ) >
      2;
}

/// Width of the right detail panel; returns `null` with <=2 columns (fills the main content area).
double? catalogDetailPanelWidthOrNull(double mainContentWidth) {
  if (!catalogDetailUsesSplitLayout(mainContentWidth)) return null;
  return catalogDetailPanelWidth(mainContentWidth);
}

/// Half-width detail width = the grid width at the explore 2->3 column breakpoint, and does not keep widening with the window.
double catalogDetailPanelWidth(double mainContentWidth) {
  final target = kCatalogAppGridWidthFor3Columns;
  return target > mainContentWidth ? mainContentWidth : target;
}

/// Detail overlay: full-width when explore has <=2 columns; with >2 columns it is a right half-width panel, and the left list can still be clicked to switch.
class CatalogDetailOverlay extends StatelessWidget {
  const CatalogDetailOverlay({
    super.key,
    required this.controller,
    required this.app,
    required this.onPrimary,
    required this.coversWindowTitle,
    this.panelWidth,
  });

  final AppInstallerController controller;
  final CatalogRemoteApp app;
  final Future<void> Function() onPrimary;
  final bool coversWindowTitle;

  /// When non-null, shown against the right edge at this width; when `null`, fills the parent (the main content area).
  final double? panelWidth;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? const Color(0xFF22262A)
        : AppStoreColors.mainPanelBgLight;
    final split = panelWidth != null;

    final panel = DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        border: split
            ? Border(
                left: BorderSide(
                  color: isDark ? Colors.white12 : const Color(0xFFD8DDE6),
                ),
              )
            : null,
        boxShadow: split
            ? [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: isDark ? 0.45 : 0.12,
                  ),
                  blurRadius: 20,
                  offset: const Offset(-6, 0),
                ),
              ]
            : null,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CatalogDetailView(
            key: ValueKey<String>(app.id),
            controller: controller,
            app: app,
            onPrimary: onPrimary,
            coversWindowTitle: coversWindowTitle,
          ),
          CatalogAppVersionHistoryPanel(controller: controller),
          CatalogImageLightboxPanel(controller: controller),
        ],
      ),
    );

    if (!split) return panel;

    // Occupies only the right half-width; the blank area does not take part in hit testing, so the left list stays interactive.
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 0,
          right: 0,
          bottom: 0,
          width: panelWidth,
          child: panel,
        ),
      ],
    );
  }
}
