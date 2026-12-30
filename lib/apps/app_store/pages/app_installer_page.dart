import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../_framework/app_info.dart';
import '../../../services/apps_catalog/apps_catalog_models.dart';
import '../../../services/apps_catalog/shared/apps_catalog_version_display.dart';
import '../../../services/system/bundled_app_service.dart';
import '../controllers/app_installer_controller.dart';
import '../data/app_store_category_catalog.dart';
import '../widgets/agent_store_app_icon.dart';
import '../widgets/app_list_item.dart';
import '../widgets/app_store_markdown.dart';
import '../widgets/catalog_app_card.dart';
import '../widgets/catalog_install_progress_button.dart';
import '../widgets/catalog_paged_footer.dart';
import '../widgets/catalog_detail_layout.dart';
import '../widgets/catalog_installer_delivery_badge.dart';
import '../app_store_dialogs.dart';
import '../app_store_colors.dart';

Future<void> _runCatalogUpdateFromMyApps(
  BuildContext context,
  AppInstallerController controller,
  CatalogRemoteApp remote,
) async {
  await controller.installFromCatalog(remote, autoConfirmOverwrite: true);
  if (!context.mounted) return;
  final recent = controller.recentlyInstalledApp;
  if (recent != null) {
    controller.clearRecentlyInstalledApp();
    if (controller.canEditAppDescription(recent)) {
      showAppInstallerEditDescriptionDialog(context, controller, recent, autoFocus: true);
    }
  }
}

Future<void> _handleHeaderInstallApp(
  BuildContext context,
  AppInstallerController controller,
) async {
  final needsOverwrite = await controller.selectAndInstallApp();
  if (!context.mounted) return;
  if (needsOverwrite) {
    final existing = controller.pendingExistingApp;
    if (existing != null) {
      showAppInstallerOverwriteDialog(context, controller, existing);
    }
  } else if (!controller.deferEditDescriptionUntilMyAppsScroll) {
    final recent = controller.recentlyInstalledApp;
    if (recent != null) {
      controller.clearRecentlyInstalledApp();
      if (controller.canEditAppDescription(recent)) {
        showAppInstallerEditDescriptionDialog(context, controller, recent, autoFocus: true);
      }
    }
  }
}

/// App manager (Explore / Categories / My / Updates)
class AppInstallerPage extends GetView<AppInstallerController> {
  const AppInstallerPage({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF22262A) : const Color(0xFFF5F5F7);

    return ColoredBox(
      color: bgColor,
      child: Row(
        children: [
          _Sidebar(controller: controller),
          Expanded(
            child: ColoredBox(
              color: isDark
                  ? const Color(0xFF22262A)
                  : AppStoreColors.mainPanelBgLight,
              child: _MainPanel(controller: controller),
            ),
          ),
        ],
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.controller});

  final AppInstallerController controller;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sideBg = isDark ? const Color(0xFF1C2022) : const Color(0xFFF5F5F7);

    return Obx(() {
      final section = controller.selectedSection.value;
      controller.catalogApps.length;
      controller.installedApps.length;
      controller.bundledApps.length;
      final pendingUpdateCount = controller.updateCandidates.length;

      return Container(
        width: kAppStoreSidebarWidth,
        color: sideBg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  const AgentStoreAppIcon(size: 40, borderRadius: 10),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'appManager'.tr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isDark ? Colors.white : const Color(0xFF1D1D1F),
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(color: isDark ? Colors.white12 : Colors.grey.shade200, height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                children: [
                  _SideItem(
                    icon: Icons.explore_outlined,
                    label: 'appExplore'.tr,
                    selected: section == AppManagerSection.explore,
                    onTap: () => controller.selectSection(AppManagerSection.explore),
                  ),
                  _SideItem(
                    icon: Icons.category_outlined,
                    label: 'appCategories'.tr,
                    selected: section == AppManagerSection.categories,
                    onTap: () => controller.selectSection(AppManagerSection.categories),
                  ),
                  _SideItem(
                    icon: Icons.apps_outlined,
                    label: 'appLibrary'.tr,
                    selected: section == AppManagerSection.myApps,
                    onTap: () => controller.selectSection(AppManagerSection.myApps),
                  ),
                  _SideItem(
                    icon: Icons.system_update_alt,
                    label: 'appUpdates'.tr,
                    selected: section == AppManagerSection.updates,
                    badgeCount: pendingUpdateCount,
                    onTap: () => controller.selectSection(AppManagerSection.updates),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    });
  }
}

class _SideItem extends StatelessWidget {
  const _SideItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badgeCount,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? badgeCount;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = selected
        ? (isDark ? AppStoreColors.primaryLight : AppStoreColors.primaryDeep)
        : (isDark ? Colors.white70 : const Color(0xFF1D1D1F));
    final bg = isDark && selected ? Colors.white.withValues(alpha: 0.08) : Colors.transparent;
    final showBadge = badgeCount != null && badgeCount! > 0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            decoration: BoxDecoration(
              color: (!isDark && selected) ? AppStoreColors.rowSelectedFillLight : null,
              border: (!isDark && selected) ? Border.all(color: AppStoreColors.rowSelectedBorderLight) : null,
              borderRadius: BorderRadius.circular(10),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(icon, size: 20, color: fg),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w500 : FontWeight.normal,
                      color: fg,
                    ),
                  ),
                ),
                if (showBadge) ...[
                  const SizedBox(width: 6),
                  _SidebarUpdateBadge(count: badgeCount!),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarUpdateBadge extends StatelessWidget {
  const _SidebarUpdateBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final text = count > 99 ? '99+' : '$count';
    return Container(
      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppStoreColors.primary,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Colors.white,
          height: 1.1,
        ),
      ),
    );
  }
}

class _MainPanel extends StatelessWidget {
  const _MainPanel({required this.controller});

  final AppInstallerController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final Widget body;
      switch (controller.selectedSection.value) {
        case AppManagerSection.explore:
          body = _ExploreBody(controller: controller);
          break;
        case AppManagerSection.categories:
          body = _CategoriesBody(controller: controller);
          break;
        case AppManagerSection.myApps:
          body = _MyAppsBody(controller: controller);
          break;
        case AppManagerSection.updates:
          body = _UpdatesBody(controller: controller);
          break;
      }

      return body;
    });
  }
}

class _ExploreBody extends StatefulWidget {
  const _ExploreBody({required this.controller});

  final AppInstallerController controller;

  @override
  State<_ExploreBody> createState() => _ExploreBodyState();
}

class _ExploreBodyState extends State<_ExploreBody> {
  late final TextEditingController _searchCtrl;

  AppInstallerController get controller => widget.controller;

  late final ScrollController _scroll;

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController();
    _scroll = ScrollController()..addListener(_onScroll);
    _searchCtrl.addListener(() {
      controller.scheduleExploreSearch(_searchCtrl.text);
    });
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 120) {
      controller.loadMoreExploreCatalog();
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final searchBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final searchIconColor = isDark ? Colors.white54 : Colors.grey.shade400;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'appsCatalogFeaturedTitle'.tr,
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                        color: titleColor,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'appsCatalogFeaturedSubtitle'.tr,
                      style: TextStyle(
                        fontSize: 14,
                        color: isDark ? Colors.white54 : const Color(0xFF86868B),
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              _CatalogHeaderActions(
                controller: controller,
                onRefresh: controller.refreshCatalogFromHeader,
                isRefreshing: () => controller.catalogLoading.value,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Container(
            height: 44,
            decoration: BoxDecoration(
              color: searchBg,
              borderRadius: BorderRadius.circular(10),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.05),
                  blurRadius: 10,
                ),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(width: 14),
                Icon(Icons.search, color: searchIconColor, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    style: TextStyle(color: titleColor, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'appsCatalogExploreSearchHint'.tr,
                      hintStyle: TextStyle(color: searchIconColor),
                      border: InputBorder.none,
                      isCollapsed: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                  ),
                ),
                ListenableBuilder(
                  listenable: _searchCtrl,
                  builder: (context, _) {
                    if (_searchCtrl.text.isEmpty) return const SizedBox.shrink();
                    return IconButton(
                      icon: Icon(Icons.clear, color: searchIconColor, size: 20),
                      tooltip: 'clearSearchTooltip'.tr,
                      onPressed: () => _searchCtrl.clear(),
                    );
                  },
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
        Expanded(
          child: Obx(() {
            controller.catalogInstallingIds.length;
            controller.exploreLoadingMore.value;
            controller.catalogCategories.length;

            if (controller.catalogLoading.value && controller.exploreApps.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }
            if (controller.catalogError.value != null && controller.exploreApps.isEmpty) {
              return _CatalogError(onRetry: controller.refreshExploreCatalog);
            }
            if (controller.exploreApps.isEmpty) {
              return Center(
                child: Text(
                  _searchCtrl.text.trim().isEmpty
                      ? 'appsCatalogEmpty'.tr
                      : 'appsCatalogExploreNoSearchResults'.tr,
                  style: TextStyle(
                    fontSize: 14,
                    color: isDark ? Colors.white54 : const Color(0xFF86868B),
                  ),
                ),
              );
            }
            final apps = controller.exploreApps;
            return RefreshIndicator(
              onRefresh: controller.refreshExploreCatalog,
              child: SingleChildScrollView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Column(
                  children: [
                    CatalogAppGrid(
                      itemCount: apps.length,
                      itemBuilder: (context, index, _) {
                        final app = apps[index];
                        return CatalogAppCard(
                          iconUrl: controller.catalogIconUrlFor(app),
                          app: app,
                          actionKey: controller.exploreActionKey(app),
                          isBusy: controller.isCatalogAppInstalling(app.id),
                          catalogAppId: app.id,
                          categoryLabel: catalogCategoryLabelForRemoteApp(
                            app,
                            controller.catalogCategories,
                          ),
                          onPrimary: () => _onExplorePrimary(context, app),
                          onOpen: () => _openCatalogApp(context, app),
                          onOpenDetail: () {
                            controller.openCatalogDetail(
                              app,
                              openedFrom: AppManagerSection.explore,
                            );
                          },
                        );
                      },
                    ),
                    CatalogPagedFooter(
                      loadingMore: controller.exploreLoadingMore.value,
                      hasMore: controller.exploreHasMore.value,
                    ),
                  ],
                ),
              ),
            );
          }),
        ),
      ],
    );
  }

  Future<void> _onExplorePrimary(BuildContext context, CatalogRemoteApp app) async {
    final key = controller.exploreActionKey(app);
    if (key == 'unsupported_install') return;
    if (key == 'installed') {
      await _openCatalogApp(context, app);
      return;
    }
    final needsOverwrite = await controller.installFromCatalog(
      app,
      autoConfirmOverwrite: key == 'update',
    );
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

  Future<void> _openCatalogApp(BuildContext context, CatalogRemoteApp app) async {
    final local = controller.findLocalForCatalogApp(app);
    if (local == null) return;
    await controller.openApp(local);
  }
}

/// Category quick jump: a fixed 4-column grid (icon on the left + text), tapping scrolls to the anchor
class _CategoryJumpChips extends StatelessWidget {
  const _CategoryJumpChips({
    required this.categories,
    required this.chipFg,
    required this.onJump,
  });

  final List<AppStoreCategoryDef> categories;
  final Color chipFg;
  final void Function(String sectionId) onJump;

  static const int _kCrossAxisCount = 4;
  static const double _kCellHeight = 48;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (categories.isEmpty) return const SizedBox.shrink();

    final lineColor =
        isDark ? Colors.white.withValues(alpha: 0.12) : AppStoreColors.categoryDividerLight;
    const lineWidth = 0.5;
    final rows = (categories.length + _kCrossAxisCount - 1) ~/ _kCrossAxisCount;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cellW = w / _kCrossAxisCount;
        final aspect = cellW / _kCellHeight;

        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: categories.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: _kCrossAxisCount,
            mainAxisSpacing: 0,
            crossAxisSpacing: 0,
            childAspectRatio: aspect,
          ),
          itemBuilder: (context, index) {
            final cat = categories[index];
            final col = index % _kCrossAxisCount;
            final row = index ~/ _kCrossAxisCount;
            final showRight = col < _kCrossAxisCount - 1;
            final showBottom = row < rows - 1;

            return Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => onJump(cat.sectionId),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      right: showRight
                          ? BorderSide(color: lineColor, width: lineWidth)
                          : BorderSide.none,
                      bottom: showBottom
                          ? BorderSide(color: lineColor, width: lineWidth)
                          : BorderSide.none,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    child: Row(
                      children: [
                        Icon(cat.icon, size: 22, color: cat.accent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            cat.displayTitleForLocale(),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: chipFg,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Categories: a 4-column quick entry grid at the top + grouped display below (anchor scrolling)
class _CategoriesBody extends StatefulWidget {
  const _CategoriesBody({required this.controller});

  final AppInstallerController controller;

  @override
  State<_CategoriesBody> createState() => _CategoriesBodyState();
}

class _CategoriesBodyState extends State<_CategoriesBody> {
  late final ScrollController _scroll;
  late final Map<String, GlobalKey> _sectionKeys;

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController();
    _sectionKeys = {};
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToSection(String sectionId) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _sectionKeys[sectionId]?.currentContext;
      if (ctx != null && mounted) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          alignment: 0.02,
        );
      }
    });
  }

  Future<void> _onCategoryPrimary(BuildContext context, CatalogRemoteApp app) async {
    final c = widget.controller;
    final key = c.exploreActionKey(app);
    if (key == 'unsupported_install') return;
    if (key == 'installed') {
      await _openCategoryApp(context, app);
      return;
    }
    final needsOverwrite = await c.installFromCatalog(
      app,
      autoConfirmOverwrite: key == 'update',
    );
    if (!context.mounted) return;
    if (needsOverwrite) {
      final existing = c.pendingExistingApp;
      if (existing != null) {
        showAppInstallerOverwriteDialog(context, c, existing);
      }
    } else {
      final recent = c.recentlyInstalledApp;
      if (recent != null) {
        c.clearRecentlyInstalledApp();
        if (c.canEditAppDescription(recent)) {
          showAppInstallerEditDescriptionDialog(context, c, recent, autoFocus: true);
        }
      }
    }
  }

  Future<void> _openCategoryApp(BuildContext context, CatalogRemoteApp app) async {
    final local = widget.controller.findLocalForCatalogApp(app);
    if (local == null) return;
    await widget.controller.openApp(local);
  }

  @override
  Widget build(BuildContext context) {
    return _categoriesMain(context);
  }

  Widget _categoriesMain(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final chipFg = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final jumpGridBottomLine = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : AppStoreColors.categoryDividerLight;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  'appCategories'.tr,
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: titleColor),
                ),
              ),
              const SizedBox(width: 16),
              _CatalogHeaderActions(
                controller: widget.controller,
                onRefresh: widget.controller.refreshCatalogFromHeader,
                isRefreshing: () => widget.controller.catalogLoading.value,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
          child: Obx(() {
            // The value of an Rx must be read explicitly inside Obx, otherwise it triggers a GetX runtime detection warning.
            final cats = widget.controller.catalogCategories;
            cats.length;
            return _CategoryJumpChips(
              categories: cats,
              chipFg: chipFg,
              onJump: _scrollToSection,
            );
          }),
        ),
        if (isDark)
          Divider(height: 1, thickness: 0.5, color: jumpGridBottomLine)
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Divider(height: 1, thickness: 0.5, color: jumpGridBottomLine),
          ),
        Expanded(
          child: Obx(() {
            widget.controller.catalogApps.length;
            widget.controller.catalogCategories.length;

            if (widget.controller.catalogLoading.value) {
              return const Center(child: CircularProgressIndicator());
            }
            if (widget.controller.catalogError.value != null) {
              return _CatalogError(onRetry: widget.controller.refreshCatalog);
            }
            if (widget.controller.catalogApps.isEmpty) {
              return Center(
                child: Text(
                  'appsCatalogEmpty'.tr,
                  style: TextStyle(color: isDark ? Colors.white54 : const Color(0xFF86868B)),
                ),
              );
            }
            return SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Builder(builder: (context) {
                    final cats = widget.controller.catalogCategories;
                    // Make the current Obx explicitly depend on catalogCategories
                    cats.length;
                    for (final cat in cats) {
                      _sectionKeys.putIfAbsent(cat.sectionId, () => GlobalKey());
                    }
                    return Column(
                      children: [
                        for (final cat in cats)
                          _AppCategoryBlock(
                            key: _sectionKeys[cat.sectionId],
                            controller: widget.controller,
                            category: cat,
                            onCatalogPrimary: (app) => _onCategoryPrimary(context, app),
                            onCatalogOpen: (app) => _openCategoryApp(context, app),
                          ),
                      ],
                    );
                  }),
                ],
              ),
            );
          }),
        ),
      ],
    );
  }
}

class _AppCategoryBlock extends StatelessWidget {
  const _AppCategoryBlock({
    super.key,
    required this.controller,
    required this.category,
    required this.onCatalogPrimary,
    required this.onCatalogOpen,
  });

  final AppInstallerController controller;
  final AppStoreCategoryDef category;
  final void Function(CatalogRemoteApp app) onCatalogPrimary;
  final void Function(CatalogRemoteApp app) onCatalogOpen;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final title = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final line = isDark ? Colors.white.withValues(alpha: 0.08) : AppStoreColors.categoryDividerLight;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: category.accent.withValues(alpha: isDark ? 0.24 : 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(category.icon, color: category.accent, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  category.displayTitleForLocale(),
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -0.3,
                    color: title,
                  ),
                ),
              ),
              if (category.previewHasMore ||
                  category.totalCount > 4 ||
                  category.appIds.length > 4)
                TextButton(
                  onPressed: () => controller.openCategoryBrowse(category),
                  child: Text(
                    'appsCatalogViewAllCategory'.tr,
                    style: TextStyle(
                      color: AppStoreColors.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(height: 1, thickness: 0.5, color: line),
          const SizedBox(height: 12),
          Obx(() {
            controller.catalogApps.length;
            controller.catalogInstallingIds.length;
            final apps = controller.catalogAppsOrderedByIds(category.appIds).take(4).toList();
            if (apps.isEmpty) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12, top: 4),
                child: Text(
                  'appCategoryEmpty'.tr,
                  style: TextStyle(
                    fontSize: 14,
                    color: isDark ? Colors.white38 : const Color(0xFF86868B),
                  ),
                ),
              );
            }
            return CatalogAppGrid(
              itemCount: apps.length,
              itemBuilder: (context, i, _) {
                final app = apps[i];
                return CatalogAppCard(
                  iconUrl: controller.catalogIconUrlFor(app),
                  app: app,
                  actionKey: controller.exploreActionKey(app),
                  isBusy: controller.isCatalogAppInstalling(app.id),
                  catalogAppId: app.id,
                  categoryLabel: category.displayTitleForLocale(),
                  onPrimary: () => onCatalogPrimary(app),
                  onOpen: () => onCatalogOpen(app),
                  onOpenDetail: () {
                    controller.openCatalogDetail(
                      app,
                      openedFrom: AppManagerSection.categories,
                    );
                  },
                );
              },
            );
          }),
        ],
      ),
    );
  }
}

class _MyAppsBody extends StatefulWidget {
  const _MyAppsBody({required this.controller});

  final AppInstallerController controller;

  @override
  State<_MyAppsBody> createState() => _MyAppsBodyState();
}

class _MyAppsBodyState extends State<_MyAppsBody> {
  late final ScrollController _scroll;
  Worker? _scrollToAppWorker;
  final Map<String, GlobalKey> _rowKeys = {};

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController();
    _scrollToAppWorker = ever<int>(
      widget.controller.myAppsScrollToAppTick,
      (_) => _requestScrollToAppIfNeeded(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _requestScrollToAppIfNeeded();
    });
  }

  void _requestScrollToAppIfNeeded() {
    final appId = widget.controller.consumeMyAppsScrollToAppId();
    if (appId == null || appId.isEmpty) return;
    _scrollToApp(appId, retry: 0);
  }

  @override
  void dispose() {
    _scrollToAppWorker?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToApp(String appId, {required int retry}) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final context = _rowKeys[appId]?.currentContext;
      if (context == null) {
        if (retry < 12) {
          _scrollToApp(appId, retry: retry + 1);
        } else {
          _showPendingPostInstallEditDialog();
        }
        return;
      }
      await Scrollable.ensureVisible(
        context,
        alignment: 0.05,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
      if (!mounted) return;
      _showPendingPostInstallEditDialog();
    });
  }

  void _showPendingPostInstallEditDialog() {
    if (!mounted) return;
    final app = widget.controller.takePendingPostInstallEditDescription();
    if (app == null) return;
    if (!widget.controller.canEditAppDescription(app)) return;
    showAppInstallerEditDescriptionDialog(
      context,
      widget.controller,
      app,
      autoFocus: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  'appLibrary'.tr,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: titleColor,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              _CatalogHeaderActions(
                controller: controller,
                onRefresh: controller.refreshCatalogFromHeader,
                isRefreshing: () =>
                    controller.catalogLoading.value ||
                    controller.myAppsRefreshing.value,
              ),
            ],
          ),
        ),
        Expanded(
          child: Obx(() {
            controller.catalogApps.length;
            controller.catalogStoreStatuses.length;
            controller.catalogInstallingIds.length;
            controller.catalogInstallProgress.length;
            controller.catalogInstallPaused.length;
            controller.myAppLocalIconRevisions.length;
            final apps = controller.myAppsAll;
            if (apps.isEmpty) {
              return Center(
                child: Text(
                  'noInstalledApps'.tr,
                  style: TextStyle(
                    fontSize: 14,
                    color: isDark ? Colors.white54 : const Color(0xFF86868B),
                  ),
                ),
              );
            }
            return ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              itemCount: apps.length,
              itemBuilder: (context, index) {
                final app = apps[index];
                // Apps built in via the bundled manifest cannot be uninstalled even after a store update (isCatalogBundled=true)
                final canUninstall = app.isExternal &&
                    !BundledAppService.instance.isManifestBundledId(app.id);
                final canEditDescription = controller.canEditAppDescription(app);
                final updateRemote = controller.catalogUpdateRemoteForLocal(app);
                final updateCatalogId = updateRemote?.id;
                final isUpdateBusy = updateCatalogId != null &&
                    controller.isCatalogAppInstalling(updateCatalogId);
                final rowKey = _rowKeys.putIfAbsent(app.id, GlobalKey.new);
                return KeyedSubtree(
                  key: rowKey,
                  child: AppListItem(
                  app: app,
                  displayName: controller.myAppName(app),
                  displayDescription: controller.myAppDescription(app),
                  showDelistedBadge: controller.localAppIsDelisted(app),
                  showNativeInstallerBadge: app.isNativeInstallerCatalogDelivery,
                  showNewVersionBadge: updateRemote != null,
                  updateCatalogAppId: updateCatalogId,
                  isUpdateBusy: isUpdateBusy,
                  installSessionIconPath: updateCatalogId != null
                      ? controller.catalogInstallSessionIconPath(updateCatalogId)
                      : null,
                  fallbackIconUrl: controller.myAppCatalogIconUrl(app),
                  localIconRevision: controller.myAppLocalIconRevision(app.id),
                  onUpdate: updateRemote != null
                      ? () => unawaited(
                            _runCatalogUpdateFromMyApps(context, controller, updateRemote),
                          )
                      : null,
                  onOpen: () => controller.openApp(app),
                  onCardTap: controller.canOpenMyAppDetail(app)
                      ? () => controller.openMyAppDetail(app)
                      : null,
                  onUninstall: canUninstall ? () => _showUninstallDialog(context, controller, app) : null,
                  onEditDescription: canEditDescription ? () => showAppInstallerEditDescriptionDialog(context, controller, app) : null,
                  ),
                );
              },
            );
          }),
        ),
      ],
    );
  }
}

class _UpdatesBody extends StatelessWidget {
  const _UpdatesBody({required this.controller});

  final AppInstallerController controller;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  'appUpdates'.tr,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: titleColor,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              _CatalogHeaderActions(
                controller: controller,
                onRefresh: controller.refreshCatalogFromHeader,
                isRefreshing: () => controller.catalogLoading.value,
              ),
            ],
          ),
        ),
        Expanded(
          child: Obx(() {
            controller.catalogInstallingIds.length;
            controller.catalogStoreStatuses.length;
            controller.installedApps.length;
            controller.catalogUpdateReleaseNotes.length;
            for (final a in controller.catalogApps) {
              a.id;
              a.version;
            }

            if (controller.catalogLoading.value) {
              return const Center(child: CircularProgressIndicator());
            }
            final items = controller.updateCandidates;
            if (items.isEmpty) {
              return Center(
                child: Text(
                  'appsNoUpdates'.tr,
                  style: TextStyle(
                    fontSize: 14,
                    color: isDark ? Colors.white54 : const Color(0xFF86868B),
                  ),
                ),
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final row = items[index];
                Future<void> runUpdate() async {
                  await controller.installFromCatalog(
                    row.remote,
                    autoConfirmOverwrite: true,
                  );
                }

                return _UpdateListTile(
                  controller: controller,
                  remote: row.remote,
                  localVersion: row.localVersion,
                  isBusy: controller.isCatalogAppInstalling(row.remote.id),
                  catalogAppId: row.remote.id,
                  onOpenDetail: () {
                    controller.openCatalogDetail(
                      row.remote,
                      openedFrom: AppManagerSection.updates,
                      forcePrimaryLabel: 'appUpdateAction'.tr,
                    );
                  },
                  onUpdate: runUpdate,
                );
              },
            );
          }),
        ),
      ],
    );
  }
}

/// Right side of the title bar of the Explore / Categories / My / Updates pages: install app + refresh
class _CatalogHeaderActions extends StatelessWidget {
  const _CatalogHeaderActions({
    required this.controller,
    required this.onRefresh,
    required this.isRefreshing,
  });

  final AppInstallerController controller;
  final Future<void> Function() onRefresh;
  final bool Function() isRefreshing;

  @override
  Widget build(BuildContext context) {
    return Obx(
      () => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ElevatedButton.icon(
            onPressed: controller.isLoading.value
                ? null
                : () => unawaited(_handleHeaderInstallApp(context, controller)),
            icon: controller.isLoading.value
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.add, size: 18),
            label: Text(
              controller.isLoading.value ? 'processing'.tr : 'installApp'.tr,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppStoreColors.primary,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          _CatalogHeaderRefreshButton(
            refreshing: isRefreshing(),
            onRefresh: onRefresh,
          ),
        ],
      ),
    );
  }
}

/// Title bar refresh icon (rotates while running)
class _CatalogHeaderRefreshButton extends StatelessWidget {
  const _CatalogHeaderRefreshButton({
    required this.onRefresh,
    required this.refreshing,
  });

  final Future<void> Function() onRefresh;
  final bool refreshing;

  @override
  Widget build(BuildContext context) {
    return _AnimatedRefreshIconButton(
      refreshing: refreshing,
      onPressed: refreshing ? null : () => unawaited(onRefresh()),
      tooltip: 'appsCatalogRefresh'.tr,
      color: AppStoreColors.primary,
    );
  }
}

class _AnimatedRefreshIconButton extends StatefulWidget {
  const _AnimatedRefreshIconButton({
    required this.refreshing,
    required this.onPressed,
    required this.tooltip,
    required this.color,
  });

  final bool refreshing;
  final VoidCallback? onPressed;
  final String tooltip;
  final Color color;

  @override
  State<_AnimatedRefreshIconButton> createState() => _AnimatedRefreshIconButtonState();
}

class _AnimatedRefreshIconButtonState extends State<_AnimatedRefreshIconButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotation;

  @override
  void initState() {
    super.initState();
    _rotation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _syncRotation();
  }

  @override
  void didUpdateWidget(covariant _AnimatedRefreshIconButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRotation();
  }

  void _syncRotation() {
    if (widget.refreshing) {
      if (!_rotation.isAnimating) _rotation.repeat();
    } else {
      _rotation.stop();
      _rotation.reset();
    }
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: widget.onPressed,
      tooltip: widget.tooltip,
      color: widget.color,
      iconSize: 20,
      icon: RotationTransition(
        turns: _rotation,
        child: const Icon(Icons.refresh),
      ),
    );
  }
}

/// Category "View all" panel (covers the whole main content area via [AppInstallerWindowCategoryBrowseOverlay])
class CategoryBrowsePanel extends StatefulWidget {
  const CategoryBrowsePanel({
    super.key,
    required this.controller,
    required this.category,
    this.coversWindowTitle = false,
  });

  final AppInstallerController controller;
  final AppStoreCategoryDef category;
  final bool coversWindowTitle;

  @override
  State<CategoryBrowsePanel> createState() => _CategoryBrowsePanelState();
}

class _CategoryBrowsePanelState extends State<CategoryBrowsePanel> {
  late final ScrollController _scroll;

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController()..addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 120) {
      widget.controller.loadMoreCategoryBrowse();
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final pageBg = isDark
        ? const Color(0xFF22262A)
        : AppStoreColors.mainPanelBgLight;
    final cardBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final controller = widget.controller;
    final category = widget.category;
    final topInset =
        widget.coversWindowTitle ? kCatalogDetailBackButtonTopGap : 24.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(
            top: topInset,
            bottom: 16,
            right: 24,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: kCatalogDetailBackButtonInset),
                child: CatalogDetailNavBackButton(
                  onTap: controller.closeCategoryBrowse,
                  iconColor: titleColor,
                  pageBackground: pageBg,
                  isDark: isDark,
                  fill: cardBg,
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.only(left: 24),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: category.accent.withValues(alpha: isDark ? 0.24 : 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(category.icon, color: category.accent, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        category.displayTitleForLocale(),
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          letterSpacing: -0.3,
                          color: titleColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    _CatalogHeaderActions(
                      controller: controller,
                      onRefresh: controller.refreshCategoryBrowse,
                      isRefreshing: () => controller.categoryBrowseLoading.value,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Obx(() {
            if (controller.categoryBrowseLoading.value && controller.categoryBrowseApps.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }
            if (controller.categoryBrowseError.value != null &&
                controller.categoryBrowseApps.isEmpty) {
              return _CatalogError(onRetry: controller.refreshCategoryBrowse);
            }
            final apps = controller.categoryBrowseApps;
            if (apps.isEmpty) {
              return Center(
                child: Text(
                  'appCategoryEmpty'.tr,
                  style: TextStyle(color: isDark ? Colors.white54 : const Color(0xFF86868B)),
                ),
              );
            }
            return RefreshIndicator(
              onRefresh: controller.refreshCategoryBrowse,
              child: SingleChildScrollView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Column(
                  children: [
                    CatalogAppGrid(
                      itemCount: apps.length,
                      itemBuilder: (context, index, _) {
                        final app = apps[index];
                        return CatalogAppCard(
                          iconUrl: controller.catalogIconUrlFor(app),
                          app: app,
                          actionKey: controller.exploreActionKey(app),
                          isBusy: controller.isCatalogAppInstalling(app.id),
                          catalogAppId: app.id,
                          categoryLabel: category.displayTitleForLocale(),
                          onPrimary: () async {
                            final key = controller.exploreActionKey(app);
                            if (key == 'unsupported_install') return;
                            if (key == 'installed') {
                              final local = controller.findLocalForCatalogApp(app);
                              if (local != null) await controller.openApp(local);
                              return;
                            }
                            await controller.installFromCatalog(
                              app,
                              autoConfirmOverwrite: key == 'update',
                            );
                          },
                          onOpen: () async {
                            final local = controller.findLocalForCatalogApp(app);
                            if (local != null) await controller.openApp(local);
                          },
                          onOpenDetail: () {
                            controller.openCatalogDetail(
                              app,
                              openedFrom: AppManagerSection.categories,
                            );
                          },
                        );
                      },
                    ),
                    CatalogPagedFooter(
                      loadingMore: controller.categoryBrowseLoadingMore.value,
                      hasMore: controller.categoryBrowseHasMore.value,
                    ),
                  ],
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}

class _CatalogError extends StatelessWidget {
  const _CatalogError({required this.onRetry});

  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, size: 48, color: isDark ? Colors.white38 : Colors.grey),
            const SizedBox(height: 12),
            Text(
              'appsCatalogLoadFailed'.tr,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : const Color(0xFF3A3A3C),
              ),
            ),
            const SizedBox(height: 16),
            TextButton.icon(
              onPressed: () => onRetry(),
              icon: const Icon(Icons.refresh),
              label: Text('appsCatalogRefresh'.tr),
            ),
          ],
        ),
      ),
    );
  }
}

class _UpdateListTile extends StatelessWidget {
  const _UpdateListTile({
    required this.controller,
    required this.remote,
    required this.localVersion,
    required this.isBusy,
    required this.catalogAppId,
    required this.onUpdate,
    required this.onOpenDetail,
  });

  final AppInstallerController controller;
  final CatalogRemoteApp remote;
  final String localVersion;
  final bool isBusy;
  final String catalogAppId;
  final VoidCallback onUpdate;
  final VoidCallback onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final iconUrl = controller.catalogIconUrlFor(remote);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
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
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpenDetail,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: iconUrl.isEmpty
                ? Container(
                    width: 52,
                    height: 52,
                    color: isDark ? Colors.white12 : const Color(0xFFF0F0F5),
                    child: Icon(Icons.apps, color: isDark ? Colors.white38 : Colors.grey),
                  )
                : Image.network(
                    iconUrl,
                    width: 52,
                    height: 52,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 52,
                      height: 52,
                      color: isDark ? Colors.white12 : const Color(0xFFF0F0F5),
                      child: Icon(Icons.apps, color: isDark ? Colors.white38 : Colors.grey),
                    ),
                  ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        () {
                          final locale = Get.locale?.toLanguageTag() ?? 'zh';
                          final display = remote.nameForLocale(locale).trim();
                          return display.isNotEmpty ? display : remote.name;
                        }(),
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: titleColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (remote.isNativeInstallerDelivery) ...[
                      const SizedBox(width: 8),
                      const CatalogInstallerDeliveryBadge(compact: true),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'appsUpdateCurrentVersion'.trParams({
                    'version': AppsCatalogVersionDisplay.stripLeadingV(localVersion),
                  }),
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white70 : const Color(0xFF6E6E73),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'appsUpdateLatestVersion'.trParams({
                    'version': AppsCatalogVersionDisplay.stripLeadingV(remote.version),
                  }),
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white70 : const Color(0xFF6E6E73),
                  ),
                ),
                Obx(() {
                  controller.catalogUpdateReleaseNotes[remote.id];
                  final notes =
                      controller.updateReleaseNotesForCatalogApp(remote.id);
                  if (notes == null) return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 8),
                      Text(
                        'appsUpdateReleaseNotesTitle'.tr,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white70 : const Color(0xFF6E6E73),
                        ),
                      ),
                      const SizedBox(height: 4),
                      AppStoreMarkdownPreview(
                        data: notes,
                        textColor: isDark ? Colors.white54 : const Color(0xFF86868B),
                        maxLines: 2,
                        fontSize: 12,
                        lineHeight: 1.35,
                      ),
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: GestureDetector(
                          onTap: onOpenDetail,
                          behavior: HitTestBehavior.opaque,
                          child: Text(
                            'appsDetailShowMore'.tr,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: isDark
                                  ? AppStoreColors.actionOpenDark
                                  : AppStoreColors.actionOpen,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                }),
              ],
            ),
          ),
                const SizedBox(width: 18),
                CatalogInstallProgressButton(
                  label: 'appUpdateAction'.tr,
                  isBusy: isBusy,
                  onPressed: onUpdate,
                  layout: CatalogInstallProgressButtonLayout.listTile,
                  catalogAppId: catalogAppId,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void _showUninstallDialog(BuildContext context, AppInstallerController controller, AppInfo app) {
  showDialog(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('confirmUninstall'.tr),
      content: Text('confirmUninstallMsg'.trParams({'name': app.name})),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('cancel'.tr),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            controller.uninstallApp(app);
          },
          style: TextButton.styleFrom(
            foregroundColor: AppStoreColors.destructive,
          ),
          child: Text('uninstall'.tr),
        ),
      ],
    ),
  );
}
