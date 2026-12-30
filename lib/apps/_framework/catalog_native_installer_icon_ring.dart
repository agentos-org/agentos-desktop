import 'package:flutter/material.dart';

import '../app_store/app_store_colors.dart';
import 'app_info.dart';

/// Store `NATIVE_INSTALLER` apps: a diagonal color band at the bottom-right of the icon + a download arrow.
Widget wrapCatalogNativeInstallerIconRing({
  required AppInfo app,
  required Widget child,
  /// Edge length of the main icon (72 on the launchpad, 56 in the dock / grid).
  double iconSize = 56,
  /// Same as the main icon's [ClipRRect], so the band is clipped by the rounded corners.
  double borderRadius = 14,
}) {
  if (!app.isNativeInstallerCatalogDelivery) return child;

  return Stack(
    fit: StackFit.passthrough,
    children: [
      child,
      Positioned.fill(
        child: IgnorePointer(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(borderRadius),
            child: CustomPaint(
              painter: _CornerDownloadRibbonPainter(
                ribbonLength: (iconSize * 0.42).clamp(22.0, 32.0),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

/// A right-angled triangular band at the bottom-right, with the arrow placed near the corner side of the band's centroid.
class _CornerDownloadRibbonPainter extends CustomPainter {
  const _CornerDownloadRibbonPainter({required this.ribbonLength});

  final double ribbonLength;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final r = ribbonLength.clamp(16.0, size.shortestSide * 0.5);

    final ribbon = Path()
      ..moveTo(w - r, h)
      ..lineTo(w, h)
      ..lineTo(w, h - r)
      ..close();
    canvas.drawPath(
      ribbon,
      Paint()..color = AppStoreColors.installerCornerRibbon,
    );

    final arrowCenter = Offset(w - r * 0.30, h - r * 0.30);
    _paintDownloadArrow(canvas, arrowCenter, r * 0.38);
  }

  void _paintDownloadArrow(Canvas canvas, Offset c, double s) {
    final fill = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final shaftW = s * 0.20;
    final shaftTop = c.dy - s * 0.40;
    final shaftBot = c.dy + s * 0.06;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(
          c.dx - shaftW / 2,
          shaftTop,
          c.dx + shaftW / 2,
          shaftBot,
        ),
        Radius.circular(shaftW / 2),
      ),
      fill,
    );

    final head = Path()
      ..moveTo(c.dx - s * 0.34, c.dy + s * 0.00)
      ..lineTo(c.dx, c.dy + s * 0.36)
      ..lineTo(c.dx + s * 0.34, c.dy + s * 0.00)
      ..close();
    canvas.drawPath(head, fill);

    final tray = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = (s * 0.16).clamp(1.4, 2.2)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(c.dx - s * 0.30, c.dy + s * 0.48),
      Offset(c.dx + s * 0.30, c.dy + s * 0.48),
      tray,
    );
  }

  @override
  bool shouldRepaint(covariant _CornerDownloadRibbonPainter oldDelegate) =>
      oldDelegate.ribbonLength != ribbonLength;
}
