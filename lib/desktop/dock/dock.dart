import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../apps/_framework/app_asset_icon.dart';
import '../../apps/_framework/app_info.dart';
import '../../apps/_framework/catalog_native_installer_icon_ring.dart';
import '../window_manager/system_provider.dart';

/// Dock context menu constants
class _DockContextMenu {
  /// Menu item height
  static const double itemHeight = 28.0;
  /// left offset of the Tooltip
  static const double tooltipLeftOffset = 78.0;
  /// Icon height (used for the vertical centering calculation)
  static const double iconHeight = 56.0;
}

/// Show a Dock-style context menu
Future<T?> showDockContextMenu<T>({
  required BuildContext context,
  required Offset iconPosition,
  required List<DockMenuItem<T>> items,
}) {
  final overlay = Overlay.of(context);
  late OverlayEntry entry;
  final completer = Completer<T?>();
  
  // Compute the total menu height for vertical centering
  final menuHeight = items.length * _DockContextMenu.itemHeight + 
      (items.length - 1) * 1.0 + // Divider height
      8.0; // Top and bottom padding
  
  // Menu position: left is the same as the Tooltip, and top is vertically centered with the icon
  final menuLeft = iconPosition.dx + _DockContextMenu.tooltipLeftOffset;
  final iconCenterY = iconPosition.dy + _DockContextMenu.iconHeight / 2;
  final menuTop = iconCenterY - menuHeight / 2;
  
  entry = OverlayEntry(
    builder: (context) => Stack(
      children: [
        // Click a blank area to close the menu
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              entry.remove();
              completer.complete(null);
            },
          ),
        ),
        // Menu content
        Positioned(
          left: menuLeft,
          top: menuTop,
          child: _DockContextMenuWidget<T>(
            items: items,
            onSelected: (value) {
              entry.remove();
              completer.complete(value);
            },
          ),
        ),
      ],
    ),
  );
  
  overlay.insert(entry);
  return completer.future;
}

/// Menu item data
class DockMenuItem<T> {
  final T value;
  final String label;
  final bool showArrow; // Whether to show the right arrow (used for submenus)
  
  const DockMenuItem({
    required this.value, 
    required this.label,
    this.showArrow = false,
  });
}

/// Dock context menu component
class _DockContextMenuWidget<T> extends StatelessWidget {
  final List<DockMenuItem<T>> items;
  final ValueChanged<T> onSelected;
  
  const _DockContextMenuWidget({
    required this.items,
    required this.onSelected,
  });
  
  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Container(
            constraints: const BoxConstraints(minWidth: 100),
            decoration: BoxDecoration(
              color: const Color(0xFF2D2D2D).withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.08),
                width: 0.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.4),
                  blurRadius: 15,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: IntrinsicWidth(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _buildItems(),
              ),
            ),
          ),
        ),
      ),
    );
  }
  
  List<Widget> _buildItems() {
    final widgets = <Widget>[];
    for (int i = 0; i < items.length; i++) {
      widgets.add(_DockContextMenuItemWidget<T>(
        item: items[i],
        onTap: () => onSelected(items[i].value),
      ));
      // Add dividers between items (none after the last item)
      if (i < items.length - 1) {
        widgets.add(Container(
          height: 1,
          margin: const EdgeInsets.symmetric(horizontal: 8),
          color: Colors.white.withValues(alpha: 0.1),
        ));
      }
    }
    return widgets;
  }
}

/// Dock context menu item component
class _DockContextMenuItemWidget<T> extends StatefulWidget {
  final DockMenuItem<T> item;
  final VoidCallback onTap;
  
  const _DockContextMenuItemWidget({
    required this.item,
    required this.onTap,
  });
  
  @override
  State<_DockContextMenuItemWidget<T>> createState() => _DockContextMenuItemWidgetState<T>();
}

class _DockContextMenuItemWidgetState<T> extends State<_DockContextMenuItemWidget<T>> {
  bool _isHovered = false;
  
  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          height: _DockContextMenu.itemHeight,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          margin: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: _isHovered 
                ? Colors.blue.withValues(alpha: 0.8) 
                : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                widget.item.label,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: _isHovered ? 1.0 : 0.9),
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                ),
              ),
              if (widget.item.showArrow)
                Icon(
                  Icons.chevron_right,
                  color: Colors.white.withValues(alpha: 0.6),
                  size: 16,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Drag data class
class _DragData {
  final int index;
  const _DragData({required this.index});
}

/// Dock component
/// Fixed on the left side of the screen, arranged vertically
/// Fixed at the top: launchpad button + show desktop button
/// Middle: system apps (always shown, supporting drag-and-drop reordering in edit mode)
/// Lower part: running external apps
class Dock extends StatelessWidget {
  const Dock({super.key});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 12,
      top: 32,
      bottom: 12,
      // Use GetBuilder to respond to update() calls, while using Obx internally to respond to reactive variables
      child: GetBuilder<SystemController>(
        builder: (system) {
          final systemApps = system.orderedSystemApps;
          final externalApps = system.orderedExternalApps;
          
          return Obx(() {
            final isLaunchpadVisible = system.isLaunchpadVisible;
            final isDockEditMode = system.isDockEditMode;
            
            return GestureDetector(
              // Click a blank area of the dock to exit edit mode
              onTap: () {
                if (isDockEditMode) {
                  system.exitDockEditMode();
                }
              },
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: Container(
                    width: 80,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.15),
                        width: 0.5,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        // ==================== Fixed system buttons at the top ====================
                        _SystemButton(
                          icon: Icons.apps_rounded,
                          tooltip: 'launchpad'.tr,
                          isActive: isLaunchpadVisible,
                          onTap: () => system.toggleLaunchpad(),
                        ),
                        const SizedBox(height: 4),
                        _SystemButton(
                          icon: Icons.desktop_windows_rounded,
                          tooltip: 'showDesktop'.tr,
                          isActive: false,
                          onTap: () => system.toggleDesktopMode(),
                        ),
                        
                        // ==================== System apps divider ====================
                        if (systemApps.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Container(
                            width: 56,
                            height: 1,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(0.5),
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        
                        // ==================== System apps area ====================
                        _SystemAppsSection(
                          apps: systemApps,
                          isEditMode: isDockEditMode,
                        ),
                        
                        // ==================== External apps divider ====================
                        if (externalApps.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Container(
                            width: 56,
                            height: 1,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(0.5),
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        
                        // ==================== External apps area ====================
                        if (externalApps.isNotEmpty)
                          Expanded(
                            child: OverflowBox(
                              maxWidth: 80,
                              alignment: Alignment.center,
                              child: SizedBox(
                                width: 80,
                                child: ClipRect(
                                  child: _ExternalAppsSection(
                                    apps: externalApps,
                                    isEditMode: isDockEditMode,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          });
        },
      ),
    );
  }
}

/// System apps area component
/// Supports drag-and-drop reordering in edit mode
class _SystemAppsSection extends StatefulWidget {
  final List<AppInfo> apps;
  final bool isEditMode;

  const _SystemAppsSection({
    required this.apps,
    required this.isEditMode,
  });

  @override
  State<_SystemAppsSection> createState() => _SystemAppsSectionState();
}

class _SystemAppsSectionState extends State<_SystemAppsSection> {
  int? _draggedIndex;
  int? _targetIndex;
  // Direction in which the target icon moves: 1 means move down, -1 means move up, 0 means no movement
  int _targetMoveDirection = 0;

  @override
  Widget build(BuildContext context) {
    if (widget.apps.isEmpty) {
      return const SizedBox.shrink();
    }

    final system = Get.find<SystemController>();

    return Obx(() {
      // Use Obx to make sure the focus state updates reactively
      final focusedWindowId = system.focusedWindowId;
      final focusedWindow = focusedWindowId != null 
          ? system.getWindow(focusedWindowId) 
          : null;
      final focusedAppId = focusedWindow?.appId;

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(widget.apps.length, (index) {
          final app = widget.apps[index];
          
          final isFocused = focusedAppId == app.id;
          final hasRunningWindow = system.hasRunningWindow(app.id);

          if (widget.isEditMode) {
            // Edit mode: supports drag and drop
            return _DraggableSystemAppIcon(
              key: ValueKey(app.id),
              app: app,
              index: index,
              isFocused: isFocused,
              hasRunningWindow: hasRunningWindow,
              isDragging: _draggedIndex == index,
              isTargeted: _targetIndex == index,
              targetMoveDirection: _targetIndex == index ? _targetMoveDirection : 0,
              onDragStarted: () {
                setState(() {
                  _draggedIndex = index;
                });
              },
              onDragEnd: () {
                setState(() {
                  _draggedIndex = null;
                  _targetIndex = null;
                  _targetMoveDirection = 0;
                });
              },
              onDragUpdate: (draggedIndex, targetIndex, dragCenterY, targetCenterY, targetTop, targetBottom) {
                setState(() {
                  // Determine whether the center point of the dragged icon is within the range of the target icon
                  if (dragCenterY < targetTop || dragCenterY > targetBottom) {
                    // The center point of the dragged icon is not within the target icon's range, so the target returns to its original position
                    _targetIndex = null;
                    _targetMoveDirection = 0;
                  } else {
                    _targetIndex = targetIndex;
                    // Decide the move direction from the relative position of the dragged icon's center point and the target icon's center point
                    if (dragCenterY < targetCenterY) {
                      // The dragged icon is above, so the target icon moves down
                      _targetMoveDirection = 1;
                    } else {
                      // The dragged icon is below, so the target icon moves up
                      _targetMoveDirection = -1;
                    }
                  }
                });
              },
              onDragTargetLeave: () {
                if (_targetIndex == index) {
                  setState(() {
                    _targetIndex = null;
                    _targetMoveDirection = 0;
                  });
                }
              },
              onReorder: (oldIndex, newIndex) {
                // Clean up the local UI state before the data update, to avoid stale indexes affecting the rendering of new data on rebuild
                setState(() {
                  _draggedIndex = null;
                  _targetIndex = null;
                  _targetMoveDirection = 0;
                });
                system.reorderSystemApp(oldIndex, newIndex);
              },
            );
          } else {
            // Normal mode
            return _SystemAppDockIcon(
              key: ValueKey(app.id),
              app: app,
              isFocused: isFocused,
              hasRunningWindow: hasRunningWindow,
            );
          }
        }),
      );
    });
  }
}

/// External apps area component
/// Supports drag-and-drop reordering in edit mode
class _ExternalAppsSection extends StatefulWidget {
  final List<AppInfo> apps;
  final bool isEditMode;

  const _ExternalAppsSection({
    required this.apps,
    required this.isEditMode,
  });

  @override
  State<_ExternalAppsSection> createState() => _ExternalAppsSectionState();
}

class _ExternalAppsSectionState extends State<_ExternalAppsSection> {
  int? _draggedIndex;
  int? _targetIndex;
  // Direction in which the target icon moves: 1 means move down, -1 means move up, 0 means no movement
  int _targetMoveDirection = 0;
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.apps.isEmpty) {
      return const SizedBox.shrink();
    }

    final system = Get.find<SystemController>();

    return Obx(() {
      // Trigger the reactive update of runningExternalApps
      final _ = system.runningExternalApps;
      
      return ScrollbarTheme(
        data: ScrollbarThemeData(
          thumbColor: WidgetStateProperty.all(
            Colors.white.withValues(alpha: 0.3),
          ),
          trackColor: WidgetStateProperty.all(
            Colors.white.withValues(alpha: 0.05),
          ),
          thickness: WidgetStateProperty.all(4.0),
          radius: const Radius.circular(2),
          crossAxisMargin: 2,
        ),
        child: Scrollbar(
          controller: _scrollController,
          thumbVisibility: true,
          child: ListView.builder(
            controller: _scrollController,
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            clipBehavior: Clip.hardEdge,
            itemCount: widget.apps.length,
            itemBuilder: (context, index) {
              final app = widget.apps[index];
              final isRunning = system.isExternalAppRunning(app.id);

              Widget item;
              if (widget.isEditMode) {
                item = _DraggableExternalAppIcon(
                  key: ValueKey(app.id),
                  app: app,
                  index: index,
                  isRunning: isRunning,
                  isDragging: _draggedIndex == index,
                  isTargeted: _targetIndex == index,
                  targetMoveDirection: _targetIndex == index ? _targetMoveDirection : 0,
                  onDragStarted: () {
                    setState(() {
                      _draggedIndex = index;
                    });
                  },
                  onDragEnd: () {
                    setState(() {
                      _draggedIndex = null;
                      _targetIndex = null;
                      _targetMoveDirection = 0;
                    });
                  },
                  onDragUpdate: (draggedIndex, targetIndex, dragCenterY, targetCenterY, targetTop, targetBottom) {
                    setState(() {
                      if (dragCenterY < targetTop || dragCenterY > targetBottom) {
                        _targetIndex = null;
                        _targetMoveDirection = 0;
                      } else {
                        _targetIndex = targetIndex;
                        if (dragCenterY < targetCenterY) {
                          _targetMoveDirection = 1;
                        } else {
                          _targetMoveDirection = -1;
                        }
                      }
                    });
                  },
                  onDragTargetLeave: () {
                    if (_targetIndex == index) {
                      setState(() {
                        _targetIndex = null;
                        _targetMoveDirection = 0;
                      });
                    }
                  },
                  onReorder: (oldIndex, newIndex) {
                    setState(() {
                      _draggedIndex = null;
                      _targetIndex = null;
                      _targetMoveDirection = 0;
                    });
                    system.reorderExternalApp(oldIndex, newIndex);
                  },
                );
              } else {
                item = _ExternalAppDockIcon(
                  key: ValueKey(app.id),
                  app: app,
                  isRunning: isRunning,
                );
              }
              return Center(child: item);
        },
          ),
        ),
      );
    });
  }
}

/// Dock icon hover hint Mixin
/// Use OverlayEntry + IgnorePointer in place of Tooltip, to avoid the tooltip intercepting mouse events
mixin _DockTooltipMixin<T extends StatefulWidget> on State<T> {
  OverlayEntry? _tooltipEntry;

  void showDockTooltip(String message) {
    _tooltipEntry?.remove();
    final overlay = Overlay.of(context);
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final position = renderBox.localToGlobal(Offset.zero);
    final size = renderBox.size;

    const maxTooltipWidth = 320.0;
    const horizontalPadding = 20.0;
    const verticalPadding = 12.0;
    final textPainter = TextPainter(
      text: TextSpan(
        text: message,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w400,
          height: 1.35,
          decoration: TextDecoration.none,
        ),
      ),
      textDirection: Directionality.of(context),
      maxLines: null,
    )..layout(maxWidth: maxTooltipWidth - horizontalPadding);
    final tooltipHeight = textPainter.height + verticalPadding;

    _tooltipEntry = OverlayEntry(
      builder: (_) => Positioned(
        left: position.dx + size.width + 12,
        top: position.dy + size.height / 2 - tooltipHeight / 2,
        child: IgnorePointer(
          child: Container(
            constraints: const BoxConstraints(maxWidth: maxTooltipWidth),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFF2D2D2D).withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(6),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Text(
              message,
              softWrap: true,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w400,
                height: 1.35,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_tooltipEntry!);
  }

  void hideDockTooltip() {
    _tooltipEntry?.remove();
    _tooltipEntry = null;
  }

  @override
  void dispose() {
    hideDockTooltip();
    super.dispose();
  }
}

/// System buttons (launchpad, show desktop)
class _SystemButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final bool isActive;
  final VoidCallback onTap;

  const _SystemButton({
    required this.icon,
    required this.tooltip,
    required this.isActive,
    required this.onTap,
  });

  @override
  State<_SystemButton> createState() => _SystemButtonState();
}

class _SystemButtonState extends State<_SystemButton>
    with SingleTickerProviderStateMixin, _DockTooltipMixin {
  bool _isHovered = false;
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 150),
      vsync: this,
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 1.1).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        setState(() => _isHovered = true);
        _controller.forward();
        showDockTooltip(widget.tooltip);
      },
      onExit: (_) {
        setState(() => _isHovered = false);
        _controller.reverse();
        hideDockTooltip();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          final system = Get.find<SystemController>();
          if (system.isDockEditMode) {
            system.exitDockEditMode();
          }
          widget.onTap();
        },
        child: AnimatedBuilder(
          animation: _scaleAnimation,
          builder: (context, child) {
            return Transform.scale(
              scale: _scaleAnimation.value,
              alignment: Alignment.center,
              child: child,
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: widget.isActive
                    ? Colors.white.withValues(alpha: 0.25)
                    : (_isHovered
                        ? Colors.white.withValues(alpha: 0.15)
                        : Colors.white.withValues(alpha: 0.08)),
                borderRadius: BorderRadius.circular(14),
                boxShadow: _isHovered || widget.isActive
                    ? [
                        BoxShadow(
                          color: Colors.white.withValues(alpha: 0.1),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ]
                    : null,
              ),
              child: IgnorePointer(
                child: Icon(
                  widget.icon,
                  color: widget.isActive
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.8),
                  size: 28,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Build the Dock icon
Widget _buildDockAppIcon(
  BuildContext context,
  AppInfo app,
  bool isHovered,
) {
  const iconRadius = 14.0;
  Widget wrapRing(Widget icon) => wrapCatalogNativeInstallerIconRing(
        app: app,
        iconSize: 56,
        borderRadius: iconRadius,
        child: icon,
      );

  if (app.assetIconPath != null) {
    return wrapRing(
      buildAppAssetIcon(
        assetPath: app.assetIconPath!,
        size: 56,
        borderRadius: iconRadius,
        boxShadow: isHovered
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ]
            : null,
      ),
    );
  }

  if (app.imagePath != null) {
    final imageFile = File(app.imagePath!);
    return wrapRing(
      Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(iconRadius),
          boxShadow: isHovered
              ? [
                  BoxShadow(
                    color: app.iconBackground.withValues(alpha: 0.5),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(iconRadius),
          child: FutureBuilder<bool>(
            future: imageFile.exists(),
            builder: (context, snapshot) {
              if (snapshot.data == true) {
                return Image.file(
                  imageFile,
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) {
                    return _buildDefaultDockIcon(app, isHovered);
                  },
                );
              }
              return _buildDefaultDockIcon(app, isHovered);
            },
          ),
        ),
      ),
    );
  }

  return wrapRing(_buildDefaultDockIcon(app, isHovered));
}

/// Build the default Dock icon
Widget _buildDefaultDockIcon(AppInfo app, bool isHovered) {
  return Container(
    width: 56,
    height: 56,
    decoration: BoxDecoration(
      color: app.iconBackground,
      borderRadius: BorderRadius.circular(14),
      boxShadow: isHovered
          ? [
              BoxShadow(
                color: app.iconBackground.withValues(alpha: 0.5),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ]
          : null,
    ),
    child: Center(
      child: app.iconWidgetBuilder != null
          ? app.iconWidgetBuilder!(32)
          : Icon(
              app.icon ?? Icons.apps,
              color: app.iconColor,
              size: 32,
            ),
    ),
  );
}

/// System app Dock icon (normal mode)
class _SystemAppDockIcon extends StatefulWidget {
  final AppInfo app;
  final bool isFocused;
  final bool hasRunningWindow;

  const _SystemAppDockIcon({
    super.key,
    required this.app,
    required this.isFocused,
    required this.hasRunningWindow,
  });

  @override
  State<_SystemAppDockIcon> createState() => _SystemAppDockIconState();
}

class _SystemAppDockIconState extends State<_SystemAppDockIcon>
    with SingleTickerProviderStateMixin, _DockTooltipMixin {
  bool _isHovered = false;
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 150),
      vsync: this,
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 1.1).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        setState(() => _isHovered = true);
        _controller.forward();
        showDockTooltip(widget.app.localizedName);
      },
      onExit: (_) {
        setState(() => _isHovered = false);
        _controller.reverse();
        hideDockTooltip();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _handleTap(context),
        onLongPress: () => _handleLongPress(),
        onSecondaryTapDown: (details) => _showContextMenu(context, details),
        child: AnimatedBuilder(
          animation: _scaleAnimation,
          builder: (context, child) {
            return Transform.scale(
              scale: _scaleAnimation.value,
              alignment: Alignment.center,
              child: child,
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: SizedBox(
              width: 56,
              height: 56,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  _buildDockAppIcon(context, widget.app, _isHovered),
                  if (widget.isFocused)
                    Positioned(
                      right: -12,
                      top: 6,
                      bottom: 6,
                      child: Container(
                        width: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFF64b5f8),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    )
                  else if (widget.hasRunningWindow)
                    Positioned(
                      right: -12,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.9),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _handleTap(BuildContext context) {
    final system = Get.find<SystemController>();
    final screenSize = MediaQuery.of(context).size;
    
    if (widget.hasRunningWindow) {
      // If there is a running window, bring it to the front or restore it
      final windows = system.getAppWindows(widget.app.id);
      for (final window in windows) {
        if (window.isMinimized) {
          system.restoreWindow(window.id);
        } else {
          system.bringToFront(window.id);
        }
      }
    } else {
      // Start a new instance
      system.launchApp(widget.app.id, screenSize);
    }
  }

  void _handleLongPress() {
    final system = Get.find<SystemController>();
    system.enterDockEditMode();
  }

  /// Show the context menu
  void _showContextMenu(BuildContext context, TapDownDetails details) {
    final system = Get.find<SystemController>();
    final screenSize = MediaQuery.of(context).size;
    final hasRunningWindow = widget.hasRunningWindow;
    final isTemporary = system.isAppTemporaryInDock(widget.app.id);
    
    // Get the global position of the icon
    final RenderBox? renderBox = context.findRenderObject() as RenderBox?;
    final iconPosition = renderBox?.localToGlobal(Offset.zero) ?? details.globalPosition;
    
    final menuItems = <DockMenuItem<String>>[];
    
    if (hasRunningWindow) {
      final isMaximized = system.isAppWindowMaximized(widget.app.id);
      final allMinimized = system.isAppAllWindowsMinimized(widget.app.id);
      
      menuItems.addAll([
        if (!allMinimized)
          DockMenuItem<String>(value: 'minimize', label: 'minimize'.tr),
        DockMenuItem<String>(
          value: 'fullscreen', 
          label: isMaximized ? 'windowMode'.tr : 'fullscreenMode'.tr,
        ),
        if (isTemporary)
          DockMenuItem<String>(value: 'keep_in_dock', label: 'keepInDock'.tr)
        else
          DockMenuItem<String>(value: 'remove_from_dock', label: 'removeFromDock'.tr),
        DockMenuItem<String>(value: 'quit', label: 'quit'.tr),
      ]);
    } else {
      menuItems.addAll([
        DockMenuItem<String>(value: 'open', label: 'open'.tr),
        if (isTemporary)
          DockMenuItem<String>(value: 'keep_in_dock', label: 'keepInDock'.tr)
        else
          DockMenuItem<String>(value: 'remove_from_dock', label: 'removeFromDock'.tr),
      ]);
    }
    
    showDockContextMenu<String>(
      context: context,
      iconPosition: iconPosition,
      items: menuItems,
    ).then((value) {
      if (value == null) return;
      
      switch (value) {
        case 'open':
          system.launchApp(widget.app.id, screenSize);
          break;
        case 'quit':
          system.closeAppWindows(widget.app.id);
          break;
        case 'minimize':
          system.hideAppWindows(widget.app.id);
          break;
        case 'fullscreen':
          system.maximizeAppFocusedWindow(widget.app.id, screenSize);
          break;
        case 'remove_from_dock':
          system.hideAppFromDock(widget.app.id);
          break;
        case 'keep_in_dock':
          system.keepAppInDock(widget.app.id);
          break;
      }
    });
  }
}

/// Draggable system app Dock icon (edit mode)
class _DraggableSystemAppIcon extends StatefulWidget {
  final AppInfo app;
  final int index;
  final bool isFocused;
  final bool hasRunningWindow;
  final bool isDragging;
  final bool isTargeted;
  // Direction in which the target icon moves: 1 down, -1 up, 0 no movement
  final int targetMoveDirection;
  final VoidCallback onDragStarted;
  final VoidCallback onDragEnd;
  // Drag update callback: passes the dragged icon index, target index, drag center Y, target center Y, target top Y and target bottom Y
  final void Function(int draggedIndex, int targetIndex, double dragCenterY, double targetCenterY, double targetTop, double targetBottom) onDragUpdate;
  final VoidCallback onDragTargetLeave;
  final void Function(int oldIndex, int newIndex) onReorder;

  const _DraggableSystemAppIcon({
    super.key,
    required this.app,
    required this.index,
    required this.isFocused,
    required this.hasRunningWindow,
    required this.isDragging,
    required this.isTargeted,
    this.targetMoveDirection = 0,
    required this.onDragStarted,
    required this.onDragEnd,
    required this.onDragUpdate,
    required this.onDragTargetLeave,
    required this.onReorder,
  });

  @override
  State<_DraggableSystemAppIcon> createState() => _DraggableSystemAppIconState();
}

class _DraggableSystemAppIconState extends State<_DraggableSystemAppIcon>
    with SingleTickerProviderStateMixin, _DockTooltipMixin {
  bool _isHovered = false;
  late AnimationController _shakeController;
  late Animation<double> _shakeAnimation;
  final GlobalKey _itemKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Shake animation controller
    _shakeController = AnimationController(
      duration: const Duration(milliseconds: 150),
      vsync: this,
    )..repeat(reverse: true);
    
    _shakeAnimation = Tween<double>(begin: -3.0, end: 3.0).animate(
      CurvedAnimation(parent: _shakeController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _shakeController.dispose();
    super.dispose();
  }

  /// Get the position information of the current component
  Rect? _getItemRect() {
    final renderBox = _itemKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return null;
    final position = renderBox.localToGlobal(Offset.zero);
    return Rect.fromLTWH(position.dx, position.dy, renderBox.size.width, renderBox.size.height);
  }

  @override
  Widget build(BuildContext context) {
    final iconWidget = _buildIconContent();
    
    return DragTarget<_DragData>(
      onWillAcceptWithDetails: (details) {
        if (details.data.index != widget.index) {
          return true;
        }
        return false;
      },
      onMove: (details) {
        if (details.data.index == widget.index) return;
        
        final itemRect = _getItemRect();
        if (itemRect == null) return;
        
        final dragCenterY = details.offset.dy + 28; // Half of the icon height
        final targetCenterY = itemRect.center.dy;
        final targetTop = itemRect.top;
        final targetBottom = itemRect.bottom;
        
        widget.onDragUpdate(
          details.data.index,
          widget.index,
          dragCenterY,
          targetCenterY,
          targetTop,
          targetBottom,
        );
      },
      onLeave: (_) {
        widget.onDragTargetLeave();
      },
      onAcceptWithDetails: (details) {
        widget.onReorder(details.data.index, widget.index);
      },
      builder: (context, candidateData, rejectedData) {
        return Draggable<_DragData>(
          data: _DragData(index: widget.index),
          onDragStarted: widget.onDragStarted,
          onDragEnd: (_) => widget.onDragEnd(),
          feedback: Material(
            color: Colors.transparent,
            child: Transform.scale(
              scale: 1.1,
              child: Opacity(
                opacity: 0.8,
                child: _buildDockAppIcon(context, widget.app, true),
              ),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: 0.3,
            child: iconWidget,
          ),
          child: AnimatedContainer(
            key: _itemKey,
            duration: const Duration(milliseconds: 150),
            transform: widget.isTargeted && widget.targetMoveDirection != 0
                ? Matrix4.translationValues(0, widget.targetMoveDirection * 15.0, 0)
                : Matrix4.identity(),
            child: iconWidget,
          ),
        );
      },
    );
  }

  Widget _buildIconContent() {
    return MouseRegion(
      onEnter: (_) {
        setState(() => _isHovered = true);
        showDockTooltip(widget.app.localizedName);
      },
      onExit: (_) {
        setState(() => _isHovered = false);
        hideDockTooltip();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _handleTap(context),
        onSecondaryTapDown: (details) => _showContextMenu(context, details),
        child: AnimatedBuilder(
          animation: _shakeAnimation,
          builder: (context, child) {
            return Transform.rotate(
              angle: _shakeAnimation.value * math.pi / 180,
              child: child,
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: SizedBox(
              width: 56,
              height: 56,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  _buildDockAppIcon(context, widget.app, _isHovered),
                  if (widget.isFocused)
                    Positioned(
                      right: -12,
                      top: 6,
                      bottom: 6,
                      child: Container(
                        width: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFF64b5f8),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    )
                  else if (widget.hasRunningWindow)
                    Positioned(
                      right: -12,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.9),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _handleTap(BuildContext context) {
    final system = Get.find<SystemController>();
    
    system.exitDockEditMode();
    
    final screenSize = MediaQuery.of(context).size;
    
    if (widget.hasRunningWindow) {
      final windows = system.getAppWindows(widget.app.id);
      for (final window in windows) {
        if (window.isMinimized) {
          system.restoreWindow(window.id);
        } else {
          system.bringToFront(window.id);
        }
      }
    } else {
      system.launchApp(widget.app.id, screenSize);
    }
  }

  /// Show the context menu
  void _showContextMenu(BuildContext context, TapDownDetails details) {
    final system = Get.find<SystemController>();
    final screenSize = MediaQuery.of(context).size;
    final hasRunningWindow = widget.hasRunningWindow;
    final isTemporary = system.isAppTemporaryInDock(widget.app.id);
    
    // Exit edit mode
    system.exitDockEditMode();
    
    // Get the global position of the icon
    final RenderBox? renderBox = context.findRenderObject() as RenderBox?;
    final iconPosition = renderBox?.localToGlobal(Offset.zero) ?? details.globalPosition;
    
    final menuItems = <DockMenuItem<String>>[];
    
    if (hasRunningWindow) {
      final isMaximized = system.isAppWindowMaximized(widget.app.id);
      final allMinimized = system.isAppAllWindowsMinimized(widget.app.id);
      
      menuItems.addAll([
        if (!allMinimized)
          DockMenuItem<String>(value: 'minimize', label: 'minimize'.tr),
        DockMenuItem<String>(
          value: 'fullscreen', 
          label: isMaximized ? 'window'.tr : 'fullscreen'.tr,
        ),
        if (isTemporary)
          DockMenuItem<String>(value: 'keep_in_dock', label: 'keepInDock'.tr)
        else
          DockMenuItem<String>(value: 'remove_from_dock', label: 'removeFromDock'.tr),
        DockMenuItem<String>(value: 'quit', label: 'quit'.tr),
      ]);
    } else {
      menuItems.addAll([
        DockMenuItem<String>(value: 'open', label: 'open'.tr),
        if (isTemporary)
          DockMenuItem<String>(value: 'keep_in_dock', label: 'keepInDock'.tr)
        else
          DockMenuItem<String>(value: 'remove_from_dock', label: 'removeFromDock'.tr),
      ]);
    }
    
    showDockContextMenu<String>(
      context: context,
      iconPosition: iconPosition,
      items: menuItems,
    ).then((value) {
      if (value == null) return;
      
      switch (value) {
        case 'open':
          system.launchApp(widget.app.id, screenSize);
          break;
        case 'quit':
          system.closeAppWindows(widget.app.id);
          break;
        case 'minimize':
          system.hideAppWindows(widget.app.id);
          break;
        case 'fullscreen':
          system.maximizeAppFocusedWindow(widget.app.id, screenSize);
          break;
        case 'remove_from_dock':
          system.hideAppFromDock(widget.app.id);
          break;
        case 'keep_in_dock':
          system.keepAppInDock(widget.app.id);
          break;
      }
    });
  }
}

/// External app Dock icon (normal mode)
class _ExternalAppDockIcon extends StatefulWidget {
  final AppInfo app;
  final bool isRunning;

  const _ExternalAppDockIcon({
    super.key,
    required this.app,
    required this.isRunning,
  });

  @override
  State<_ExternalAppDockIcon> createState() => _ExternalAppDockIconState();
}

class _ExternalAppDockIconState extends State<_ExternalAppDockIcon> 
    with SingleTickerProviderStateMixin, _DockTooltipMixin {
  bool _isHovered = false;
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 150),
      vsync: this,
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 1.1).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        setState(() => _isHovered = true);
        _controller.forward();
        showDockTooltip(widget.app.localizedName);
      },
      onExit: (_) {
        setState(() => _isHovered = false);
        _controller.reverse();
        hideDockTooltip();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _handleTap(context),
        onLongPress: () => _handleLongPress(),
        onSecondaryTapDown: (details) => _showContextMenu(context, details),
        child: AnimatedBuilder(
          animation: _scaleAnimation,
          builder: (context, child) {
            return Transform.scale(
              scale: _scaleAnimation.value,
              alignment: Alignment.center,
              child: child,
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: SizedBox(
              width: 56,
              height: 56,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  _buildDockAppIcon(context, widget.app, _isHovered),
                  if (widget.isRunning)
                    Positioned(
                      right: -12,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.9),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _handleTap(BuildContext context) {
    final system = Get.find<SystemController>();
    
    // Exit edit mode on click
    if (system.isDockEditMode) {
      system.exitDockEditMode();
    }
    
    final screenSize = MediaQuery.of(context).size;
    
    // Launch the external app
    system.launchApp(widget.app.id, screenSize);
  }

  void _handleLongPress() {
    final system = Get.find<SystemController>();
    system.enterDockEditMode();
  }

  /// Show the context menu
  void _showContextMenu(BuildContext context, TapDownDetails details) {
    final system = Get.find<SystemController>();
    final isTemporary = system.isAppTemporaryInDock(widget.app.id);
    
    // Exit edit mode on click
    if (system.isDockEditMode) {
      system.exitDockEditMode();
    }
    
    // Get the global position of the icon
    final RenderBox? renderBox = context.findRenderObject() as RenderBox?;
    final iconPosition = renderBox?.localToGlobal(Offset.zero) ?? details.globalPosition;
    
    final menuItems = <DockMenuItem<String>>[];
    
    if (widget.isRunning) {
      menuItems.addAll([
        DockMenuItem<String>(value: 'quit', label: 'quit'.tr),
        if (isTemporary)
          DockMenuItem<String>(value: 'keep_in_dock', label: 'keepInDock'.tr)
        else
          DockMenuItem<String>(value: 'remove_from_dock', label: 'removeFromDock'.tr),
      ]);
    } else {
      menuItems.addAll([
        DockMenuItem<String>(value: 'open', label: 'open'.tr),
        if (isTemporary)
          DockMenuItem<String>(value: 'keep_in_dock', label: 'keepInDock'.tr)
        else
          DockMenuItem<String>(value: 'remove_from_dock', label: 'removeFromDock'.tr),
      ]);
    }
    
    final screenSize = MediaQuery.of(context).size;
    
    showDockContextMenu<String>(
      context: context,
      iconPosition: iconPosition,
      items: menuItems,
    ).then((value) {
      if (value == null) return;
      
      switch (value) {
        case 'open':
          system.launchApp(widget.app.id, screenSize);
          break;
        case 'quit':
          system.terminateExternalApp(widget.app.id);
          break;
        case 'remove_from_dock':
          system.hideAppFromDock(widget.app.id);
          break;
        case 'keep_in_dock':
          system.keepAppInDock(widget.app.id);
          break;
      }
    });
  }
}

/// Draggable external app Dock icon (edit mode)
class _DraggableExternalAppIcon extends StatefulWidget {
  final AppInfo app;
  final int index;
  final bool isRunning;
  final bool isDragging;
  final bool isTargeted;
  // Direction in which the target icon moves: 1 down, -1 up, 0 no movement
  final int targetMoveDirection;
  final VoidCallback onDragStarted;
  final VoidCallback onDragEnd;
  // Drag update callback: passes the dragged icon index, target index, drag center Y, target center Y, target top Y and target bottom Y
  final void Function(int draggedIndex, int targetIndex, double dragCenterY, double targetCenterY, double targetTop, double targetBottom) onDragUpdate;
  final VoidCallback onDragTargetLeave;
  final void Function(int oldIndex, int newIndex) onReorder;

  const _DraggableExternalAppIcon({
    super.key,
    required this.app,
    required this.index,
    required this.isRunning,
    required this.isDragging,
    required this.isTargeted,
    this.targetMoveDirection = 0,
    required this.onDragStarted,
    required this.onDragEnd,
    required this.onDragUpdate,
    required this.onDragTargetLeave,
    required this.onReorder,
  });

  @override
  State<_DraggableExternalAppIcon> createState() => _DraggableExternalAppIconState();
}

class _DraggableExternalAppIconState extends State<_DraggableExternalAppIcon>
    with SingleTickerProviderStateMixin, _DockTooltipMixin {
  bool _isHovered = false;
  late AnimationController _shakeController;
  late Animation<double> _shakeAnimation;
  final GlobalKey _itemKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Shake animation controller
    _shakeController = AnimationController(
      duration: const Duration(milliseconds: 150),
      vsync: this,
    )..repeat(reverse: true);
    
    _shakeAnimation = Tween<double>(begin: -3.0, end: 3.0).animate(
      CurvedAnimation(parent: _shakeController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _shakeController.dispose();
    super.dispose();
  }

  /// Get the position information of the current component
  Rect? _getItemRect() {
    final renderBox = _itemKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return null;
    final position = renderBox.localToGlobal(Offset.zero);
    return Rect.fromLTWH(position.dx, position.dy, renderBox.size.width, renderBox.size.height);
  }

  @override
  Widget build(BuildContext context) {
    final iconWidget = _buildIconContent();
    
    return DragTarget<_DragData>(
      onWillAcceptWithDetails: (details) {
        if (details.data.index != widget.index) {
          return true;
        }
        return false;
      },
      onMove: (details) {
        if (details.data.index == widget.index) return;
        
        final itemRect = _getItemRect();
        if (itemRect == null) return;
        
        final dragCenterY = details.offset.dy + 28; // Half of the icon height
        final targetCenterY = itemRect.center.dy;
        final targetTop = itemRect.top;
        final targetBottom = itemRect.bottom;
        
        widget.onDragUpdate(
          details.data.index,
          widget.index,
          dragCenterY,
          targetCenterY,
          targetTop,
          targetBottom,
        );
      },
      onLeave: (_) {
        widget.onDragTargetLeave();
      },
      onAcceptWithDetails: (details) {
        widget.onReorder(details.data.index, widget.index);
      },
      builder: (context, candidateData, rejectedData) {
        return Draggable<_DragData>(
          data: _DragData(index: widget.index),
          onDragStarted: widget.onDragStarted,
          onDragEnd: (_) => widget.onDragEnd(),
          feedback: Material(
            color: Colors.transparent,
            child: Transform.scale(
              scale: 1.1,
              child: Opacity(
                opacity: 0.8,
                child: _buildDockAppIcon(context, widget.app, true),
              ),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: 0.3,
            child: iconWidget,
          ),
          child: AnimatedContainer(
            key: _itemKey,
            duration: const Duration(milliseconds: 150),
            transform: widget.isTargeted && widget.targetMoveDirection != 0
                ? Matrix4.translationValues(0, widget.targetMoveDirection * 15.0, 0)
                : Matrix4.identity(),
            child: iconWidget,
          ),
        );
      },
    );
  }

  Widget _buildIconContent() {
    return MouseRegion(
      onEnter: (_) {
        setState(() => _isHovered = true);
        showDockTooltip(widget.app.localizedName);
      },
      onExit: (_) {
        setState(() => _isHovered = false);
        hideDockTooltip();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _handleTap(context),
        onSecondaryTapDown: (details) => _showContextMenu(context, details),
        child: AnimatedBuilder(
          animation: _shakeAnimation,
          builder: (context, child) {
            return Transform.rotate(
              angle: _shakeAnimation.value * math.pi / 180,
              child: child,
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: SizedBox(
              width: 56,
              height: 56,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  _buildDockAppIcon(context, widget.app, _isHovered),
                  if (widget.isRunning)
                    Positioned(
                      right: -12,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.9),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _handleTap(BuildContext context) {
    final system = Get.find<SystemController>();
    
    system.exitDockEditMode();
    
    final screenSize = MediaQuery.of(context).size;
    
    // Launch the external app
    system.launchApp(widget.app.id, screenSize);
  }

  /// Show the context menu
  void _showContextMenu(BuildContext context, TapDownDetails details) {
    final system = Get.find<SystemController>();
    final isTemporary = system.isAppTemporaryInDock(widget.app.id);
    
    // Exit edit mode on click
    system.exitDockEditMode();
    
    // Get the global position of the icon
    final RenderBox? renderBox = context.findRenderObject() as RenderBox?;
    final iconPosition = renderBox?.localToGlobal(Offset.zero) ?? details.globalPosition;
    
    final menuItems = <DockMenuItem<String>>[];
    
    if (widget.isRunning) {
      menuItems.addAll([
        DockMenuItem<String>(value: 'quit', label: 'quit'.tr),
        if (isTemporary)
          DockMenuItem<String>(value: 'keep_in_dock', label: 'keepInDock'.tr)
        else
          DockMenuItem<String>(value: 'remove_from_dock', label: 'removeFromDock'.tr),
      ]);
    } else {
      menuItems.addAll([
        DockMenuItem<String>(value: 'open', label: 'open'.tr),
        if (isTemporary)
          DockMenuItem<String>(value: 'keep_in_dock', label: 'keepInDock'.tr)
        else
          DockMenuItem<String>(value: 'remove_from_dock', label: 'removeFromDock'.tr),
      ]);
    }
    
    final screenSize = MediaQuery.of(context).size;
    
    showDockContextMenu<String>(
      context: context,
      iconPosition: iconPosition,
      items: menuItems,
    ).then((value) {
      if (value == null) return;
      
      switch (value) {
        case 'open':
          system.launchApp(widget.app.id, screenSize);
          break;
        case 'quit':
          system.terminateExternalApp(widget.app.id);
          break;
        case 'remove_from_dock':
          system.hideAppFromDock(widget.app.id);
          break;
        case 'keep_in_dock':
          system.keepAppInDock(widget.app.id);
          break;
      }
    });
  }
}
