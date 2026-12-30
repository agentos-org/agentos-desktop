import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../app_store_colors.dart';
import '../controllers/app_installer_controller.dart';

/// Catalog "Install / Update" primary button: identical to before when idle; when downloading/paused only a ring + center icon (no text), close to the App Store.
class CatalogInstallProgressButton extends StatelessWidget {
  const CatalogInstallProgressButton({
    super.key,
    required this.label,
    required this.isBusy,
    required this.onPressed,
    this.layout = CatalogInstallProgressButtonLayout.listTile,
    this.catalogAppId,
  });

  final String label;
  final bool isBusy;
  final VoidCallback onPressed;
  final CatalogInstallProgressButtonLayout layout;

  /// When non-null and [isBusy], shows a pausable ring progress (depends on [AppInstallerController])
  final String? catalogAppId;

  static const Color _primary = AppStoreColors.primary;

  @override
  Widget build(BuildContext context) {
    final double fontSize;
    switch (layout) {
      case CatalogInstallProgressButtonLayout.categoryGrid:
      case CatalogInstallProgressButtonLayout.listTile:
        fontSize = 14;
      case CatalogInstallProgressButtonLayout.detailFull:
        fontSize = 15;
    }
    final textStyle = TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      color: Colors.white,
    );

    Widget labelText(String value) {
      return Text(
        value,
        style: textStyle,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.fade,
      );
    }

    final gap = 8.0;

    /// Diameter of the ring in the downloading state (same for the explore list and category cards)
    final ringSize = switch (layout) {
      CatalogInstallProgressButtonLayout.categoryGrid ||
      CatalogInstallProgressButtonLayout.listTile =>
        42.0,
      CatalogInstallProgressButtonLayout.detailFull => 46.0,
    };

    final EdgeInsetsGeometry padding;
    final Size minimumSize;
    final OutlinedBorder shape;
    switch (layout) {
      case CatalogInstallProgressButtonLayout.listTile:
      case CatalogInstallProgressButtonLayout.categoryGrid:
        padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12);
        minimumSize = const Size(0, 42);
        shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
      case CatalogInstallProgressButtonLayout.detailFull:
        padding = const EdgeInsets.symmetric(vertical: 16);
        minimumSize = const Size(0, 46);
        shape = const StadiumBorder();
    }

    final usePausableRing = isBusy && catalogAppId != null && Get.isRegistered<AppInstallerController>();

    Widget buildPausableRing() {
      return Obx(() {
        final c = Get.find<AppInstallerController>();
        final id = catalogAppId!;
        final paused = c.catalogInstallPaused[id] == true;
        final progress = (c.catalogInstallProgress[id] ?? 0.0).clamp(0.0, 1.0);
        return _RingPauseControl(
          size: ringSize,
          progress: progress,
          paused: paused,
          onTap: () => c.toggleCatalogInstallPause(id),
        );
      });
    }

    final Widget child = usePausableRing
        ? buildPausableRing()
        : isBusy
            ? Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: const CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  ),
                  SizedBox(width: gap),
                  labelText(label),
                ],
              )
            : labelText(label);

    /// Placeholder for the downloading/paused state: close to the height of the original "Install" button, to avoid being too flat in the list
    double busyMinHeight() {
      switch (layout) {
        case CatalogInstallProgressButtonLayout.categoryGrid:
        case CatalogInstallProgressButtonLayout.listTile:
          return 46;
        case CatalogInstallProgressButtonLayout.detailFull:
          return 54;
      }
    }

    Widget wrapLayout(Widget core) {
      if (layout == CatalogInstallProgressButtonLayout.detailFull) {
        return SizedBox(width: double.infinity, child: core);
      }
      return core;
    }

    if (usePausableRing) {
      final h = busyMinHeight();
      final ring = buildPausableRing();
      if (layout == CatalogInstallProgressButtonLayout.detailFull) {
        return SizedBox(
          width: double.infinity,
          height: h,
          child: Center(child: ring),
        );
      }
      return SizedBox(
        height: h,
        child: Center(child: ring),
      );
    }

    final button = ElevatedButton(
      onPressed: isBusy ? null : onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: _primary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: _primary,
        disabledForegroundColor: Colors.white,
        elevation: 0,
        padding: padding,
        minimumSize: minimumSize,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: shape,
      ),
      child: child,
    );

    return wrapLayout(button);
  }
}

/// Catalog install/update ring progress (pausable), used in the inline action area of lists.
class CatalogPausableProgressRing extends StatelessWidget {
  const CatalogPausableProgressRing({
    super.key,
    required this.catalogAppId,
    this.size = 20,
  });

  final String catalogAppId;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<AppInstallerController>()) {
      return SizedBox(
        width: size,
        height: size,
        child: CircularProgressIndicator(strokeWidth: 2, color: AppStoreColors.primary),
      );
    }
    return Obx(() {
      final c = Get.find<AppInstallerController>();
      final paused = c.catalogInstallPaused[catalogAppId] == true;
      final progress = (c.catalogInstallProgress[catalogAppId] ?? 0.0).clamp(0.0, 1.0);
      return _RingPauseControl(
        size: size,
        progress: progress,
        paused: paused,
        onTap: () => c.toggleCatalogInstallPause(catalogAppId),
      );
    });
  }
}

class _RingPauseControl extends StatelessWidget {
  const _RingPauseControl({
    required this.size,
    required this.progress,
    required this.paused,
    required this.onTap,
  });

  final double size;
  final double progress;
  final bool paused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final track = isDark ? Colors.white.withValues(alpha: 0.22) : const Color(0xFFC7C7CC);
    const arc = AppStoreColors.primary;

    return SizedBox(
      width: size,
      height: size,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        elevation: 0,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: CustomPaint(
            painter: _RingPainter(
              progress: progress,
              trackColor: track,
              arcColor: arc,
              strokeWidth: math.max(2.25, size * 0.085),
            ),
            child: Center(
              child: Icon(
                paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                size: size * 0.42,
                color: arc,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.trackColor,
    required this.arcColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color trackColor;
  final Color arcColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = (size.shortestSide - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: c, radius: r);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final arcPaint = Paint()
      ..color = arcColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, -math.pi / 2, math.pi * 2, false, trackPaint);

    final sweep = math.max(0.04, math.pi * 2 * progress);
    canvas.drawArc(rect, -math.pi / 2, sweep, false, arcPaint);
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.arcColor != arcColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

enum CatalogInstallProgressButtonLayout {
  listTile,
  categoryGrid,
  detailFull,
}
