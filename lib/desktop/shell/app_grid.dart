import 'dart:io';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../apps/_framework/app_asset_icon.dart';
import '../../apps/_framework/app_info.dart';
import '../../apps/_framework/catalog_native_installer_icon_ring.dart';
import '../window_manager/system_provider.dart';

/// App icon grid
/// Shows the app icons on the desktop and supports clicking to launch apps
/// Note: system apps and third-party apps have both moved to the fixed area of the dock, and the desktop no longer shows app icons
class AppGrid extends StatelessWidget {
  const AppGrid({super.key});

  @override
  Widget build(BuildContext context) {
    // System apps and third-party apps have both moved to the fixed area of the dock
    // The desktop no longer shows any app icons
    return const SizedBox.shrink();
  }
}

/// A single app icon
class _AppIcon extends StatefulWidget {
  final AppInfo app;

  const _AppIcon({required this.app});

  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onDoubleTap: () => _launchApp(context),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 80,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: _isHovered 
                ? Colors.white.withValues(alpha: 0.2)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // App icon
              _buildAppIcon(context),
              const SizedBox(height: 8),
              // App name
              Text(
                widget.app.localizedName,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  shadows: [
                    Shadow(
                      color: Colors.black54,
                      blurRadius: 4,
                    ),
                  ],
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _launchApp(BuildContext context) {
    final system = Get.find<SystemController>();
    final screenSize = MediaQuery.of(context).size;
    system.launchApp(widget.app.id, screenSize);
  }
  
  /// Build the app icon
  Widget _buildAppIcon(BuildContext context) {
    const iconRadius = 14.0;
    Widget wrapRing(Widget icon) => wrapCatalogNativeInstallerIconRing(
          app: widget.app,
          iconSize: 56,
          borderRadius: iconRadius,
          child: icon,
        );

    if (widget.app.assetIconPath != null) {
      return wrapRing(
        buildAppAssetIcon(
          assetPath: widget.app.assetIconPath!,
          size: 56,
          borderRadius: iconRadius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.25),
              blurRadius: 8,
              offset: const Offset(0, 4),
            ),
          ],
        ),
      );
    }

    if (widget.app.imagePath != null) {
      final imageFile = File(widget.app.imagePath!);
      return wrapRing(
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(iconRadius),
            boxShadow: [
              BoxShadow(
                color: widget.app.iconBackground.withValues(alpha: 0.4),
                blurRadius: 8,
                offset: const Offset(0, 4),
              ),
            ],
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
                      return _buildDefaultIcon();
                    },
                  );
                }
                return _buildDefaultIcon();
              },
            ),
          ),
        ),
      );
    }

    return wrapRing(_buildDefaultIcon());
  }
  
  /// Build the default icon
  Widget _buildDefaultIcon() {
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: widget.app.iconBackground,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: widget.app.iconBackground.withValues(alpha: 0.4),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Center(
        child: widget.app.iconWidgetBuilder != null
            ? widget.app.iconWidgetBuilder!(32)
            : Icon(
                widget.app.icon ?? Icons.apps,
                color: widget.app.iconColor,
                size: 32,
              ),
      ),
    );
  }
}
