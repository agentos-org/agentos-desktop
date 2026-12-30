import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../apps/_framework/app_asset_icon.dart';
import '../../apps/_framework/app_info.dart';
import '../../apps/_framework/catalog_native_installer_icon_ring.dart';
import '../window_manager/system_provider.dart';

/// Hover scale factor (matches Tween in [_LaunchpadAppIconState])
const double _kLaunchpadHoverScale = 1.08;

/// Icon size (matches [_LaunchpadAppIconState._buildAppIcon])
const double _kLaunchpadIconSize = 72;

/// Fixed height of icon + label area (matches the Column below)
const double _kLaunchpadTileHeight =
    _kLaunchpadIconSize + 10 + 34;

/// Grid top padding: with [Alignment.topCenter] anchor, growth goes down; top keeps shadow room
const double _kLaunchpadGridTopHoverSlack = 14;

/// Launchpad component
/// Shows all registered apps in full screen, similar to the macOS Launchpad
class Launchpad extends StatelessWidget {
  const Launchpad({super.key});

  @override
  Widget build(BuildContext context) {
    return GetBuilder<SystemController>(
      builder: (system) {
        final apps = system.registeredApps;
        
        return GestureDetector(
          // Click a blank area to close the launchpad
          onTap: () => system.closeLaunchpad(),
          child: ClipRRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
              child: Container(
                color: Colors.black.withValues(alpha: 0.5),
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 80,
                      vertical: 60,
                    ),
                    child: Column(
                      children: [
                        // Top search bar placeholder (optional, not implemented for now)
                        const SizedBox(height: 40),
                        // App grid
                        Expanded(
                          child: ClipRect(
                            clipBehavior: Clip.none,
                            child: _buildAppGrid(context, apps),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Build the app grid
  Widget _buildAppGrid(BuildContext context, List<AppInfo> apps) {
    final screenWidth = MediaQuery.of(context).size.width;
    // Compute the number of apps shown per row from the screen width
    final crossAxisCount = (screenWidth / 140).floor().clamp(4, 10);
    
    return GridView.builder(
      clipBehavior: Clip.none,
      padding: EdgeInsets.fromLTRB(
        0,
        _kLaunchpadGridTopHoverSlack,
        0,
        _kLaunchpadGridTopHoverSlack +
            (_kLaunchpadHoverScale - 1) * _kLaunchpadTileHeight,
      ),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        mainAxisSpacing: 24,
        crossAxisSpacing: 24,
        childAspectRatio: 0.85,
      ),
      itemCount: apps.length,
      itemBuilder: (context, index) {
        return _LaunchpadAppIcon(app: apps[index]);
      },
    );
  }
}

/// App icon in the launchpad
class _LaunchpadAppIcon extends StatefulWidget {
  final AppInfo app;

  const _LaunchpadAppIcon({required this.app});

  @override
  State<_LaunchpadAppIcon> createState() => _LaunchpadAppIconState();
}

class _LaunchpadAppIconState extends State<_LaunchpadAppIcon>
    with SingleTickerProviderStateMixin {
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
    _scaleAnimation = Tween<double>(begin: 1.0, end: _kLaunchpadHoverScale).animate(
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
      },
      onExit: (_) {
        setState(() => _isHovered = false);
        _controller.reverse();
      },
      child: GestureDetector(
        onTap: () => _launchApp(context),
        child: AnimatedBuilder(
          animation: _scaleAnimation,
          builder: (context, child) {
            return Transform.scale(
              alignment: Alignment.topCenter,
              scale: _scaleAnimation.value,
              child: child,
            );
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              // App icon
              _buildAppIcon(context),
              const SizedBox(height: 10),
              // Fixed two-line height, to avoid icons in the same row being vertically misaligned by short and long names
              SizedBox(
                height: 34,
                child: Text(
                  widget.app.localizedName,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    height: 1.25,
                    fontWeight: FontWeight.w500,
                    shadows: [
                      Shadow(
                        color: Colors.black.withValues(alpha: 0.5),
                        blurRadius: 4,
                      ),
                    ],
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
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
    
    // Close the launchpad
    system.closeLaunchpad();
    
    // Launch the app
    system.launchApp(widget.app.id, screenSize);
  }

  /// Build the app icon
  Widget _buildAppIcon(BuildContext context) {
    const iconRadius = 16.0;
    Widget wrapRing(Widget icon) => wrapCatalogNativeInstallerIconRing(
          app: widget.app,
          iconSize: _kLaunchpadIconSize,
          borderRadius: iconRadius,
          child: icon,
        );

    if (widget.app.assetIconPath != null) {
      return wrapRing(
        buildAppAssetIcon(
          assetPath: widget.app.assetIconPath!,
          size: _kLaunchpadIconSize,
          borderRadius: iconRadius,
          boxShadow: _isHovered
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.3),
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
          width: _kLaunchpadIconSize,
          height: _kLaunchpadIconSize,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(iconRadius),
            boxShadow: _isHovered
                ? [
                    BoxShadow(
                      color: widget.app.iconBackground.withValues(alpha: 0.6),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.3),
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
                    width: _kLaunchpadIconSize,
                    height: _kLaunchpadIconSize,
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
      width: _kLaunchpadIconSize,
      height: _kLaunchpadIconSize,
      decoration: BoxDecoration(
        color: widget.app.iconBackground,
        borderRadius: BorderRadius.circular(16),
        boxShadow: _isHovered
            ? [
                BoxShadow(
                  color: widget.app.iconBackground.withValues(alpha: 0.6),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ]
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 8,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Center(
        child: widget.app.iconWidgetBuilder != null
            ? widget.app.iconWidgetBuilder!(36)
            : Icon(
                widget.app.icon ?? Icons.apps,
                color: widget.app.iconColor,
                size: 36,
              ),
      ),
    );
  }
}
