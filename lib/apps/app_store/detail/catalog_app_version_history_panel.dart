import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

import '../../../services/apps_catalog/apps_catalog_models.dart';
import '../../../services/apps_catalog/shared/apps_catalog_version_display.dart';
import '../app_store_colors.dart';
import '../controllers/app_installer_controller.dart';
import '../widgets/catalog_detail_layout.dart';
import '../widgets/catalog_paged_footer.dart';
import '../widgets/collapsible_release_notes.dart';

/// Slide-in duration of the version history side panel
const Duration kCatalogVersionHistorySlideDuration = Duration(milliseconds: 280);

/// Version history side panel inside the details (covers the detail main area, modeled on the macOS App Store)
class CatalogAppVersionHistoryPanel extends StatefulWidget {
  const CatalogAppVersionHistoryPanel({super.key, required this.controller});

  final AppInstallerController controller;

  @override
  State<CatalogAppVersionHistoryPanel> createState() => _CatalogAppVersionHistoryPanelState();
}

class _CatalogAppVersionHistoryPanelState extends State<CatalogAppVersionHistoryPanel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slide;
  late final Animation<Offset> _offset;
  late final ScrollController _scroll;
  bool _mountedVisible = false;
  Worker? _visibleWorker;

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController()..addListener(_onScroll);
    _slide = AnimationController(vsync: this, duration: kCatalogVersionHistorySlideDuration);
    _offset = Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _slide,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ));

    _visibleWorker = ever<bool>(widget.controller.catalogVersionHistoryVisible, _onVisibleChanged);
    _onVisibleChanged(widget.controller.catalogVersionHistoryVisible.value);
  }

  void _onVisibleChanged(bool visible) {
    if (!mounted) return;
    if (visible) {
      setState(() => _mountedVisible = true);
      _slide.forward();
      return;
    }
    if (!_mountedVisible) return;
    _slide.reverse().then((_) {
      if (!mounted) return;
      if (!widget.controller.catalogVersionHistoryVisible.value) {
        setState(() => _mountedVisible = false);
      }
    });
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 80) {
      widget.controller.loadMoreCatalogVersionHistory();
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _visibleWorker?.dispose();
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_mountedVisible) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? const Color(0xFF22262A)
        : AppStoreColors.mainPanelBgLight;
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final secondary = isDark ? Colors.white70 : const Color(0xFF6B7280);
    final linkColor = AppStoreColors.actionLinkFor(
      isDark ? Brightness.dark : Brightness.light,
    );
    final cardBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;

    return Positioned.fill(
      child: SlideTransition(
        position: _offset,
        child: ColoredBox(
          color: bg,
          child: Obx(() {
            widget.controller.catalogVersionHistoryLoadingMore.value;
            final versions = widget.controller.catalogVersionHistoryItems;
            final loading = widget.controller.catalogVersionHistoryLoading.value;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ColoredBox(
                  color: bg,
                  child: Padding(
                    padding: const EdgeInsets.only(
                      top: kCatalogDetailBackButtonTopGap,
                      bottom: 16,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(left: kCatalogDetailBackButtonInset),
                          child: _VersionHistoryBackButton(
                            onTap: widget.controller.closeCatalogVersionHistory,
                            titleColor: titleColor,
                            isDark: isDark,
                            pageBackground: bg,
                            buttonBackground: cardBg,
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            kCatalogDetailContentLeftInset,
                            12,
                            kCatalogDetailContentRightInset,
                            0,
                          ),
                          child: Text(
                            'appsDetailVersionHistory'.tr,
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                              letterSpacing: -0.5,
                              color: titleColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: loading && versions.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : versions.isEmpty
                          ? Center(
                              child: Text(
                                'appsDetailNoReleaseNotes'.tr,
                                style: TextStyle(color: secondary),
                              ),
                            )
                          : RefreshIndicator(
                              onRefresh: widget.controller.refreshCatalogVersionHistory,
                              child: ListView.separated(
                                controller: _scroll,
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: EdgeInsets.fromLTRB(
                                  kCatalogDetailContentLeftInset,
                                  8,
                                  kCatalogDetailContentRightInset,
                                  16,
                                ),
                                itemCount: versions.length + 1,
                                separatorBuilder: (_, index) {
                                  if (index >= versions.length - 1) {
                                    return const SizedBox.shrink();
                                  }
                                  return Divider(
                                    height: 1,
                                    color: isDark ? Colors.white12 : const Color(0xFFE5E7EB),
                                  );
                                },
                                itemBuilder: (context, index) {
                                  if (index >= versions.length) {
                                    return CatalogPagedFooter(
                                      loadingMore: widget.controller
                                          .catalogVersionHistoryLoadingMore.value,
                                      hasMore: widget.controller
                                          .catalogVersionHistoryHasMore.value,
                                    );
                                  }
                                  return _VersionHistoryListTile(
                                    version: versions[index],
                                    titleColor: titleColor,
                                    secondary: secondary,
                                    linkColor: linkColor,
                                  );
                                },
                              ),
                            ),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }
}

class _VersionHistoryBackButton extends StatelessWidget {
  const _VersionHistoryBackButton({
    required this.onTap,
    required this.titleColor,
    required this.isDark,
    required this.pageBackground,
    required this.buttonBackground,
  });

  final VoidCallback onTap;
  final Color titleColor;
  final bool isDark;
  final Color pageBackground;
  final Color buttonBackground;

  @override
  Widget build(BuildContext context) {
    return CatalogDetailNavBackButton(
      onTap: onTap,
      iconColor: titleColor,
      pageBackground: pageBackground,
      isDark: isDark,
      fill: buttonBackground,
    );
  }
}

class _VersionHistoryListTile extends StatefulWidget {
  const _VersionHistoryListTile({
    required this.version,
    required this.titleColor,
    required this.secondary,
    required this.linkColor,
  });

  final CatalogAppVersionInfo version;
  final Color titleColor;
  final Color secondary;
  final Color linkColor;

  @override
  State<_VersionHistoryListTile> createState() => _VersionHistoryListTileState();
}

class _VersionHistoryListTileState extends State<_VersionHistoryListTile> {
  static const int _collapsedMaxLines = 2;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final notes = widget.version.releaseNotes.trim().isNotEmpty
        ? widget.version.releaseNotes.trim()
        : 'appsDetailNoReleaseNotes'.tr;
    final dateLabel = _formatCatalogYmd(widget.version.createdAt);
    final versionLabel =
        AppsCatalogVersionDisplay.stripLeadingV(widget.version.version);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                versionLabel,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: widget.titleColor,
                ),
              ),
              const Spacer(),
              Text(
                dateLabel,
                style: TextStyle(fontSize: 14, color: widget.secondary),
              ),
            ],
          ),
          const SizedBox(height: 8),
          CollapsibleReleaseNotes(
            text: notes,
            expanded: _expanded,
            onToggle: () => setState(() => _expanded = !_expanded),
            titleColor: widget.titleColor,
            linkColor: widget.linkColor,
            maxLines: _collapsedMaxLines,
            toggleAtBottom: false,
          ),
        ],
      ),
    );
  }
}

String _formatCatalogYmd(String? iso) {
  if (iso == null || iso.trim().isEmpty) return '—';
  try {
    return DateFormat('yyyy-MM-dd').format(DateTime.parse(iso).toLocal());
  } catch (_) {
    final s = iso.trim();
    return s.length >= 10 ? s.substring(0, 10) : s;
  }
}
