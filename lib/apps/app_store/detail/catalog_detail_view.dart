import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../services/apps_catalog/apps_catalog_models.dart';
import '../../../services/apps_catalog/apps_catalog_api_client.dart';
import '../../../services/apps_catalog/shared/apps_catalog_desktop_requirements.dart';
import '../../../services/apps_catalog/shared/apps_catalog_version_display.dart';
import '../../_framework/app_info.dart';
import '../app_store_colors.dart';
import '../controllers/app_installer_controller.dart';
import '../data/app_store_category_catalog.dart';
import '../widgets/catalog_image_lightbox.dart';
import '../widgets/catalog_install_progress_button.dart';
import '../widgets/collapsible_release_notes.dart';
import '../widgets/catalog_detail_layout.dart';

/// Single frame of the detail preview: prefer [networkUrl], fall back to [fallbackFilePath] on failure, then [logoFilePath]/[logoNetworkUrl].
class _CatalogDetailPreviewSlide {
  const _CatalogDetailPreviewSlide.file(this.fallbackFilePath, {this.logoCentered = false})
      : networkUrl = null,
        logoFilePath = null,
        logoNetworkUrl = null;

  const _CatalogDetailPreviewSlide.network(
    String url, {
    this.fallbackFilePath,
    this.logoFilePath,
    this.logoNetworkUrl,
    this.logoCentered = false,
  }) : networkUrl = url;

  const _CatalogDetailPreviewSlide.logo({
    this.logoFilePath,
    this.logoNetworkUrl,
    this.logoCentered = true,
  })  : networkUrl = null,
        fallbackFilePath = null;

  final String? networkUrl;
  final String? fallbackFilePath;
  final String? logoFilePath;
  final String? logoNetworkUrl;
  final bool logoCentered;

  bool get openableInLightbox =>
      !logoCentered &&
      ((networkUrl != null && networkUrl!.isNotEmpty) ||
          (fallbackFilePath != null && fallbackFilePath!.isNotEmpty));

  CatalogLightboxImage? get lightboxImage {
    if (!openableInLightbox) return null;
    if (networkUrl != null && networkUrl!.isNotEmpty) {
      return CatalogLightboxImage.network(networkUrl!);
    }
    return CatalogLightboxImage.file(fallbackFilePath!);
  }
}

String? _localScreenshotAt(List<String> paths, int index) {
  if (paths.isEmpty) return null;
  if (index < paths.length) return paths[index];
  return paths.first;
}

List<String> _catalogDetailPreviewNetworkUrls(
  CatalogRemoteApp app,
  CatalogAppDetailData? data,
) {
  final keys = <String>[];
  if (data != null) {
    keys.addAll(data.previewAssetKeys);
  }
  final urls = <String>[];
  for (final k in keys) {
    final u = AppsCatalogApiClient.assetUrl(k);
    if (u.isNotEmpty && !urls.contains(u)) urls.add(u);
  }
  return urls;
}

List<_CatalogDetailPreviewSlide> _myAppsLocalFirstSlides({
  required List<String> localPaths,
  String? logoFile,
  String? logoNetwork,
}) {
  if (localPaths.isNotEmpty) {
    return [for (final p in localPaths) _CatalogDetailPreviewSlide.file(p)];
  }
  if (logoFile != null && logoFile.isNotEmpty) {
    return [_CatalogDetailPreviewSlide.logo(logoFilePath: logoFile)];
  }
  if (logoNetwork != null && logoNetwork.isNotEmpty) {
    return [_CatalogDetailPreviewSlide.logo(logoNetworkUrl: logoNetwork)];
  }
  return const [];
}

Future<List<_CatalogDetailPreviewSlide>> _resolveCatalogDetailPreviewSlides({
  required AppInstallerController controller,
  required CatalogRemoteApp app,
  CatalogAppDetailData? data,
}) async {
  final local = controller.localAppForCatalogDetail(app);
  final localPaths = local != null
      ? await controller.resolveLocalScreenshotPaths(local)
      : <String>[];

  String? logoFile;
  if (local != null) {
    logoFile = await controller.resolveDetailSandboxIconPath(local);
  }
  final iconKey = data?.iconAssetKey ?? app.iconAssetKey;
  final logoNetworkUrl = AppsCatalogApiClient.assetUrl(iconKey);
  final logoNetwork =
      logoNetworkUrl.isNotEmpty ? logoNetworkUrl : null;

  final urls = _catalogDetailPreviewNetworkUrls(app, data);
  final fromMyApps =
      controller.catalogDetailOpenedFrom.value == AppManagerSection.myApps;

  // "My" / delisted: local screenshots / logo first; switch to network images once the detail API returns preview while listed.
  if (fromMyApps &&
      (urls.isEmpty || controller.catalogDetailIsDelistedFromMy())) {
    return _myAppsLocalFirstSlides(
      localPaths: localPaths,
      logoFile: logoFile,
      logoNetwork: logoNetwork,
    );
  }

  if (urls.isNotEmpty) {
    return [
      for (var i = 0; i < urls.length; i++)
        _CatalogDetailPreviewSlide.network(
          urls[i],
          fallbackFilePath: _localScreenshotAt(localPaths, i),
          logoFilePath: logoFile,
          logoNetworkUrl: logoNetwork,
        ),
    ];
  }

  if (localPaths.isNotEmpty) {
    return [for (final p in localPaths) _CatalogDetailPreviewSlide.file(p)];
  }

  if (logoFile != null && logoFile.isNotEmpty) {
    return [_CatalogDetailPreviewSlide.logo(logoFilePath: logoFile)];
  }
  if (logoNetwork != null) {
    return [
      _CatalogDetailPreviewSlide.logo(logoNetworkUrl: logoNetwork),
    ];
  }

  return const [];
}

List<CatalogLightboxImage> _lightboxImagesFromSlides(
  List<_CatalogDetailPreviewSlide> slides,
) {
  return [
    for (final slide in slides)
      if (slide.lightboxImage != null) slide.lightboxImage!,
  ];
}

/// Carousel image: request the network image first, then [errorBuilder] tries the local cache, and finally the logo.
class _NetworkFirstPreviewImage extends StatelessWidget {
  const _NetworkFirstPreviewImage({
    required this.slide,
    required this.isDark,
  });

  final _CatalogDetailPreviewSlide slide;
  final bool isDark;

  Widget _logoPlaceholder() {
    return Center(
      child: Icon(
        Icons.photo_outlined,
        size: 48,
        color: isDark ? Colors.white24 : const Color(0xFFD1D5DB),
      ),
    );
  }

  Widget _wrapLogo(Widget child) {
    if (!slide.logoCentered) return child;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 220, maxWidth: 280),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: child,
        ),
      ),
    );
  }

  Widget _buildLogo() {
    final file = slide.logoFilePath?.trim();
    if (file != null && file.isNotEmpty) {
      return _wrapLogo(
        Image.file(
          File(file),
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, __, ___) => _logoPlaceholder(),
        ),
      );
    }
    final url = slide.logoNetworkUrl?.trim();
    if (url != null && url.isNotEmpty) {
      return _wrapLogo(
        Image.network(
          url,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, __, ___) => _logoPlaceholder(),
        ),
      );
    }
    return _logoPlaceholder();
  }

  Widget _buildLocalFile(String path) {
    return Image.file(
      File(path),
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) =>
          slide.logoCentered ? _buildLogo() : _logoPlaceholder(),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (slide.logoCentered &&
        slide.networkUrl == null &&
        slide.fallbackFilePath == null) {
      return _buildLogo();
    }

    final localOnly = slide.fallbackFilePath?.trim();
    if (slide.networkUrl == null || slide.networkUrl!.isEmpty) {
      if (localOnly != null && localOnly.isNotEmpty) {
        return slide.logoCentered
            ? _wrapLogo(_buildLocalFile(localOnly))
            : _buildLocalFile(localOnly);
      }
      return _buildLogo();
    }

    return Image.network(
      slide.networkUrl!,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: isDark ? Colors.white38 : const Color(0xFF9CA3AF),
            ),
          ),
        );
      },
      errorBuilder: (_, __, ___) {
        if (localOnly != null && localOnly.isNotEmpty) {
          return _buildLocalFile(localOnly);
        }
        return slide.logoCentered ? _buildLogo() : _logoPlaceholder();
      },
    );
  }
}

void _openCatalogDetailLightbox({
  required AppInstallerController controller,
  required CatalogRemoteApp app,
  CatalogAppDetailData? data,
  required List<_CatalogDetailPreviewSlide> slides,
  int initialIndex = 0,
}) {
  final images = _lightboxImagesFromSlides(slides);
  if (images.isEmpty) return;
  var index = initialIndex;
  if (index >= slides.length) index = 0;
  final preferred = slides[index];
  if (preferred.openableInLightbox) {
    final found = images.indexWhere((e) {
      if (preferred.networkUrl != null &&
          preferred.networkUrl!.isNotEmpty &&
          e.url == preferred.networkUrl) {
        return true;
      }
      return preferred.fallbackFilePath != null &&
          e.filePath == preferred.fallbackFilePath;
    });
    if (found >= 0) index = found;
  }
  final locale = Get.locale?.toLanguageTag() ?? 'zh';
  final appName = () {
    final fromDetail = data?.nameForLocale(locale).trim() ?? '';
    if (fromDetail.isNotEmpty) return fromDetail;
    final fromApp = app.nameForLocale(locale).trim();
    if (fromApp.isNotEmpty) return fromApp;
    return data?.name ?? app.name;
  }();
  controller.openCatalogLightbox(
    images: images,
    appName: appName,
    initialIndex: index,
  );
}

/// Platform publish time for catalog detail (used for "x days ago" and metadata).
String? _resolveCatalogPlatformReleasedAt(CatalogAppDetailData? data) {
  final released = data?.platformReleasedAt?.trim();
  if (released != null && released.isNotEmpty) return released;
  return null;
}

/// Release time: the store details prefer the platform `lastApprovedAt`; otherwise the `updatedAt` cached in `app.json` (delisted/offline).
String? _resolveDetailReleasedAtForDisplay(
  CatalogAppDetailData? data, {
  required bool bottomFromLocal,
}) {
  if (!bottomFromLocal) {
    final platform = _resolveCatalogPlatformReleasedAt(data);
    if (platform != null) return platform;
  }
  final cached = data?.updatedAt.trim();
  return (cached != null && cached.isNotEmpty) ? cached : null;
}

/// Release time of the latest version (used for "x days ago")
String? _resolveLatestVersionUpdatedAt(
  CatalogAppDetailData? data,
  CatalogRemoteApp app,
) {
  final platformReleased = _resolveCatalogPlatformReleasedAt(data);
  if (platformReleased != null) return platformReleased;
  final latestVer = data?.latestVersion ?? app.version;
  if (data != null && data.versions.isNotEmpty) {
    for (final v in data.versions) {
      if (v.version == latestVer) return v.createdAt;
    }
    return data.versions.first.createdAt;
  }
  return null;
}

String _formatRelativeUpdateTime(String? iso) {
  if (iso == null || iso.trim().isEmpty) return '';
  try {
    final dt = DateTime.parse(iso).toLocal();
    final diff = DateTime.now().difference(dt);
    if (diff.inDays >= 28) {
      final months = (diff.inDays / 30).floor().clamp(1, 999);
      return 'appsDetailUpdatedMonthsAgo'.trParams({'months': '$months'});
    }
    if (diff.inDays >= 1) {
      return 'appsDetailUpdatedDaysAgo'.trParams({'days': '${diff.inDays}'});
    }
    if (diff.inHours >= 1) {
      return 'appsDetailUpdatedHoursAgo'.trParams({'hours': '${diff.inHours}'});
    }
    return 'appsDetailUpdatedJustNow'.tr;
  } catch (_) {
    return _formatCatalogYmd(iso);
  }
}

/// Release notes of the latest version (matched against [CatalogAppDetailData.latestVersion] first)
String? _resolveLatestReleaseNotes(
  CatalogAppDetailData? data,
  CatalogRemoteApp app,
) {
  final latestVer = data?.latestVersion ?? app.version;
  if (data != null && data.versions.isNotEmpty) {
    for (final v in data.versions) {
      if (v.version == latestVer) {
        final notes = v.releaseNotes.trim();
        if (notes.isNotEmpty) return notes;
      }
    }
    final first = data.versions.first.releaseNotes.trim();
    if (first.isNotEmpty) return first;
  }
  final fromApp = app.releaseNotes?.trim();
  if (fromApp != null && fromApp.isNotEmpty) return fromApp;
  return null;
}

/// Detail "Platforms": show only the names of supported platforms, comma-separated on a single line.
String _formatSupportedPlatforms(List<String> platformLabels) {
  final seen = <String>{};
  final unique = <String>[];
  for (final label in platformLabels) {
    final key = label.trim().toLowerCase();
    if (key.isEmpty || !seen.add(key)) continue;
    unique.add(label.trim());
  }
  return unique.join(', ');
}

/// Detail page date: year-month-day + hour:minute
String _formatCatalogDateTime(String? iso) {
  if (iso == null || iso.trim().isEmpty) return '—';
  try {
    return DateFormat('yyyy-MM-dd HH:mm').format(DateTime.parse(iso).toLocal());
  } catch (_) {
    final s = iso.trim();
    if (s.length >= 16) return s.substring(0, 16).replaceFirst('T', ' ');
    if (s.length >= 10) return s.substring(0, 10);
    return s;
  }
}

/// Detail page date: show only year-month-day
String _formatCatalogYmd(String? iso) {
  if (iso == null || iso.trim().isEmpty) return '—';
  try {
    return DateFormat('yyyy-MM-dd').format(DateTime.parse(iso).toLocal());
  } catch (_) {
    final s = iso.trim();
    return s.length >= 10 ? s.substring(0, 10) : s;
  }
}

/// Agent Store app details: a full-page overlay, laid out after the macOS App Store / Web AppPreview.
class CatalogDetailView extends StatelessWidget {
  const CatalogDetailView({
    super.key,
    required this.controller,
    required this.app,
    required this.onPrimary,
    this.coversWindowTitle = false,
  });

  final AppInstallerController controller;
  final CatalogRemoteApp app;
  final Future<void> Function() onPrimary;

  /// When true, the top bar has the same height/color as the window title bar and sits above the "Agent Store" title
  final bool coversWindowTitle;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? const Color(0xFF22262A)
        : AppStoreColors.mainPanelBgLight;
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final secondary = isDark ? Colors.white70 : const Color(0xFF6B7280);
    final cardBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;

    return ColoredBox(
      color: bg,
      child: Obx(() {
        controller.catalogDetailLoading.value;
        controller.catalogStoreStatuses.length;
        final data = controller.catalogDetailData.value;
        final loading = controller.catalogDetailLoading.value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: bg,
              child: Padding(
                padding: EdgeInsets.only(
                  top: coversWindowTitle
                      ? kCatalogDetailBackButtonTopGap
                      : 8,
                  bottom: kCatalogDetailBackButtonBottomGap,
                ),
                child: _DetailNavBar(
                  controller: controller,
                  titleColor: titleColor,
                  isDark: isDark,
                  pageBackground: bg,
                  buttonBackground: cardBg,
                ),
              ),
            ),
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: _DetailHeroHeader(
                      controller: controller,
                      app: app,
                      data: data,
                      titleColor: titleColor,
                      secondary: secondary,
                      isDark: isDark,
                      onPrimary: onPrimary,
                    ),
                  ),
                  if (loading &&
                      data == null &&
                      controller.catalogDetailLocalApp.value == null)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 48),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        kCatalogDetailContentLeftInset,
                        0,
                        kCatalogDetailContentRightInset,
                        32,
                      ),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate([
                          _CatalogUnsupportedInstallBanner(
                            controller: controller,
                            app: app,
                            data: data,
                            isDark: isDark,
                          ),
                          _CatalogDetailFormerNameBanner(
                            controller: controller,
                            app: app,
                            data: data,
                            isDark: isDark,
                          ),
                          _PreviewCarousel(
                            controller: controller,
                            appName: () {
                              final locale =
                                  Get.locale?.toLanguageTag() ?? 'zh';
                              final display = app
                                  .nameForLocale(locale)
                                  .trim();
                              return display.isNotEmpty
                                  ? display
                                  : app.name;
                            }(),
                            data: data,
                            app: app,
                            isDark: isDark,
                          ),
                          const SizedBox(height: 20),
                          _MainInfoCard(
                            controller: controller,
                            app: app,
                            data: data,
                            cardBg: cardBg,
                            titleColor: titleColor,
                            secondary: secondary,
                            isDark: isDark,
                            onVersionHistoryTap:
                                controller.catalogDetailBottomUsesLocalMetadata()
                                ? null
                                : controller.openCatalogVersionHistory,
                          ),
                        ]),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      }),
    );
  }
}

/// Detail top bar: round back button
class _DetailNavBar extends StatelessWidget {
  const _DetailNavBar({
    required this.controller,
    required this.titleColor,
    required this.isDark,
    required this.pageBackground,
    required this.buttonBackground,
  });

  final AppInstallerController controller;
  final Color titleColor;
  final bool isDark;
  final Color pageBackground;
  final Color buttonBackground;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(left: kCatalogDetailBackButtonInset),
        child: CatalogDetailNavBackButton(
          onTap: controller.closeCatalogDetail,
          iconColor: titleColor,
          pageBackground: pageBackground,
          isDark: isDark,
          fill: buttonBackground,
        ),
      ),
    );
  }
}

/// Category / version pill labels in the hero area
class _DetailMetaPill extends StatelessWidget {
  const _DetailMetaPill({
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: border != null ? Border.all(color: border!, width: 1) : null,
        boxShadow: elevation
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ]
            : null,
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: foreground,
          height: 1.2,
        ),
      ),
    );
  }
}

/// Icon/name/summary + install button
class _DetailHeroHeader extends StatelessWidget {
  const _DetailHeroHeader({
    required this.controller,
    required this.app,
    required this.data,
    required this.titleColor,
    required this.secondary,
    required this.isDark,
    required this.onPrimary,
  });

  final AppInstallerController controller;
  final CatalogRemoteApp app;
  final CatalogAppDetailData? data;
  final Color titleColor;
  final Color secondary;
  final bool isDark;
  final Future<void> Function() onPrimary;

  @override
  Widget build(BuildContext context) {
    final iconUrl = AppsCatalogApiClient.catalogIconUrl(app);
    final displayName = controller.catalogDetailCatalogDisplayName(
      app,
      data: data,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        kCatalogDetailContentLeftInset,
        4,
        kCatalogDetailContentRightInset,
        16,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _AppIconTile(
            app: app,
            data: data,
            iconUrl: iconUrl,
            controller: controller,
            isDark: isDark,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -0.4,
                    height: 1.2,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 8),
                Obx(() {
                  controller.installedApps.length;
                  controller.bundledApps.length;
                  controller.catalogCategories.length;
                  controller.catalogDetailHeroCategoryRaw.value;
                  final category = controller.catalogDetailHeroCategoryName(
                    app,
                    data: data,
                  );
                  final version = controller.catalogDetailHeroVersionLabel(
                    app,
                    data: data,
                  );
                  return Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (category.isNotEmpty)
                        _DetailMetaPill(
                          label: category,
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
                      _DetailMetaPill(
                        label: version,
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
                      if ((data?.isNativeInstallerDelivery ?? false) ||
                          app.isNativeInstallerDelivery)
                        _DetailMetaPill(
                          label: 'appsCatalogNativeInstallerBadge'.tr,
                          background: isDark
                              ? AppStoreColors.installerPillBgDark
                              : AppStoreColors.installerPillBgLight,
                          foreground: isDark
                              ? AppStoreColors.installerPillFgDark
                              : AppStoreColors.installerPillFgLight,
                          border: isDark
                              ? AppStoreColors.installerPillBorderDark
                              : AppStoreColors.installerPillBorderLight,
                        ),
                    ],
                  );
                }),
                Obx(() {
                  final vLine = controller.catalogDetailVersionLine.value;
                  if (vLine == null || vLine.isEmpty)
                    return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      vLine,
                      style: TextStyle(fontSize: 12, color: secondary),
                    ),
                  );
                }),
              ],
            ),
          ),
          const SizedBox(width: 16),
          _DetailPrimaryButton(
            controller: controller,
            app: app,
            onPrimary: onPrimary,
          ),
        ],
      ),
    );
  }
}

/// Agent Store detail alert bar (unsupported install, renamed app, etc.).
Widget _catalogDetailWarningAlert(String message, {required bool isDark}) {
  final bg = isDark ? const Color(0x33F59E0B) : const Color(0xFFFFF7ED);
  final border = isDark ? const Color(0x80F59E0B) : const Color(0xFFFDBA74);
  final fg = isDark ? const Color(0xFFFBBF24) : const Color(0xFF9A3412);

  return DecoratedBox(
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: border),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                fontWeight: FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Shows the original name when entered from "Mine" / "Updates" and the store name differs from the local one.
class _CatalogDetailFormerNameBanner extends StatelessWidget {
  const _CatalogDetailFormerNameBanner({
    required this.controller,
    required this.app,
    required this.data,
    required this.isDark,
  });

  final AppInstallerController controller;
  final CatalogRemoteApp app;
  final CatalogAppDetailData? data;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      controller.catalogDetailData.value;
      controller.catalogDetailLocalApp.value;
      controller.installedApps.length;
      controller.bundledApps.length;
      final message =
          controller.catalogDetailFormerLocalNameBanner(app, data: data);
      if (message == null) return const SizedBox.shrink();

      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: _catalogDetailWarningAlert(message, isDark: isDark),
      );
    });
  }
}

/// Detail page: notice above the screenshots (delisted, cannot install / version mismatch, etc.; styled like the Agent Store Web alert bar).
class _CatalogUnsupportedInstallBanner extends StatelessWidget {
  const _CatalogUnsupportedInstallBanner({
    required this.controller,
    required this.app,
    required this.data,
    required this.isDark,
  });

  final AppInstallerController controller;
  final CatalogRemoteApp app;
  final CatalogAppDetailData? data;
  final bool isDark;

  String? _message(CatalogRemoteApp detailApp) {
    final reason = controller.catalogDetailUnsupportedReason(detailApp);
    if (reason == null) return null;
    if (reason == 'platform') {
      final platforms = _formatSupportedPlatforms(
        data?.supportedPlatformLabels ?? const [],
      );
      if (platforms.isEmpty) {
        return 'appsCatalogUnsupportedPlatformBannerFallback'.tr;
      }
      return 'appsCatalogUnsupportedPlatformBanner'.trParams({
        'platforms': platforms,
      });
    }
    final raw =
        (data?.minSupportedOSVersion ?? detailApp.minSupportedOSVersion)
            ?.trim();
    if (raw == null || raw.isEmpty) {
      return 'appsCatalogUnsupportedInstall'.tr;
    }
    return 'appsCatalogUnsupportedVersionBanner'.trParams({
      'version': AppsCatalogDesktopRequirements.toThreeSegmentVersion(raw),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      controller.installedApps.length;
      controller.bundledApps.length;
      controller.catalogDetailApp.value;
      controller.catalogStoreStatuses.length;
      final detailApp = controller.detailCatalogApp(app);
      final message = controller.catalogDetailIsDelistedFromMy()
          ? 'appsCatalogDelistedDetailBanner'.tr
          : _message(detailApp);
      if (message == null) return const SizedBox.shrink();

      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: _catalogDetailWarningAlert(message, isDark: isDark),
      );
    });
  }
}

class _DetailPrimaryButton extends StatelessWidget {
  const _DetailPrimaryButton({
    required this.controller,
    required this.app,
    required this.onPrimary,
  });

  final AppInstallerController controller;
  final CatalogRemoteApp app;
  final Future<void> Function() onPrimary;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      controller.installedApps.length;
      controller.bundledApps.length;
      controller.catalogDetailApp.value;
      controller.catalogDetailLocalApp.value;
      final detailApp = controller.detailCatalogApp(app);
      final busy = controller.isCatalogAppInstalling(detailApp.id);
      final actionKey = controller.catalogDetailActionKey(detailApp);
      final forced = controller.catalogDetailForcePrimaryLabel.value;
      if (forced != null && forced.isNotEmpty && actionKey != 'installed') {
        return CatalogInstallProgressButton(
          label: forced,
          isBusy: busy,
          onPressed: onPrimary,
          layout: CatalogInstallProgressButtonLayout.listTile,
          catalogAppId: detailApp.id,
        );
      }
      if (actionKey == 'unsupported_install') {
        // The explanation for being unable to install is now shown by the banner above the screenshots.
        return const SizedBox.shrink();
      }
      if (actionKey == 'installed') {
        return CatalogInstallProgressButton(
          label: 'open'.tr,
          isBusy: false,
          onPressed: onPrimary,
          layout: CatalogInstallProgressButtonLayout.listTile,
        );
      }
      final label = actionKey == 'update' ? 'appUpdateAction'.tr : 'install'.tr;
      return CatalogInstallProgressButton(
        label: label,
        isBusy: busy,
        onPressed: onPrimary,
        layout: CatalogInstallProgressButtonLayout.listTile,
        catalogAppId: detailApp.id,
      );
    });
  }
}

/// Keeps off-screen carousel pages alive so screenshot images are not torn down on auto-advance.
class _KeepAlivePreviewSlide extends StatefulWidget {
  const _KeepAlivePreviewSlide({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePreviewSlide> createState() => _KeepAlivePreviewSlideState();
}

class _KeepAlivePreviewSlideState extends State<_KeepAlivePreviewSlide>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _PreviewCarousel extends StatefulWidget {
  const _PreviewCarousel({
    required this.controller,
    required this.appName,
    required this.data,
    required this.app,
    required this.isDark,
  });

  final AppInstallerController controller;
  final String appName;
  final CatalogAppDetailData? data;
  final CatalogRemoteApp app;
  final bool isDark;

  static const Duration _autoPlayInterval = Duration(seconds: 4);
  static const Duration _pauseAfterInteraction = Duration(seconds: 10);

  @override
  State<_PreviewCarousel> createState() => _PreviewCarouselState();
}

class _PreviewCarouselState extends State<_PreviewCarousel> {
  late final PageController _pageController;
  int _previewIndex = 0;
  Timer? _autoPlayTimer;
  Timer? _resumeTimer;
  Worker? _lightboxWorker;
  Worker? _localAppWorker;
  Worker? _detailDataWorker;
  bool _advancingProgrammatically = false;
  List<_CatalogDetailPreviewSlide> _slides = const [];
  Object? _slidesEpoch;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _lightboxWorker = ever<CatalogLightboxSession?>(
      widget.controller.catalogLightbox,
      _onLightboxChanged,
    );
    _localAppWorker = ever<AppInfo?>(
      widget.controller.catalogDetailLocalApp,
      (_) => _reloadSlides(),
    );
    _detailDataWorker = ever<CatalogAppDetailData?>(
      widget.controller.catalogDetailData,
      (_) => unawaited(_reloadSlides()),
    );
    unawaited(_reloadSlides());
    if (widget.controller.catalogLightbox.value == null) {
      _startAutoPlay();
    }
  }

  Future<void> _reloadSlides() async {
    final epoch = Object();
    _slidesEpoch = epoch;
    final loaded = await _resolveCatalogDetailPreviewSlides(
      controller: widget.controller,
      app: widget.app,
      data: widget.data,
    );
    if (!mounted || _slidesEpoch != epoch) return;
    setState(() => _slides = loaded);
    if (widget.controller.catalogLightbox.value == null) {
      _startAutoPlay();
    }
  }

  Widget _buildSlideImage(_CatalogDetailPreviewSlide slide) {
    return _NetworkFirstPreviewImage(slide: slide, isDark: widget.isDark);
  }

  void _onLightboxChanged(CatalogLightboxSession? session) {
    if (!mounted) return;
    if (session != null) {
      _stopAutoPlay();
    } else {
      _startAutoPlay();
    }
  }

  @override
  void didUpdateWidget(_PreviewCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data || oldWidget.app.id != widget.app.id) {
      unawaited(_reloadSlides());
    }
  }

  @override
  void dispose() {
    _lightboxWorker?.dispose();
    _localAppWorker?.dispose();
    _detailDataWorker?.dispose();
    _autoPlayTimer?.cancel();
    _resumeTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  void _stopAutoPlay() {
    _autoPlayTimer?.cancel();
    _autoPlayTimer = null;
    _resumeTimer?.cancel();
    _resumeTimer = null;
  }

  void _startAutoPlay() {
    _autoPlayTimer?.cancel();
    _resumeTimer?.cancel();
    final count = _slides.length;
    if (count <= 1 || !mounted) return;
    if (widget.controller.catalogLightbox.value != null) return;
    _autoPlayTimer = Timer.periodic(
      _PreviewCarousel._autoPlayInterval,
      (_) => _advanceAuto(),
    );
  }

  void _pauseAutoPlay() {
    _autoPlayTimer?.cancel();
    _autoPlayTimer = null;
    _resumeTimer?.cancel();
    _resumeTimer = Timer(_PreviewCarousel._pauseAfterInteraction, () {
      if (mounted) _startAutoPlay();
    });
  }

  /// Stop the auto carousel when entering the screenshot preview overlay (resumed on return by the [catalogLightbox] listener).
  void _pauseAutoPlayForLightbox() {
    _stopAutoPlay();
  }

  void _onPageChanged(int index) {
    setState(() => _previewIndex = index);
    if (!_advancingProgrammatically) _pauseAutoPlay();
  }

  Future<void> _goToPage(int index, {required bool userInitiated}) async {
    if (userInitiated) _pauseAutoPlay();
    if (!_pageController.hasClients) return;
    await _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _advanceAuto() {
    if (_slides.length <= 1 || !_pageController.hasClients) return;
    final next = _previewIndex >= _slides.length - 1
        ? 0
        : _previewIndex + 1;
    _advancingProgrammatically = true;
    unawaited(
      _goToPage(next, userInitiated: false).whenComplete(() {
        _advancingProgrammatically = false;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final slides = _slides;
    final frameBg = widget.isDark
        ? const Color(0xFF2C2C2E)
        : const Color(0xFFF8F9FA);
    final border = widget.isDark ? Colors.white12 : const Color(0xFFD8DDE6);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: widget.isDark ? const Color(0xFF1C1C1E) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: widget.isDark ? 0.25 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: LayoutBuilder(
              builder: (context, constraints) {
                // 16:10, but no more than 42% of the viewport height / 420, to avoid an overly tall preview area on large screens.
                final maxH = math.min(
                  MediaQuery.sizeOf(context).height * 0.42,
                  420.0,
                );
                final height = math.min(
                  constraints.maxWidth / 1.6,
                  maxH,
                );
                return SizedBox(
                  height: height,
                  width: constraints.maxWidth,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: frameBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: border),
                    ),
                    child: slides.isEmpty
                        ? Center(
                            child: Icon(
                              Icons.photo_outlined,
                              size: 48,
                              color: widget.isDark
                                  ? Colors.white24
                                  : const Color(0xFFD1D5DB),
                            ),
                          )
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(11),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                PageView.builder(
                                  controller: _pageController,
                                  itemCount: slides.length,
                                  onPageChanged: _onPageChanged,
                                  itemBuilder: (context, index) {
                                    final slide = slides[index];
                                    final openable = slide.openableInLightbox;
                                    return _KeepAlivePreviewSlide(
                                      child: MouseRegion(
                                        cursor: openable
                                            ? SystemMouseCursors.click
                                            : MouseCursor.defer,
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: openable
                                              ? () {
                                                  _pauseAutoPlayForLightbox();
                                                  _openCatalogDetailLightbox(
                                                    controller: widget.controller,
                                                    app: widget.app,
                                                    data: widget.data,
                                                    slides: slides,
                                                    initialIndex: index,
                                                  );
                                                }
                                              : null,
                                          child: _buildSlideImage(slide),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                if (slides.length > 1) ...[
                                  Positioned(
                                    left: 12,
                                    top: 0,
                                    bottom: 0,
                                    child: Center(
                                      child: _CarouselNavButton(
                                        isDark: widget.isDark,
                                        icon: Icons.chevron_left,
                                        onTap: () {
                                          final prev =
                                              _previewIndex == 0
                                              ? slides.length - 1
                                              : _previewIndex - 1;
                                          unawaited(
                                            _goToPage(
                                              prev,
                                              userInitiated: true,
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    right: 12,
                                    top: 0,
                                    bottom: 0,
                                    child: Center(
                                      child: _CarouselNavButton(
                                        isDark: widget.isDark,
                                        icon: Icons.chevron_right,
                                        onTap: () {
                                          final next = _previewIndex >=
                                                  slides.length - 1
                                              ? 0
                                              : _previewIndex + 1;
                                          unawaited(
                                            _goToPage(
                                              next,
                                              userInitiated: true,
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    bottom: 12,
                                    left: 0,
                                    right: 0,
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children:
                                          List.generate(slides.length, (i) {
                                        final active =
                                            i == _previewIndex;
                                        return GestureDetector(
                                          onTap: () => unawaited(
                                            _goToPage(
                                              i,
                                              userInitiated: true,
                                            ),
                                          ),
                                          child: AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 200,
                                            ),
                                            margin:
                                                const EdgeInsets.symmetric(
                                              horizontal: 3,
                                            ),
                                            width: active ? 20 : 8,
                                            height: 8,
                                            decoration: BoxDecoration(
                                              color: active
                                                  ? AppStoreColors.primary
                                                  : (widget.isDark
                                                      ? Colors.white30
                                                      : const Color(
                                                          0xFFD1D5DB)),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                          ),
                                        );
                                      }),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _CarouselNavButton extends StatelessWidget {
  const _CarouselNavButton({
    required this.isDark,
    required this.icon,
    required this.onTap,
  });

  final bool isDark;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = isDark
        ? AppStoreColors.carouselNavBgDark
        : AppStoreColors.carouselNavBgLight;
    final fg = isDark
        ? AppStoreColors.carouselNavFgDark
        : AppStoreColors.carouselNavFgLight;

    return Material(
      color: bg,
      shape: const CircleBorder(),
      elevation: isDark ? 0 : 2,
      shadowColor: Colors.black26,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 36,
          height: 36,
          decoration: isDark
              ? BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppStoreColors.carouselNavBorderDark,
                  ),
                )
              : null,
          child: Icon(icon, size: 20, color: fg),
        ),
      ),
    );
  }
}

/// What's new (modeled on the macOS App Store: title + version history link / release notes + relative time + version number)
class _WhatsNewSection extends StatefulWidget {
  const _WhatsNewSection({
    required this.releaseNotes,
    required this.relativeUpdated,
    required this.versionLabel,
    required this.titleColor,
    required this.secondary,
    required this.linkColor,
    required this.isDark,
    required this.showVersionHistoryLink,
    this.onVersionHistoryTap,
  });

  final String releaseNotes;
  final String relativeUpdated;
  final String versionLabel;
  final Color titleColor;
  final Color secondary;
  final Color linkColor;
  final bool isDark;
  final bool showVersionHistoryLink;
  final VoidCallback? onVersionHistoryTap;

  @override
  State<_WhatsNewSection> createState() => _WhatsNewSectionState();
}

class _WhatsNewSectionState extends State<_WhatsNewSection> {
  static const int _collapsedMaxLines = 4;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'appsDetailWhatsNew'.tr,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.3,
                  color: widget.titleColor,
                ),
              ),
              const SizedBox(height: 12),
              CollapsibleReleaseNotes(
                text: widget.releaseNotes,
                expanded: _expanded,
                onToggle: () => setState(() => _expanded = !_expanded),
                titleColor: widget.titleColor,
                linkColor: widget.linkColor,
                maxLines: _collapsedMaxLines,
              ),
            ],
          ),
        ),
        const SizedBox(width: 20),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (widget.showVersionHistoryLink)
              TextButton(
                onPressed: widget.onVersionHistoryTap,
                style: TextButton.styleFrom(
                  foregroundColor: widget.linkColor,
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  alignment: Alignment.centerRight,
                ),
                child: Text(
                  'appsDetailVersionHistoryLink'.tr,
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            if (widget.showVersionHistoryLink) const SizedBox(height: 8),
            if (widget.relativeUpdated.isNotEmpty)
              Text(
                widget.relativeUpdated,
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 13, color: widget.secondary),
              ),
            if (widget.relativeUpdated.isNotEmpty) const SizedBox(height: 4),
            Text(
              widget.versionLabel,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 13, color: widget.secondary),
            ),
          ],
        ),
      ],
    );
  }
}

class _MainInfoCard extends StatelessWidget {
  const _MainInfoCard({
    required this.controller,
    required this.app,
    required this.data,
    required this.cardBg,
    required this.titleColor,
    required this.secondary,
    required this.isDark,
    this.onVersionHistoryTap,
  });

  final AppInstallerController controller;
  final CatalogRemoteApp app;
  final CatalogAppDetailData? data;
  final Color cardBg;
  final Color titleColor;
  final Color secondary;
  final bool isDark;
  final VoidCallback? onVersionHistoryTap;

  @override
  Widget build(BuildContext context) {
  return Obx(() {
    controller.catalogDetailData.value;
    controller.catalogDetailLocalApp.value;
    controller.catalogStoreStatuses.length;
    final locale = Get.locale?.toLanguageTag() ?? 'zh';
    final bottomFromLocal = controller.catalogDetailBottomUsesLocalMetadata();
    final effectiveData = data;

    final displayDesc = () {
      final text =
          effectiveData?.descriptionForLocale(locale) ??
          app.descriptionForLocale(locale);
      return text.isNotEmpty ? text : 'noDescription'.tr;
    }();

    final platforms = effectiveData?.supportedPlatformLabels.isNotEmpty == true
        ? _formatSupportedPlatforms(effectiveData!.supportedPlatformLabels)
        : '—';
    final minSupportedOSVersion =
        (effectiveData?.minSupportedOSVersion ?? app.minSupportedOSVersion)?.trim();
    final category = AppStoreCategoryDef.displayNameForAppCategory(
      categoryName: effectiveData?.categoryName ?? app.categoryName,
      categories: controller.catalogCategories,
      localeCode: locale,
    );
    final developer = effectiveData?.developerName.isNotEmpty == true
        ? effectiveData!.developerName
        : '—';
    final languages = effectiveData?.supportedLanguages?.trim().isNotEmpty == true
        ? effectiveData!.supportedLanguages!
        : '—';
    final updatedAtRaw = _resolveDetailReleasedAtForDisplay(
      effectiveData,
      bottomFromLocal: bottomFromLocal,
    );
    final rawVersion = bottomFromLocal
        ? controller.catalogDetailHeroVersionLabel(app, data: effectiveData)
        : (effectiveData?.latestVersion ?? app.version);
    final latestVersionLabel = AppsCatalogVersionDisplay.stripLeadingV(
      rawVersion,
    );
    final versionForLabel = latestVersionLabel;
    final releaseNotes = bottomFromLocal
        ? (effectiveData?.versions.isNotEmpty == true
            ? effectiveData!.versions.first.releaseNotes.trim()
            : '')
        : _resolveLatestReleaseNotes(effectiveData, app);
    final releaseNotesBody = releaseNotes?.trim().isNotEmpty == true
        ? releaseNotes!.trim()
        : 'appsDetailNoReleaseNotes'.tr;
    final relativeUpdated = _formatRelativeUpdateTime(
      updatedAtRaw ?? _resolveLatestVersionUpdatedAt(effectiveData, app),
    );
    final linkColor = AppStoreColors.actionLinkFor(
      isDark ? Brightness.dark : Brightness.light,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _WhatsNewSection(
              releaseNotes: releaseNotesBody,
              relativeUpdated: relativeUpdated,
              versionLabel: 'appsDetailVersionLabel'.trParams({
                'version': versionForLabel,
              }),
              titleColor: titleColor,
              secondary: secondary,
              linkColor: linkColor,
              isDark: isDark,
              showVersionHistoryLink: onVersionHistoryTap != null,
              onVersionHistoryTap: onVersionHistoryTap,
            ),
            const SizedBox(height: 22),
            Divider(
              height: AppStoreColors.sectionDividerThickness,
              thickness: AppStoreColors.sectionDividerThickness,
              color: AppStoreColors.sectionDividerFor(
                isDark ? Brightness.dark : Brightness.light,
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'appsDetailDescription'.tr,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                letterSpacing: -0.3,
                color: titleColor,
              ),
            ),
            const SizedBox(height: 12),
            _DetailDescriptionSection(
              text: displayDesc,
              titleColor: titleColor,
              linkColor: linkColor,
            ),
            const SizedBox(height: 22),
            Divider(
              height: AppStoreColors.sectionDividerThickness,
              thickness: AppStoreColors.sectionDividerThickness,
              color: AppStoreColors.sectionDividerFor(
                isDark ? Brightness.dark : Brightness.light,
              ),
            ),
            const SizedBox(height: 22),
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 720 ? 3 : 2;
                final supportText = effectiveData?.supportUrl?.trim();
                final fields = <_MetaField>[
                  _MetaField('appsDetailCategory'.tr, category),
                  _MetaField('appsDetailPlatform'.tr, platforms),
                  if (minSupportedOSVersion != null &&
                      minSupportedOSVersion.isNotEmpty)
                    _MetaField(
                      'appsDetailCompatibleAgentOsVersion'.tr,
                      '${AppsCatalogDesktopRequirements.toThreeSegmentVersion(minSupportedOSVersion)}+',
                    ),
                  _MetaField('appsDetailVersion'.tr, latestVersionLabel),
                  _MetaField('appsDetailLanguages'.tr, languages),
                  if (updatedAtRaw != null && updatedAtRaw.isNotEmpty)
                    _MetaField(
                      'appsDetailUpdated'.tr,
                      _formatDate(updatedAtRaw),
                    ),
                  _MetaField('appsDetailDeveloper'.tr, developer),
                  if (supportText != null && supportText.isNotEmpty)
                    _MetaField(
                      'appsDetailSupport'.tr,
                      supportText,
                      showDetailsWhenOverflow: true,
                    ),
                ];
                final spacing = 10.0;
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: fields.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: spacing,
                    crossAxisSpacing: spacing,
                    mainAxisExtent: _kCatalogDetailMetaTileHeight,
                  ),
                  itemBuilder: (context, i) =>
                      _MetaTile(field: fields[i], isDark: isDark),
                );
              },
            ),
            if (effectiveData != null &&
                (effectiveData.websiteUrl?.isNotEmpty == true ||
                    effectiveData.privacyUrl?.isNotEmpty == true)) ...[
              const SizedBox(height: 20),
              Divider(
                height: AppStoreColors.sectionDividerThickness,
                thickness: AppStoreColors.sectionDividerThickness,
                color: AppStoreColors.sectionDividerFor(
                  isDark ? Brightness.dark : Brightness.light,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  if (effectiveData.websiteUrl?.isNotEmpty == true)
                    _ExternalLinkChip(
                      label: 'appsDetailWebsite'.tr,
                      url: effectiveData.websiteUrl!,
                      isDark: isDark,
                    ),
                  if (effectiveData.privacyUrl?.isNotEmpty == true)
                    _ExternalLinkChip(
                      label: 'appsDetailPrivacy'.tr,
                      url: effectiveData.privacyUrl!,
                      isDark: isDark,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  });
  }

  static String _formatDate(String? iso) => _formatCatalogDateTime(iso);
}

class _DetailDescriptionSection extends StatefulWidget {
  const _DetailDescriptionSection({
    required this.text,
    required this.titleColor,
    required this.linkColor,
  });

  final String text;
  final Color titleColor;
  final Color linkColor;

  @override
  State<_DetailDescriptionSection> createState() =>
      _DetailDescriptionSectionState();
}

class _DetailDescriptionSectionState extends State<_DetailDescriptionSection> {
  static const int _collapsedMaxLines = 4;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return CollapsibleReleaseNotes(
      text: widget.text,
      expanded: _expanded,
      onToggle: () => setState(() => _expanded = !_expanded),
      titleColor: widget.titleColor,
      linkColor: widget.linkColor,
      maxLines: _collapsedMaxLines,
      fontSize: 14,
      lineHeight: 1.75,
    );
  }
}

/// Unified card height of the detail info area (can fit two-line platform text).
const double _kCatalogDetailMetaTileHeight = 78;

class _MetaField {
  const _MetaField(
    this.label,
    this.value, {
    this.showDetailsWhenOverflow = false,
  });
  final String label;
  final String value;
  final bool showDetailsWhenOverflow;
}

class _MetaTile extends StatelessWidget {
  const _MetaTile({required this.field, required this.isDark});

  final _MetaField field;
  final bool isDark;

  static const int _maxLines = 2;

  TextStyle get _valueStyle => TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
    height: 1.35,
    color: isDark ? Colors.white : const Color(0xFF374151),
  );

  void _showSupportDetailsDialog(BuildContext context) {
    final brightness = isDark ? Brightness.dark : Brightness.light;
    final dialogBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final bodyColor = isDark ? Colors.white70 : const Color(0xFF374151);
    showDialog<void>(
      context: context,
      barrierColor: Colors.black38,
      builder: (dialogContext) => Dialog(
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
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Text(
                  field.label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: titleColor,
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: SelectableText(
                    field.value,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.5,
                      color: bodyColor,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: AppStoreColors.actionLinkFor(brightness),
                    ),
                    child: Text('confirm'.tr),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildValue(BuildContext context) {
    final valueStyle = _valueStyle;
    final maxLines = field.value.contains('\n') ? 3 : _maxLines;

    if (!field.showDetailsWhenOverflow) {
      return Text(
        field.value,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: valueStyle,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        if (maxWidth <= 0) return const SizedBox.shrink();

        final detailsLabel = 'appsDetailViewDetails'.tr;
        final linkColor = AppStoreColors.actionLinkFor(
          isDark ? Brightness.dark : Brightness.light,
        );
        final detailsStyle = TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          height: 1.35,
          color: linkColor,
        );

        final fullPainter = TextPainter(
          text: TextSpan(text: field.value, style: valueStyle),
          maxLines: maxLines,
          textDirection: Directionality.of(context),
        )..layout(maxWidth: maxWidth);
        final overflows =
            fullPainter.didExceedMaxLines ||
            field.value.split('\n').length > maxLines;

        if (!overflows) {
          return Text(
            field.value,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: valueStyle,
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Text(
                field.value,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: valueStyle,
              ),
            ),
            const SizedBox(width: 4),
            GestureDetector(
              onTap: () => _showSupportDetailsDialog(context),
              behavior: HitTestBehavior.opaque,
              child: Text(detailsLabel, style: detailsStyle),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : const Color(0xFFF8F9FA),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              field.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white38 : const Color(0xFF9CA3AF),
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: Align(
                alignment: Alignment.topLeft,
                child: _buildValue(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppIconTile extends StatelessWidget {
  const _AppIconTile({
    required this.app,
    required this.data,
    required this.iconUrl,
    required this.controller,
    required this.isDark,
  });

  final CatalogRemoteApp app;
  final CatalogAppDetailData? data;
  final String iconUrl;
  final AppInstallerController controller;
  final bool isDark;

  Widget _sandboxIcon(String? path, double size, Widget Function() placeholder) {
    if (path != null && path.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Image.file(
          File(path),
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => placeholder(),
        ),
      );
    }
    return placeholder();
  }

  @override
  Widget build(BuildContext context) {
    const size = 80.0;
    Widget placeholder() => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: isDark ? Colors.white12 : const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE5E7EB),
        ),
      ),
      child: Icon(
        Icons.apps,
        size: 36,
        color: isDark ? Colors.white38 : Colors.grey,
      ),
    );

    Widget network(String url, {Widget Function()? onError}) {
      if (url.isEmpty) return onError?.call() ?? placeholder();
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Image.network(
          url,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => onError?.call() ?? placeholder(),
        ),
      );
    }

    return Obx(() {
      controller.catalogDetailData.value;
      controller.catalogDetailLoading.value;
      final local = controller.localAppForCatalogDetail(app);
      final fromMy =
          controller.catalogDetailOpenedFrom.value == AppManagerSection.myApps;
      final detailIconUrl = AppsCatalogApiClient.assetUrl(
        data?.iconAssetKey ?? app.iconAssetKey,
      );
      final networkUrl = detailIconUrl.isNotEmpty ? detailIconUrl : iconUrl;

      final useLocalIcon = fromMy && local != null ||
          (local != null && controller.detailIconFromSandboxOnly(local));

      if (useLocalIcon) {
        final resolvedLocal =
            fromMy ? controller.catalogDetailLocalApp.value ?? local! : local!;
        return ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: FutureBuilder<String?>(
            key: ValueKey('${resolvedLocal.id}-${data?.iconAssetKey ?? ''}'),
            future: controller.resolveDetailHeroIcon(
              resolvedLocal,
              data: data,
              app: app,
            ),
            builder: (context, snapshot) {
              Widget fromResolved(String? resolved) {
                if (resolved == null || resolved.isEmpty) {
                  return placeholder();
                }
                if (resolved.startsWith('http')) {
                  return network(
                    resolved,
                    onError: () => placeholder(),
                  );
                }
                return _sandboxIcon(resolved, size, placeholder);
              }

              if (snapshot.connectionState != ConnectionState.done) {
                final sync = resolvedLocal.imagePath;
                if (sync != null &&
                    sync.isNotEmpty &&
                    File(sync).existsSync()) {
                  return _sandboxIcon(sync, size, placeholder);
                }
              }

              if (fromMy) {
                final refreshNetwork =
                    !controller.catalogDetailIsDelistedFromMy() &&
                    !controller.catalogDetailLoading.value &&
                    networkUrl.isNotEmpty;
                if (refreshNetwork) {
                  return network(
                    networkUrl,
                    onError: () => fromResolved(snapshot.data),
                  );
                }
              }

              return fromResolved(snapshot.data);
            },
          ),
        );
      }

      return network(networkUrl);
    });
  }
}

class _ExternalLinkChip extends StatelessWidget {
  const _ExternalLinkChip({
    required this.label,
    required this.url,
    required this.isDark,
  });

  final String label;
  final String url;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: () async {
        final uri = Uri.tryParse(url.startsWith('http') ? url : 'https://$url');
        if (uri != null)
          await launchUrl(uri, mode: LaunchMode.externalApplication);
      },
      icon: const Icon(Icons.open_in_new, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: isDark ? Colors.white70 : const Color(0xFF6B7280),
        side: BorderSide(
          color: isDark ? Colors.white24 : const Color(0xFFE5E7EB),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
    );
  }
}
