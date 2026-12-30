import 'package:flutter/material.dart';

/// Agent Store UI palette: brand red (matching the logo) + system blue (open) + destructive red (uninstall)
abstract final class AppStoreColors {
  AppStoreColors._();

  /// Light main panel background (aligned with nearby transfer content `#F2F2F7`; sidebar `#F5F5F7`)
  static const Color mainPanelBgLight = Color(0xFFF2F2F7);

  /// Categories page dividers (jump grid, section separators; light)
  static const Color categoryDividerLight = Color(0xFFE0E0E5);

  /// Brand primary color (sidebar selection, install/update, badges, etc.)
  static const Color primary = Color(0xFFE02020);

  /// On a light background: sidebar selected-state text/icon
  static const Color primaryDeep = Color(0xFF9E1616);

  /// Light sidebar: selected row background and outline
  static const Color rowSelectedFillLight = Color(0xFFFDECEC);
  static const Color rowSelectedBorderLight = Color(0xFFF5C2C2);

  /// Dark sidebar: selected-state primary color
  static const Color primaryLight = Color(0xFFFF7070);

  /// Link-style actions such as "Open" (system blue, distinct from brand red and uninstall red)
  static const Color actionOpen = Color(0xFF007AFF);
  static const Color actionOpenDark = Color(0xFF0A84FF);

  /// Text links on the detail page (version history, more/collapse, etc.; brand red)
  static const Color actionLink = primary;
  static const Color actionLinkDark = primaryLight;

  /// Destructive actions such as uninstall and delete
  static const Color destructive = Color(0xFFFF3B30);

  /// Detail hero / card: category pill
  static const Color categoryPillBgLight = Color(0xFFFDECEC);
  static const Color categoryPillFgLight = Color(0xFF7A1414);
  static const Color categoryPillBorderLight = Color(0xFFF0B4B4);
  /// Dark: semi-transparent brand red background + light text, avoiding red-on-red text and keeping it distinct from the solid primary button
  static const Color categoryPillBgDark = Color(0x33E02020);
  static const Color categoryPillFgDark = Color(0xFFE8EAED);
  static const Color categoryPillBorderDark = Color(0x4DE02020);

  /// Detail hero / card: version pill (white background + outline, distinct from the gray page background)
  static const Color versionPillBgLight = Color(0xFFFFFFFF);
  static const Color versionPillFgLight = Color(0xFF374151);
  static const Color versionPillBorderLight = Color(0xFFC9CDD4);
  static const Color versionPillBgDark = Color(0xFF2A2E32);
  static const Color versionPillFgDark = Color(0xFFE5E7EB);
  static const Color versionPillBorderDark = Color(0xFF52565C);

  /// Native installer (dmg/exe) marker pill: light gold background + gold outline
  static const Color installerPillBgLight = Color(0xFFF5E8C8);
  static const Color installerPillFgLight = Color(0xFF7A5C16);
  static const Color installerPillBorderLight = Color(0xFFE8C547);
  /// Dark: same level as the category/version pills (semi-transparent background + faint outline, avoiding a conspicuous bright gold edge)
  static const Color installerPillBgDark = Color(0x33C9A84A);
  static const Color installerPillFgDark = Color(0xFFE8EAED);
  static const Color installerPillBorderDark = Color(0x4DC9A84A);

  /// Outline around launchpad / dock icons (the old gold ring, kept for other entry points)
  static const Color installerIconRingLight = Color(0xFFD4AF37);
  static const Color installerIconRingDark = Color(0xFFE8C547);
  /// Diagonal color band at the bottom-right of the installer icon (modeled on a download corner badge)
  static const Color installerCornerRibbon = Color(0xFFE39B1A);

  /// Left/right arrows of the detail preview carousel
  static const Color carouselNavBgLight = Color(0xEBFFFFFF);
  static const Color carouselNavFgLight = Color(0xFF6B7280);
  static const Color carouselNavBgDark = Color(0xFF3A3A3C);
  static const Color carouselNavFgDark = Color(0xFFE5E7EB);
  static const Color carouselNavBorderDark = Color(0xFF52565C);

  static Color actionOpenFor(Brightness brightness) =>
      brightness == Brightness.dark ? actionOpenDark : actionOpen;

  /// Section divider on the detail page (light #F3F4F6 / dark white12)
  static const Color sectionDividerLight = Color(0xFFF3F4F6);
  static const Color sectionDividerDark = Color(0x1FFFFFFF);
  static const double sectionDividerThickness = 1.5;
  static const double markdownHrThickness = 1.0;

  static Color sectionDividerFor(Brightness brightness) =>
      brightness == Brightness.dark ? sectionDividerDark : sectionDividerLight;

  static Color actionLinkFor(Brightness brightness) =>
      brightness == Brightness.dark ? actionLinkDark : actionLink;
}
