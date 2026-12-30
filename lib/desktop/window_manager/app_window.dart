import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../apps/_framework/app_info.dart';
import '../../apps/app_store/widgets/app_installer_main_detail_overlay.dart';
import 'models/window_state.dart';
import 'system_provider.dart';
import 'resize_handles.dart';
import 'window_title_bar.dart';

/// App window component
/// Simulates a desktop app window, supporting dragging, resizing, maximizing and minimizing
class AppWindow extends StatefulWidget {
  final WindowState windowState;
  final Widget child;

  const AppWindow({
    super.key,
    required this.windowState,
    required this.child,
  });

  @override
  State<AppWindow> createState() => _AppWindowState();
}

class _AppWindowState extends State<AppWindow> {
  bool _isDragging = false;
  bool _isResizing = false;

  @override
  Widget build(BuildContext context) {
    final system = Get.find<SystemController>();
    final isFocused = system.focusedWindowId == widget.windowState.id;
    final screenSize = MediaQuery.of(context).size;

    final appInfo = system.registeredApps.cast<AppInfo?>().firstWhere(
      (a) => a!.id == widget.windowState.appId,
      orElse: () => null,
    );
    final windowTitle = appInfo?.localizedName ?? widget.windowState.title;

    return Positioned(
      left: widget.windowState.position.dx,
      top: widget.windowState.position.dy,
      child: GestureDetector(
        onTapDown: (_) => _bringToFront(),
        child: AnimatedContainer(
          duration: _isDragging || _isResizing
              ? Duration.zero
              : const Duration(milliseconds: 150),
          width: widget.windowState.size.width,
          height: widget.windowState.size.height,
          decoration: BoxDecoration(
            color: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFF22262A)
                : Colors.white,
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isFocused ? 0.3 : 0.15),
                blurRadius: isFocused ? 20 : 10,
                offset: const Offset(0, 8),
                spreadRadius: isFocused ? 2 : 0,
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              children: [
                // Window content
                Column(
                  children: [
                    // Title bar
                    WindowTitleBar(
                      title: windowTitle,
                      isFocused: isFocused,
                      onClose: _closeWindow,
                      onMinimize: _minimizeWindow,
                      onMaximize: () => _toggleMaximize(screenSize),
                      onDragStart: () => setState(() => _isDragging = true),
                      onDrag: _handleDrag,
                      onDragEnd: () => setState(() => _isDragging = false),
                      onDoubleTap: () => _toggleMaximize(screenSize),
                    ),
                    // Content area
                    Expanded(
                      child: Container(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFF22262A)
                            : const Color(0xFFFAFAFA),
                        child: widget.child,
                      ),
                    ),
                  ],
                ),
                if (widget.windowState.appId == 'app_installer') ...[
                  const AppInstallerWindowCategoryBrowseOverlay(),
                  const AppInstallerWindowCatalogDetailOverlay(),
                ],
                // Resize handle
                if (!widget.windowState.isMaximized)
                  ResizeHandles(
                    onResizeStart: () => setState(() => _isResizing = true),
                    onResize: _handleResize,
                    onResizeEnd: () => setState(() => _isResizing = false),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _bringToFront() {
    final system = Get.find<SystemController>();
    system.bringToFront(widget.windowState.id);
  }

  void _closeWindow() {
    final system = Get.find<SystemController>();
    system.closeWindow(widget.windowState.id);
  }

  void _minimizeWindow() {
    final system = Get.find<SystemController>();
    system.minimizeWindow(widget.windowState.id);
  }

  void _toggleMaximize(Size screenSize) {
    final system = Get.find<SystemController>();
    system.toggleMaximize(widget.windowState.id, screenSize);
  }

  void _handleDrag(Offset delta) {
    final system = Get.find<SystemController>();
    final screenSize = MediaQuery.of(context).size;
    
    // If in full-screen state, exit full screen first and then drag
    if (widget.windowState.isMaximized) {
      // Compute where the window should appear after exiting full screen
      // Place the window center near the mouse position
      system.toggleMaximize(widget.windowState.id, screenSize);
      return;
    }
    
    final newPosition = widget.windowState.position + delta;
    system.updateWindowPosition(widget.windowState.id, newPosition);
  }

  void _handleResize(ResizeDirection direction, Offset delta) {
    final system = Get.find<SystemController>();
    final currentPos = widget.windowState.position;
    final currentSize = widget.windowState.size;
    final minSize = widget.windowState.minSize;

    double newX = currentPos.dx;
    double newY = currentPos.dy;
    double newWidth = currentSize.width;
    double newHeight = currentSize.height;

    switch (direction) {
      case ResizeDirection.right:
        newWidth += delta.dx;
        break;
      case ResizeDirection.bottom:
        newHeight += delta.dy;
        break;
      case ResizeDirection.left:
        final proposedWidth = currentSize.width - delta.dx;
        if (proposedWidth >= minSize.width) {
          newX += delta.dx;
          newWidth = proposedWidth;
        }
        break;
      case ResizeDirection.top:
        final proposedHeight = currentSize.height - delta.dy;
        if (proposedHeight >= minSize.height) {
          newY += delta.dy;
          newHeight = proposedHeight;
        }
        break;
      case ResizeDirection.topLeft:
        final proposedWidth = currentSize.width - delta.dx;
        final proposedHeight = currentSize.height - delta.dy;
        if (proposedWidth >= minSize.width) {
          newX += delta.dx;
          newWidth = proposedWidth;
        }
        if (proposedHeight >= minSize.height) {
          newY += delta.dy;
          newHeight = proposedHeight;
        }
        break;
      case ResizeDirection.topRight:
        newWidth += delta.dx;
        final proposedHeight = currentSize.height - delta.dy;
        if (proposedHeight >= minSize.height) {
          newY += delta.dy;
          newHeight = proposedHeight;
        }
        break;
      case ResizeDirection.bottomLeft:
        final proposedWidth = currentSize.width - delta.dx;
        if (proposedWidth >= minSize.width) {
          newX += delta.dx;
          newWidth = proposedWidth;
        }
        newHeight += delta.dy;
        break;
      case ResizeDirection.bottomRight:
        newWidth += delta.dx;
        newHeight += delta.dy;
        break;
    }

    system.updateWindowPositionAndSize(
      widget.windowState.id,
      Offset(newX, newY),
      Size(newWidth, newHeight),
    );
  }
}
