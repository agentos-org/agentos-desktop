import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/apps_catalog/apps_catalog_models.dart';
import '../../../services/apps_catalog/shared/apps_catalog_version_display.dart';
import '../app_store_colors.dart';
import '../data/app_store_category_catalog.dart';
import 'app_store_markdown.dart';
import 'catalog_install_progress_button.dart';
import 'catalog_installer_delivery_badge.dart' show CatalogInstallerDeliveryBadge, CatalogInstallerDeliveryBadgeStyle, kCatalogAppCardBorderRadius;

const double kCatalogAppGridSpacing = 18;

/// Grid row height: top bar content + bottom bar tags/buttons (the middle is filled by a Spacer).
const double kCatalogAppCardHeight = 218;
const double kCatalogAppIconSize = 44;

/// Uniform placeholder of the bottom action area, so "Open" and "Install" are horizontally centered and aligned (must fit the English Install / Update).
const double kCatalogCardActionSlotWidth = 92;
const double kCatalogCardUnsupportedActionSlotWidth = 120;
const double kCatalogCardActionSlotHeight = 46;

/// Target minimum width of a single-column card (slightly small, so 2 columns are kept as far as possible when the window shrinks a little).
const double kCatalogAppMinTileWidth = 280;

/// Card padding (the bottom edge is half of the top edge, so the bottom bar sits closer to the lower edge of the card).
EdgeInsets catalogAppCardPaddingForWidth(double cardWidth) {
  final h = cardWidth < 300 ? 16.0 : 18.0;
  final top = cardWidth < 300 ? 16.0 : 18.0;
  final bottom = 10.0;
  return EdgeInsets.fromLTRB(h, top, h, bottom);
}

/// Distance of the bottom action button from the right edge of the card.
double catalogAppCardActionRightInset(double cardWidth) =>
    cardWidth < 300 ? 10.0 : 12.0;

/// Column count of the app catalog grid: varies between 1 and 4 columns with the width.
int catalogAppGridCrossAxisCount(double width) {
  final count =
      ((width + kCatalogAppGridSpacing) /
              (kCatalogAppMinTileWidth + kCatalogAppGridSpacing))
          .floor();
  return count.clamp(1, 4);
}

/// Breakpoint width at which the explore grid goes from 2 to 3 columns (consistent with [catalogAppGridCrossAxisCount]).
///
/// The smallest `w` satisfying `floor((w + spacing) / (tile + spacing)) >= 3`:
/// `3 * tile + 2 * spacing`.
double get kCatalogAppGridWidthFor3Columns =>
    3 * kCatalogAppMinTileWidth + 2 * kCatalogAppGridSpacing;

/// Featured/explore/category pages: vertical app card (icon, title, description, category and version tags, primary action)
class CatalogAppCard extends StatelessWidget {
  const CatalogAppCard({
    super.key,
    required this.iconUrl,
    required this.app,
    required this.actionKey,
    required this.isBusy,
    required this.catalogAppId,
    required this.onPrimary,
    required this.onOpen,
    required this.onOpenDetail,
    this.categoryLabel,
  });

  final String iconUrl;
  final CatalogRemoteApp app;
  final String actionKey;
  final bool isBusy;
  final String catalogAppId;
  final VoidCallback onPrimary;
  final VoidCallback onOpen;
  final VoidCallback onOpenDetail;
  final String? categoryLabel;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final descColor = isDark ? Colors.white70 : const Color(0xFF6E6E73);

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kCatalogAppCardBorderRadius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.05),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(kCatalogAppCardBorderRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpenDetail,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cardW = constraints.maxWidth;
              final padding = catalogAppCardPaddingForWidth(cardW);
              final actionRight = catalogAppCardActionRightInset(cardW);

              return SizedBox.expand(
                child: Stack(
                  children: [
                    Padding(
                      padding: EdgeInsets.only(
                        left: padding.left,
                        top: padding.top,
                        bottom: padding.bottom,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: EdgeInsets.only(right: padding.right),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _CatalogAppIcon(iconUrl: iconUrl, isDark: isDark),
                                const SizedBox(height: 12),
                                Text(
                                  _catalogCardName(app),
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: titleColor,
                                    letterSpacing: -0.2,
                                    height: 1.2,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 6),
                                AppStoreMarkdownPreview(
                                  data: _catalogCardDescription(app),
                                  textColor: descColor,
                                  maxLines: 2,
                                  fontSize: 13,
                                  lineHeight: 1.35,
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          Padding(
                            padding: EdgeInsets.only(right: actionRight),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    physics: const BouncingScrollPhysics(),
                                    child: Row(
                                      children: [
                                        if (categoryLabel != null) ...[
                                          _TagChip(
                                            label: categoryLabel!,
                                            background: isDark
                                                ? AppStoreColors.categoryPillBgDark
                                                : AppStoreColors.categoryPillBgLight,
                                            foreground: isDark
                                                ? AppStoreColors.categoryPillFgDark
                                                : AppStoreColors.categoryPillFgLight,
                                            border: isDark
                                                ? AppStoreColors.categoryPillBorderDark
                                                : AppStoreColors.categoryPillBorderLight,
                                          ),
                                          const SizedBox(width: 6),
                                        ],
                                        _TagChip(
                                          label: AppsCatalogVersionDisplay.stripLeadingV(
                                            app.version,
                                          ),
                                          background: isDark
                                              ? AppStoreColors.versionPillBgDark
                                              : AppStoreColors.versionPillBgLight,
                                          foreground: isDark
                                              ? AppStoreColors.versionPillFgDark
                                              : AppStoreColors.versionPillFgLight,
                                          border: isDark
                                              ? AppStoreColors.versionPillBorderDark
                                              : AppStoreColors.versionPillBorderLight,
                                          elevation: !isDark,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _CatalogCardActions(
                                  actionKey: actionKey,
                                  catalogAppId: catalogAppId,
                                  isBusy: isBusy,
                                  isDark: isDark,
                                  onPrimary: onPrimary,
                                  onOpen: onOpen,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (app.isNativeInstallerDelivery)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: IgnorePointer(
                          child: CatalogInstallerDeliveryBadge(
                            isDark: isDark,
                            style: CatalogInstallerDeliveryBadgeStyle.cardCornerLeaf,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Fixed 44×44, to avoid being squashed horizontally in a stretching Column.
class _CatalogAppIcon extends StatelessWidget {
  const _CatalogAppIcon({required this.iconUrl, required this.isDark});

  final String iconUrl;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    Widget placeholder() => ColoredBox(
          color: isDark ? Colors.white12 : const Color(0xFFF0F0F5),
          child: Icon(
            Icons.apps,
            color: isDark ? Colors.white38 : Colors.grey,
            size: 24,
          ),
        );

    return SizedBox(
      width: kCatalogAppIconSize,
      height: kCatalogAppIconSize,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: iconUrl.isEmpty
            ? placeholder()
            : Image.network(
                iconUrl,
                width: kCatalogAppIconSize,
                height: kCatalogAppIconSize,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => placeholder(),
              ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({
    required this.label,
    required this.background,
    required this.foreground,
    this.border,
    this.elevation = false,
  });

  final String label;
  final Color background;
  final Color foreground;
  final Color? border;
  final bool elevation;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
        border: border != null ? Border.all(color: border!, width: 1) : null,
        boxShadow: elevation
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
                  blurRadius: 2,
                  offset: const Offset(0, 1),
                ),
              ]
            : null,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: foreground,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

class _CatalogCardActions extends StatelessWidget {
  const _CatalogCardActions({
    required this.actionKey,
    required this.catalogAppId,
    required this.isBusy,
    required this.isDark,
    required this.onPrimary,
    required this.onOpen,
  });

  final String actionKey;
  final String catalogAppId;
  final bool isBusy;
  final bool isDark;
  final VoidCallback onPrimary;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final Widget action;
    if (actionKey == 'unsupported_install') {
      action = Text(
        'appsCatalogUnsupportedInstallShort'.tr,
        textAlign: TextAlign.end,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          height: 1.25,
          color: isDark ? Colors.white54 : const Color(0xFF6E6E73),
        ),
      );
    } else if (actionKey == 'installed') {
      action = CatalogInstallProgressButton(
        label: 'open'.tr,
        isBusy: false,
        onPressed: onOpen,
        layout: CatalogInstallProgressButtonLayout.categoryGrid,
      );
    } else {
      final label = actionKey == 'update' ? 'appUpdateAction'.tr : 'install'.tr;
      action = CatalogInstallProgressButton(
        label: label,
        isBusy: isBusy,
        onPressed: onPrimary,
        layout: CatalogInstallProgressButtonLayout.categoryGrid,
        catalogAppId: catalogAppId,
      );
    }

    final slotWidth = actionKey == 'unsupported_install'
        ? kCatalogCardUnsupportedActionSlotWidth
        : kCatalogCardActionSlotWidth;

    return SizedBox(
      width: slotWidth,
      height: kCatalogCardActionSlotHeight,
      child: Align(
        alignment: Alignment.centerRight,
        child: action,
      ),
    );
  }
}

String _catalogCardName(CatalogRemoteApp app) {
  final locale = Get.locale?.toLanguageTag() ?? 'zh';
  final text = app.nameForLocale(locale);
  return text.isNotEmpty ? text : app.name;
}

String _catalogCardDescription(CatalogRemoteApp app) {
  final locale = Get.locale?.toLanguageTag() ?? 'zh';
  final text = app.descriptionForLocale(locale);
  return text.isNotEmpty ? text : 'noDescription'.tr;
}

/// Resolve the display text of the category an app belongs to from the catalog category list.
String? catalogCategoryLabelForApp(
  String appId,
  List<AppStoreCategoryDef> categories,
) {
  for (final c in categories) {
    if (c.appIds.contains(appId)) return c.displayTitleForLocale();
  }
  return null;
}

/// For explore-style lists: prefer [CatalogRemoteApp.categoryName] on the v2 list item, matching detail metadata.
String? catalogCategoryLabelForRemoteApp(
  CatalogRemoteApp app,
  List<AppStoreCategoryDef> categories,
) {
  final locale = Get.locale?.toLanguageTag() ?? 'zh';
  final fromApi = AppStoreCategoryDef.displayNameForAppCategory(
    categoryName: app.categoryName,
    categories: categories,
    localeCode: locale,
    fallback: '',
  );
  if (fromApi.isNotEmpty) return fromApi;
  return catalogCategoryLabelForApp(app.id, categories);
}

/// Responsive app card grid (1 to 4 columns)
class CatalogAppGrid extends StatelessWidget {
  const CatalogAppGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
  });

  final int itemCount;
  final Widget Function(BuildContext context, int index, int crossAxisCount)
  itemBuilder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cross = catalogAppGridCrossAxisCount(constraints.maxWidth);

        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: itemCount,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cross,
            mainAxisSpacing: kCatalogAppGridSpacing,
            crossAxisSpacing: kCatalogAppGridSpacing,
            mainAxisExtent: kCatalogAppCardHeight,
          ),
          itemBuilder: (context, index) => itemBuilder(context, index, cross),
        );
      },
    );
  }
}
