import 'package:flutter/material.dart';

// Layout constants shared by the Agent Store detail / version history overlays

/// Light theme: circular back button background opacity
const double kCatalogDetailBackButtonBackgroundOpacityLight = 0.7;

/// Dark theme: circular back button background opacity
const double kCatalogDetailBackButtonBackgroundOpacityDark = 0.7;

Color _catalogDetailBackButtonToneMinLight(Color pageBackground) {
  return Color.lerp(pageBackground, const Color(0xFFC9CDD4), 0.35)!;
}

/// Back button [Material.color].
Color catalogDetailBackButtonMaterialColor(
  Color fill, {
  required Color pageBackground,
  required bool isDark,
}) {
  if (isDark) {
    return fill.withValues(
      alpha: kCatalogDetailBackButtonBackgroundOpacityDark,
    );
  }
  final t = kCatalogDetailBackButtonBackgroundOpacityLight.clamp(0.0, 1.0);
  final toneMin = _catalogDetailBackButtonToneMinLight(pageBackground);
  return Color.lerp(toneMin, fill, t)!;
}

/// Shared round back control for detail / version history / browse / lightbox.
class CatalogDetailNavBackButton extends StatelessWidget {
  const CatalogDetailNavBackButton({
    super.key,
    required this.onTap,
    required this.iconColor,
    required this.pageBackground,
    required this.isDark,
    this.fill = Colors.white,
  });

  final VoidCallback onTap;
  final Color iconColor;
  final Color pageBackground;
  final bool isDark;
  final Color fill;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: catalogDetailBackButtonMaterialColor(
        fill,
        pageBackground: pageBackground,
        isDark: isDark,
      ),
      elevation: 0,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: kCatalogDetailBackButtonSize,
          height: kCatalogDetailBackButtonSize,
          child: Center(
            child: Icon(Icons.arrow_back_ios_new, size: 15, color: iconColor),
          ),
        ),
      ),
    );
  }
}

/// Fixed sidebar width (must match [AppInstallerPage] left navigation).
///
/// Window-level detail overlays align via [Positioned.left] to the main content edge; must match sidebar width.
const double kAppStoreSidebarWidth = 230;

/// Distance of the back button from the left edge of the detail overlay
const double kCatalogDetailBackButtonInset = 12;

/// Diameter of the back button
const double kCatalogDetailBackButtonSize = 32;

/// Horizontal gap between the back button and the body area
const double kCatalogDetailBackToContentGap = 12;

/// Left padding of the detail body
double get kCatalogDetailContentLeftInset =>
    kCatalogDetailBackButtonInset +
    kCatalogDetailBackButtonSize +
    kCatalogDetailBackToContentGap;

const double kCatalogDetailContentRightInset = 24;

const double kCatalogDetailBackButtonTopGap = 10;

/// Gap between the back button and the hero area below
const double kCatalogDetailBackButtonBottomGap = 24;
