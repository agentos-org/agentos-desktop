import 'dart:io';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';
import '../window_manager/system_provider.dart';
import '../window_manager/window_manager.dart' as wm;
import '../dock/dock.dart';
import '../launchpad/launchpad.dart';
import 'app_grid.dart';
import 'status_bar.dart';
import 'wallpaper.dart';

/// Main desktop shell component
/// Combines the wallpaper, app icon grid, window manager, dock and launchpad
class DesktopShell extends StatelessWidget {
  const DesktopShell({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final system = Get.find<SystemController>();
      final showLaunchpad = system.isLaunchpadVisible;
      final isDockEditMode = system.isDockEditMode;
      
      return GestureDetector(
        onTap: () {
          if (isDockEditMode) {
            system.exitDockEditMode();
          }
        },
        behavior: HitTestBehavior.translucent,
        child: Stack(
          children: [
            const Positioned.fill(
              child: Wallpaper(),
            ),
            const Positioned.fill(
              child: AppGrid(),
            ),
            const Positioned.fill(
              child: wm.WindowManager(),
            ),
            const Dock(),
            const StatusBar(),
            if (Platform.isWindows)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 32,
                child: GestureDetector(
                  onPanStart: (_) => windowManager.startDragging(),
                  onDoubleTap: () async {
                    if (await windowManager.isMaximized()) {
                      windowManager.unmaximize();
                    } else {
                      windowManager.maximize();
                    }
                  },
                  behavior: HitTestBehavior.translucent,
                  child: const SizedBox.expand(),
                ),
              ),
            if (Platform.isWindows)
              const Positioned(
                top: 0,
                right: 0,
                child: _NativeWindowButtons(),
              ),
            if (showLaunchpad)
              const Positioned.fill(
                child: Launchpad(),
              ),
          ],
        ),
      );
    });
  }
}

/// Native Windows window control buttons (close/minimize/maximize)
/// Placed at the top-right of the main window, controlling the native window through the window_manager API
class _NativeWindowButtons extends StatelessWidget {
  const _NativeWindowButtons();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _NativeWindowButton(
          icon: Icons.remove,
          onTap: () => windowManager.minimize(),
        ),
        _NativeWindowButton(
          icon: Icons.crop_square,
          onTap: () async {
            final isFullScreen = await windowManager.isFullScreen();
            windowManager.setFullScreen(!isFullScreen);
          },
        ),
        _NativeWindowButton(
          icon: Icons.close,
          onTap: () => windowManager.close(),
          isClose: true,
        ),
      ],
    );
  }
}

class _NativeWindowButton extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool isClose;

  const _NativeWindowButton({
    required this.icon,
    required this.onTap,
    this.isClose = false,
  });

  @override
  State<_NativeWindowButton> createState() => _NativeWindowButtonState();
}

class _NativeWindowButtonState extends State<_NativeWindowButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = isDark ? Colors.white : const Color(0xFF1D1D1F);

    Color hoverBg;
    Color hoverIconColor;
    if (widget.isClose) {
      hoverBg = const Color(0xFFE81123);
      hoverIconColor = Colors.white;
    } else {
      hoverBg = isDark
          ? Colors.white.withValues(alpha: 0.12)
          : Colors.black.withValues(alpha: 0.06);
      hoverIconColor = iconColor;
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          width: 46,
          height: 32,
          color: _isHovered ? hoverBg : Colors.transparent,
          child: Icon(
            widget.icon,
            size: 16,
            color: _isHovered ? hoverIconColor : iconColor,
          ),
        ),
      ),
    );
  }
}
