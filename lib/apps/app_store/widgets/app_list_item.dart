import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/apps_catalog/shared/apps_catalog_version_display.dart';
import '../../_framework/app_info.dart';
import '../app_store_colors.dart';
import 'catalog_installer_delivery_badge.dart';
import 'my_app_list_action_button.dart';

/// App list item
class AppListItem extends StatelessWidget {
  final AppInfo app;
  final VoidCallback onOpen;
  final VoidCallback? onCardTap;
  final VoidCallback? onUninstall; // null for built-in apps
  final VoidCallback? onEditDescription; // Edit description callback, null for built-in apps
  /// Override the displayed name (such as text resolved by locale); when empty, [AppInfo.nameForLocale] is used.
  final String? displayName;
  /// Override the displayed description (such as text resolved by locale); when empty, [AppInfo.descriptionForLocale] is used.
  final String? displayDescription;
  final bool showDelistedBadge;
  final bool showNativeInstallerBadge;
  final bool showNewVersionBadge;
  final VoidCallback? onUpdate;
  final String? updateCatalogAppId;
  final bool isUpdateBusy;
  /// Session cache path used when the sandbox icon has been deleted after an overwrite update uninstalls.
  final String? installSessionIconPath;
  /// Fall back to the catalog CDN when the local icon is unavailable.
  final String? fallbackIconUrl;
  /// Bumped when `icon.png` is replaced in place so [Image.file] rebuilds past the path-keyed cache.
  final int localIconRevision;

  const AppListItem({
    super.key,
    required this.app,
    required this.onOpen,
    this.onCardTap,
    this.onUninstall,
    this.onEditDescription,
    this.displayName,
    this.displayDescription,
    this.showDelistedBadge = false,
    this.showNativeInstallerBadge = false,
    this.showNewVersionBadge = false,
    this.onUpdate,
    this.updateCatalogAppId,
    this.isUpdateBusy = false,
    this.installSessionIconPath,
    this.fallbackIconUrl,
    this.localIconRevision = 0,
  });
  
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final versionTagBg = isDark ? Colors.white12 : const Color(0xFFF0F0F5);
    final versionTagColor = isDark ? Colors.white70 : const Color(0xFF86868B);
    final nameText = () {
      final override = displayName?.trim();
      if (override != null && override.isNotEmpty) return override;
      final localized = app.nameForLocale().trim();
      return localized.isNotEmpty ? localized : app.name;
    }();
    final descriptionText = (displayDescription?.trim().isNotEmpty == true)
        ? displayDescription!.trim()
        : app.descriptionForLocale();
    final hasDescription = descriptionText.isNotEmpty;
    final descColor = isDark
        ? (hasDescription ? Colors.white70 : Colors.white54)
        : (hasDescription ? const Color(0xFF6E6E73) : const Color(0xFFAEAEB2));
    final iconColor = isDark ? Colors.white70 : const Color(0xFF86868B);

    const cardRadius = BorderRadius.all(Radius.circular(14));

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        borderRadius: cardRadius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: cardColor,
        borderRadius: cardRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onCardTap,
          borderRadius: cardRadius,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                _buildAppIcon(),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: _EllipsisTooltipText(
                              text: nameText,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: titleColor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: versionTagBg,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              app.version != null
                                  ? AppsCatalogVersionDisplay.stripLeadingV(app.version!)
                                  : 'unknownVersion'.tr,
                              style: TextStyle(
                                fontSize: 11,
                                color: versionTagColor,
                              ),
                            ),
                          ),
                          if (showNativeInstallerBadge) ...[
                            const SizedBox(width: 8),
                            const CatalogInstallerDeliveryBadge(compact: true),
                          ],
                          if (showDelistedBadge) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0x33FF9500)
                                    : const Color(0xFFFFEFD5),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'appsCatalogDelistedBadge'.tr,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isDark ? const Color(0xFFFFCC00) : const Color(0xFFB45309),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                          if (showNewVersionBadge) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                border: Border.all(color: AppStoreColors.primary, width: 1),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'appsCatalogNewVersionBadge'.tr,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  height: 1.35,
                                  color: AppStoreColors.primary,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Flexible(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    hasDescription
                                        ? descriptionText
                                        : 'noDescription'.tr,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: descColor,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (onEditDescription != null) ...[
                                  const SizedBox(width: 4),
                                  InkWell(
                                    onTap: onEditDescription,
                                    borderRadius: BorderRadius.circular(4),
                                    child: Padding(
                                      padding: const EdgeInsets.all(4),
                                      child: Icon(
                                        Icons.edit_outlined,
                                        size: 14,
                                        color: iconColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                MyAppListActionButton(
                  onOpen: onOpen,
                  onUpdate: onUpdate,
                  updateCatalogAppId: updateCatalogAppId,
                  isUpdateBusy: isUpdateBusy,
                  onUninstall: onUninstall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
  
  Widget _buildAppIcon() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: _AppListItemIconResolver(
        primaryPath: app.imagePath,
        sessionPath: installSessionIconPath,
        networkUrl: fallbackIconUrl,
        localIconRevision: localIconRevision,
        size: 48,
        placeholder: _buildPlaceholderIcon(),
      ),
    );
  }
  
  Widget _buildPlaceholderIcon() {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: app.iconBackground,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        app.icon ?? Icons.apps,
        color: app.iconColor,
        size: 28,
      ),
    );
  }
}

class _AppListItemIconResolver extends StatelessWidget {
  const _AppListItemIconResolver({
    required this.primaryPath,
    required this.sessionPath,
    required this.networkUrl,
    required this.localIconRevision,
    required this.size,
    required this.placeholder,
  });

  final String? primaryPath;
  final String? sessionPath;
  final String? networkUrl;
  final int localIconRevision;
  final double size;
  final Widget placeholder;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: _resolveIconPath(),
      builder: (context, snapshot) {
        final resolved = snapshot.data;
        if (resolved != null && resolved.startsWith('http')) {
          final url = resolved;
          return Image.network(
            url,
            key: ValueKey('net-$url-$localIconRevision'),
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => placeholder,
          );
        }
        if (resolved != null) {
          return Image.file(
            File(resolved),
            key: ValueKey('file-$resolved-$localIconRevision'),
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => placeholder,
          );
        }
        return placeholder;
      },
    );
  }

  Future<String?> _resolveIconPath() async {
    for (final candidate in [primaryPath, sessionPath]) {
      if (candidate == null || candidate.isEmpty) continue;
      if (await File(candidate).exists()) return candidate;
    }
    final url = networkUrl?.trim() ?? '';
    if (url.isNotEmpty) return url;
    return null;
  }
}

class _EllipsisTooltipText extends StatefulWidget {
  const _EllipsisTooltipText({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_EllipsisTooltipText> createState() => _EllipsisTooltipTextState();
}

class _EllipsisTooltipTextState extends State<_EllipsisTooltipText> {
  bool _overflows = false;

  bool _textOverflows(double maxWidth, TextDirection direction) {
    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      maxLines: 1,
      textDirection: direction,
    )..layout(maxWidth: maxWidth);
    return painter.didExceedMaxLines || painter.width > maxWidth + 0.5;
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        var overflows = _overflows;
        if (maxWidth.isFinite && maxWidth > 0) {
          overflows = _textOverflows(maxWidth, direction);
          if (overflows != _overflows) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && overflows != _overflows) {
                setState(() => _overflows = overflows);
              }
            });
          }
        }
        final label = Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: widget.style,
        );
        if (!overflows) return label;
        return Tooltip(
          message: widget.text,
          waitDuration: const Duration(milliseconds: 450),
          child: label,
        );
      },
    );
  }
}
