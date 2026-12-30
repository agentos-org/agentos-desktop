import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../app_store_colors.dart';

/// Same corner radius as the explore/featured cards, used for the top-right leaf badge.
const double kCatalogAppCardBorderRadius = 14;

/// Display form of the "installer" label for `NATIVE_INSTALLER`.
enum CatalogInstallerDeliveryBadgeStyle {
  /// Bottom bar / inline pill in lists.
  pill,

  /// Leaf badge flush against the top-right of the card (only [CatalogAppCard]).
  cardCornerLeaf,
}

/// "Installer" label for `NATIVE_INSTALLER` (card / detail / My).
class CatalogInstallerDeliveryBadge extends StatelessWidget {
  const CatalogInstallerDeliveryBadge({
    super.key,
    this.compact = false,
    this.isDark,
    this.style = CatalogInstallerDeliveryBadgeStyle.pill,
  });

  /// Compact style placed alongside the version tag (list rows).
  final bool compact;
  /// Can be passed explicitly when it matches the local theme of the card/list, to avoid inconsistency with the outer [Theme].
  final bool? isDark;
  final CatalogInstallerDeliveryBadgeStyle style;

  @override
  Widget build(BuildContext context) {
    final isDark = this.isDark ??
        Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? AppStoreColors.installerPillBgDark
        : AppStoreColors.installerPillBgLight;
    final fg = isDark
        ? AppStoreColors.installerPillFgDark
        : AppStoreColors.installerPillFgLight;
    final border = isDark
        ? AppStoreColors.installerPillBorderDark
        : AppStoreColors.installerPillBorderLight;

    final label = Text(
      'appsCatalogNativeInstallerBadge'.tr,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: fg,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );

    if (style == CatalogInstallerDeliveryBadgeStyle.cardCornerLeaf) {
      const r = kCatalogAppCardBorderRadius;
      return DecoratedBox(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(r),
            bottomLeft: Radius.circular(r),
          ),
          border: Border(
            left: BorderSide(color: border, width: 1),
            bottom: BorderSide(color: border, width: 1),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 5, 12, 7),
          child: label,
        ),
      );
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 8,
        vertical: compact ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(compact ? 4 : 6),
        border: Border.all(color: border, width: 1),
      ),
      child: label,
    );
  }
}
