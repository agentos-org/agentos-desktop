import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'wallpaper_controller.dart';

/// Wallpaper component
/// Provides the desktop background, supporting gradients and user-chosen images
class Wallpaper extends StatelessWidget {
  const Wallpaper({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final gradientColors = isDark
        ? const [
            Color(0xFF0B1020),
            Color(0xFF151B2E),
            Color(0xFF1E2740),
            Color(0xFF2A3354),
            Color(0xFF344068),
            Color(0xFF3F4C7C),
          ]
        : const [
            Color(0xFF667eea),
            Color(0xFF764ba2),
            Color(0xFFf093fb),
            Color(0xFFf5576c),
            Color(0xFF4facfe),
            Color(0xFF00f2fe),
          ];

    final waveBaseAlpha = isDark ? 0.06 : 0.10;
    final waveSecondAlpha = isDark ? 0.03 : 0.05;

    final controller = Get.find<WallpaperController>();

    return Obx(() {
      final config = controller.current.value;

      if (config.isLocal && config.filePath != null) {
        final file = File(config.filePath!);
        return Container(
          decoration: const BoxDecoration(color: Colors.black),
          child: Image.file(
            file,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) {
              controller.removeLocal(config.filePath!);
              return _buildBuiltInWallpaper(
                gradientColors,
                waveBaseAlpha,
                waveSecondAlpha,
              );
            },
          ),
        );
      }

      return _buildBuiltInWallpaper(
        gradientColors,
        waveBaseAlpha,
        waveSecondAlpha,
      );
    });
  }
}

Widget _buildBuiltInWallpaper(
  List<Color> gradientColors,
  double waveBaseAlpha,
  double waveSecondAlpha,
) {
  return Container(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: gradientColors,
        stops: const [0.0, 0.2, 0.4, 0.6, 0.8, 1.0],
      ),
    ),
    child: CustomPaint(
      painter: _WallpaperPatternPainter(
        baseAlpha: waveBaseAlpha,
        secondAlpha: waveSecondAlpha,
      ),
      child: const SizedBox.expand(),
    ),
  );
}

/// Wallpaper pattern painter
/// Add some decorative wave patterns
class _WallpaperPatternPainter extends CustomPainter {
  final double baseAlpha;
  final double secondAlpha;

  const _WallpaperPatternPainter({
    required this.baseAlpha,
    required this.secondAlpha,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: baseAlpha)
      ..style = PaintingStyle.fill;

    // Draw decorative wave 1
    final path1 = Path();
    path1.moveTo(0, size.height * 0.7);
    path1.quadraticBezierTo(
      size.width * 0.25,
      size.height * 0.6,
      size.width * 0.5,
      size.height * 0.7,
    );
    path1.quadraticBezierTo(
      size.width * 0.75,
      size.height * 0.8,
      size.width,
      size.height * 0.65,
    );
    path1.lineTo(size.width, size.height);
    path1.lineTo(0, size.height);
    path1.close();
    canvas.drawPath(path1, paint);

    // Draw decorative wave 2
    final path2 = Path();
    path2.moveTo(0, size.height * 0.8);
    path2.quadraticBezierTo(
      size.width * 0.3,
      size.height * 0.75,
      size.width * 0.6,
      size.height * 0.85,
    );
    path2.quadraticBezierTo(
      size.width * 0.85,
      size.height * 0.92,
      size.width,
      size.height * 0.8,
    );
    path2.lineTo(size.width, size.height);
    path2.lineTo(0, size.height);
    path2.close();
    canvas.drawPath(
      path2,
      paint..color = Colors.white.withValues(alpha: secondAlpha),
    );
  }

  @override
  bool shouldRepaint(covariant _WallpaperPatternPainter oldDelegate) {
    return baseAlpha != oldDelegate.baseAlpha ||
        secondAlpha != oldDelegate.secondAlpha;
  }
}

