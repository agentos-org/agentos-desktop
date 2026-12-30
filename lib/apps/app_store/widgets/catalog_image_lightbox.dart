import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../app_store_colors.dart';
import '../controllers/app_installer_controller.dart';
import 'catalog_detail_layout.dart';

/// Detail screenshot preview entry: network image or local file.
class CatalogLightboxImage {
  const CatalogLightboxImage.network(this.url) : filePath = null;
  const CatalogLightboxImage.file(this.filePath) : url = null;

  final String? url;
  final String? filePath;

  bool get isValid =>
      (url != null && url!.trim().isNotEmpty) ||
      (filePath != null && filePath!.trim().isNotEmpty);
}

/// Screenshot preview session currently open.
class CatalogLightboxSession {
  const CatalogLightboxSession({
    required this.images,
    required this.initialIndex,
    required this.appName,
  });

  final List<CatalogLightboxImage> images;
  final int initialIndex;
  final String appName;
}

/// Slide-in duration of the screenshot preview overlay (consistent with details / version history).
const Duration kCatalogLightboxSlideDuration = Duration(milliseconds: 280);

/// Attached inside the detail overlay: fills the detail main area without covering the whole AgentOS desktop.
class CatalogImageLightboxPanel extends StatefulWidget {
  const CatalogImageLightboxPanel({super.key, required this.controller});

  final AppInstallerController controller;

  @override
  State<CatalogImageLightboxPanel> createState() =>
      _CatalogImageLightboxPanelState();
}

class _CatalogImageLightboxPanelState extends State<CatalogImageLightboxPanel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slide;
  late final Animation<Offset> _offset;
  CatalogLightboxSession? _visibleSession;
  Worker? _sessionWorker;

  @override
  void initState() {
    super.initState();
    _slide = AnimationController(
      vsync: this,
      duration: kCatalogLightboxSlideDuration,
    );
    _offset = Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
        .animate(
          CurvedAnimation(
            parent: _slide,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
        );

    _sessionWorker = ever<CatalogLightboxSession?>(
      widget.controller.catalogLightbox,
      _onSessionChanged,
    );
    _onSessionChanged(widget.controller.catalogLightbox.value);
  }

  void _onSessionChanged(CatalogLightboxSession? next) {
    if (!mounted) return;
    if (next != null) {
      setState(() => _visibleSession = next);
      _slide.forward(from: 0);
      return;
    }
    if (_visibleSession == null) return;
    _slide.reverse().then((_) {
      if (!mounted) return;
      if (widget.controller.catalogLightbox.value == null) {
        setState(() => _visibleSession = null);
      }
    });
  }

  @override
  void dispose() {
    _sessionWorker?.dispose();
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _visibleSession;
    if (session == null) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? const Color(0xFF22262A)
        : AppStoreColors.mainPanelBgLight;

    return Positioned.fill(
      child: SlideTransition(
        position: _offset,
        child: ColoredBox(
          color: bg,
          child: _CatalogImageLightboxBody(
            key: ValueKey<Object>(session),
            session: session,
            pageBackground: bg,
            onClose: widget.controller.closeCatalogLightbox,
          ),
        ),
      ),
    );
  }
}

class _CatalogImageLightboxBody extends StatefulWidget {
  const _CatalogImageLightboxBody({
    super.key,
    required this.session,
    required this.pageBackground,
    required this.onClose,
  });

  final CatalogLightboxSession session;
  final Color pageBackground;
  final VoidCallback onClose;

  @override
  State<_CatalogImageLightboxBody> createState() =>
      _CatalogImageLightboxBodyState();
}

class _CatalogImageLightboxBodyState extends State<_CatalogImageLightboxBody> {
  static const double _minScale = 1.0;
  static const double _maxScale = 4.0;
  static const double _zoomStep = 0.35;

  late final PageController _pageController;
  late final TransformationController _transformController;
  late int _index;
  double _scale = 1.0;

  List<CatalogLightboxImage> get _images => widget.session.images;

  @override
  void initState() {
    super.initState();
    _index = widget.session.initialIndex.clamp(0, _images.length - 1);
    _pageController = PageController(initialPage: _index);
    _transformController = TransformationController();
    _transformController.addListener(_onTransformChanged);
  }

  @override
  void dispose() {
    _transformController.removeListener(_onTransformChanged);
    _transformController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    final next = _transformController.value.getMaxScaleOnAxis();
    if ((next - _scale).abs() > 0.01) {
      setState(() => _scale = next);
    }
  }

  void _resetZoom() {
    _transformController.value = Matrix4.identity();
    setState(() => _scale = 1.0);
  }

  void _setScale(double target, {Offset? focal}) {
    final clamped = target.clamp(_minScale, _maxScale);
    final current = _transformController.value.getMaxScaleOnAxis();
    if ((clamped - current).abs() < 0.001) return;

    if (clamped <= _minScale + 0.001) {
      _resetZoom();
      return;
    }

    final scene =
        focal ??
        Offset(
          MediaQuery.sizeOf(context).width / 2,
          MediaQuery.sizeOf(context).height / 2,
        );
    final matrix = _transformController.value.clone();
    final focalScene = MatrixUtils.transformPoint(
      Matrix4.inverted(matrix),
      scene,
    );
    _transformController.value = Matrix4.identity()
      ..translateByDouble(scene.dx, scene.dy, 0, 1)
      ..scaleByDouble(clamped, clamped, 1, 1)
      ..translateByDouble(-focalScene.dx, -focalScene.dy, 0, 1);
    setState(() => _scale = clamped);
  }

  void _zoomBy(double delta) => _setScale(_scale + delta);

  void _goTo(int index) {
    if (index < 0 || index >= _images.length || index == _index) return;
    _resetZoom();
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  void _prev() {
    if (_index <= 0) return;
    _goTo(_index - 1);
  }

  void _next() {
    if (_index >= _images.length - 1) return;
    _goTo(_index + 1);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _prev();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _next();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.numpadAdd ||
        key == LogicalKeyboardKey.add) {
      _zoomBy(_zoomStep);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      _zoomBy(-_zoomStep);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0) {
      _resetZoom();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildImage(CatalogLightboxImage image) {
    if (image.filePath != null) {
      return Image.file(
        File(image.filePath!),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => const _LightboxBrokenImage(),
      );
    }
    return Image.network(
      image.url!,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, __, ___) => const _LightboxBrokenImage(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final count = _images.length;

    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 16, 8),
            child: Row(
              children: [
                CatalogDetailNavBackButton(
                  onTap: widget.onClose,
                  iconColor: titleColor,
                  pageBackground: widget.pageBackground,
                  isDark: isDark,
                  fill: isDark ? const Color(0xFF1C1C1E) : Colors.white,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.session.appName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  controller: _pageController,
                  itemCount: count,
                  onPageChanged: (i) {
                    _resetZoom();
                    setState(() => _index = i);
                  },
                  physics: _scale > 1.05
                      ? const NeverScrollableScrollPhysics()
                      : const ClampingScrollPhysics(),
                  itemBuilder: (context, index) {
                    return Listener(
                      onPointerSignal: (signal) {
                        if (signal is! PointerScrollEvent) return;
                        final dy = signal.scrollDelta.dy;
                        if (dy == 0) return;
                        _setScale(
                          _scale + (dy > 0 ? -_zoomStep : _zoomStep),
                          focal: signal.localPosition,
                        );
                      },
                      child: InteractiveViewer(
                        transformationController: _transformController,
                        minScale: _minScale,
                        maxScale: _maxScale,
                        clipBehavior: Clip.hardEdge,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 56,
                              vertical: 12,
                            ),
                            child: _buildImage(_images[index]),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                Positioned(
                  left: 12,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: _index > 0 ? 1 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: IgnorePointer(
                        ignoring: _index <= 0,
                        child: _LightboxNavButton(
                          icon: Icons.chevron_left,
                          isDark: isDark,
                          onPressed: _prev,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 12,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: _index < count - 1 ? 1 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: IgnorePointer(
                        ignoring: _index >= count - 1,
                        child: _LightboxNavButton(
                          icon: Icons.chevron_right,
                          isDark: isDark,
                          onPressed: _next,
                        ),
                      ),
                    ),
                  ),
                ),
                if (count > 1)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 16,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(count, (i) {
                        final active = i == _index;
                        return GestureDetector(
                          onTap: () => _goTo(i),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            width: active ? 20 : 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: active
                                  ? AppStoreColors.primary
                                  : (isDark
                                        ? Colors.white30
                                        : const Color(0xFFD1D5DB)),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _LightboxZoomChip(
                  icon: Icons.remove_rounded,
                  enabled: _scale > _minScale,
                  isDark: isDark,
                  onPressed: () => _zoomBy(-_zoomStep),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    '${(_scale * 100).round()}%',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: isDark ? Colors.white70 : const Color(0xFF6B7280),
                    ),
                  ),
                ),
                _LightboxZoomChip(
                  icon: Icons.add_rounded,
                  enabled: _scale < _maxScale,
                  isDark: isDark,
                  onPressed: () => _zoomBy(_zoomStep),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LightboxBrokenImage extends StatelessWidget {
  const _LightboxBrokenImage();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 160,
      height: 160,
      child: Center(
        child: Icon(Icons.broken_image_outlined, size: 48, color: Colors.grey),
      ),
    );
  }
}

class _LightboxNavButton extends StatelessWidget {
  const _LightboxNavButton({
    required this.icon,
    required this.isDark,
    required this.onPressed,
  });

  final IconData icon;
  final bool isDark;
  final VoidCallback onPressed;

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
        onTap: onPressed,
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

class _LightboxZoomChip extends StatelessWidget {
  const _LightboxZoomChip({
    required this.icon,
    required this.enabled,
    required this.isDark,
    required this.onPressed,
  });

  final IconData icon;
  final bool enabled;
  final bool isDark;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isDark ? const Color(0xFF2C2C2E) : Colors.white,
      shape: const CircleBorder(),
      elevation: isDark ? 0 : 1,
      shadowColor: Colors.black12,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: enabled ? onPressed : null,
        child: SizedBox(
          width: 36,
          height: 36,
          child: Icon(
            icon,
            size: 20,
            color: enabled
                ? (isDark ? Colors.white : const Color(0xFF374151))
                : (isDark ? Colors.white24 : const Color(0xFFD1D5DB)),
          ),
        ),
      ),
    );
  }
}
