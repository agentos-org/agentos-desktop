import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/apps_catalog/apps_catalog_models.dart';
import '../app_store_dialogs.dart';
import '../controllers/app_installer_controller.dart';
import '../app_store_colors.dart';
import '../data/app_store_category_catalog.dart';
import '../detail/catalog_detail_overlay.dart';
import '../pages/app_installer_page.dart' show CategoryBrowsePanel;
import 'catalog_detail_layout.dart';

export '../detail/catalog_detail_overlay.dart'
    show catalogDetailPanelWidthOrNull, catalogDetailUsesSplitLayout;

/// Same as [kAppStoreSidebarWidth]; kept for external references.
const double kAppInstallerSidebarWidth = kAppStoreSidebarWidth;

/// Slide-in/slide-out duration of the details
const Duration kCatalogDetailSlideDuration = Duration(milliseconds: 280);

/// Resolve the current detail app (the updates page may use the enriched item in [updateCandidates])
CatalogRemoteApp resolveCatalogDetailApp(AppInstallerController controller) {
  final detail = controller.catalogDetailApp.value!;
  if (controller.catalogDetailOpenedFrom.value == AppManagerSection.updates) {
    for (final row in controller.updateCandidates) {
      if (row.remote.id == detail.id) return row.remote;
    }
  }
  if (controller.catalogDetailOpenedFrom.value == AppManagerSection.myApps) {
    final local = controller.catalogDetailLocalApp.value;
    if (local != null) {
      final updateRemote = controller.catalogUpdateRemoteForLocal(local);
      if (updateRemote != null) return updateRemote;
    }
  }
  return detail;
}

/// Attached to [AppWindow]: category "View all" overlay (same slide animation and coverage as detail).
class AppInstallerWindowCategoryBrowseOverlay extends StatefulWidget {
  const AppInstallerWindowCategoryBrowseOverlay({super.key});

  @override
  State<AppInstallerWindowCategoryBrowseOverlay> createState() =>
      _AppInstallerWindowCategoryBrowseOverlayState();
}

class _AppInstallerWindowCategoryBrowseOverlayState
    extends State<AppInstallerWindowCategoryBrowseOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slide;
  late final Animation<Offset> _offset;
  AppStoreCategoryDef? _visibleCategory;
  Worker? _browseWorker;

  AppInstallerController get _controller => Get.find<AppInstallerController>();

  @override
  void initState() {
    super.initState();
    _slide = AnimationController(vsync: this, duration: kCatalogDetailSlideDuration);
    _offset = Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _slide,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ));

    _browseWorker =
        ever<AppStoreCategoryDef?>(_controller.categoryBrowseCategory, _onBrowseChanged);
    _onBrowseChanged(_controller.categoryBrowseCategory.value);
  }

  void _onBrowseChanged(AppStoreCategoryDef? next) {
    if (!mounted) return;
    if (next != null) {
      setState(() => _visibleCategory = next);
      _slide.forward();
      return;
    }
    if (_visibleCategory == null) return;
    _slide.reverse().then((_) {
      if (!mounted) return;
      if (_controller.categoryBrowseCategory.value == null) {
        setState(() => _visibleCategory = null);
      }
    });
  }

  @override
  void dispose() {
    _browseWorker?.dispose();
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      _controller.categoryBrowseCategory.value;
      if (_controller.categoryBrowseCategory.value == null) {
        if (_visibleCategory == null) return const SizedBox.shrink();
      }
      final category = _controller.categoryBrowseCategory.value ?? _visibleCategory!;

      final isDark = Theme.of(context).brightness == Brightness.dark;
      final bg = isDark
          ? const Color(0xFF22262A)
          : AppStoreColors.mainPanelBgLight;

      return Positioned(
        top: 0,
        left: kAppStoreSidebarWidth,
        right: 0,
        bottom: 0,
        child: SlideTransition(
          position: _offset,
          child: ColoredBox(
            color: bg,
            child: CategoryBrowsePanel(
              key: ValueKey<String>(category.sectionId),
              controller: _controller,
              category: category,
              coversWindowTitle: true,
            ),
          ),
        ),
      );
    });
  }
}

/// Attached to [AppWindow]: catalog detail overlay.
class AppInstallerWindowCatalogDetailOverlay extends StatefulWidget {
  const AppInstallerWindowCatalogDetailOverlay({super.key});

  @override
  State<AppInstallerWindowCatalogDetailOverlay> createState() =>
      _AppInstallerWindowCatalogDetailOverlayState();
}

class _AppInstallerWindowCatalogDetailOverlayState
    extends State<AppInstallerWindowCatalogDetailOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slide;
  late final Animation<Offset> _offset;
  CatalogRemoteApp? _visibleApp;
  Worker? _detailWorker;

  AppInstallerController get _controller => Get.find<AppInstallerController>();

  @override
  void initState() {
    super.initState();
    _slide = AnimationController(vsync: this, duration: kCatalogDetailSlideDuration);
    _offset = Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _slide,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ));

    _detailWorker = ever<CatalogRemoteApp?>(_controller.catalogDetailApp, _onDetailChanged);
    _onDetailChanged(_controller.catalogDetailApp.value);
  }

  void _onDetailChanged(CatalogRemoteApp? next) {
    if (!mounted) return;
    if (next != null) {
      setState(() => _visibleApp = resolveCatalogDetailApp(_controller));
      _slide.forward();
      return;
    }
    if (_visibleApp == null) return;
    _slide.reverse().then((_) {
      if (!mounted) return;
      if (_controller.catalogDetailApp.value == null) {
        setState(() => _visibleApp = null);
      }
    });
  }

  @override
  void dispose() {
    _detailWorker?.dispose();
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      _controller.installedApps.length;
      _controller.bundledApps.length;
      _controller.catalogDetailApp.value;
      if (_controller.catalogDetailApp.value == null) {
        if (_visibleApp == null) return const SizedBox.shrink();
      }
      final app = _controller.catalogDetailApp.value == null
          ? _visibleApp!
          : resolveCatalogDetailApp(_controller);

      final onPrimary = () => handleCatalogDetailPrimary(context, _controller);

      // Judge the column count with the actual constraints of the window's main content area (MediaQuery is the full-screen width and would misjudge half-width)
      return Positioned(
        top: 0,
        left: kAppStoreSidebarWidth,
        right: 0,
        bottom: 0,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final panelW =
                catalogDetailPanelWidthOrNull(constraints.maxWidth);
            return SlideTransition(
              position: _offset,
              child: CatalogDetailOverlay(
                controller: _controller,
                app: app,
                onPrimary: onPrimary,
                coversWindowTitle: true,
                panelWidth: panelW,
              ),
            );
          },
        ),
      );
    });
  }
}
