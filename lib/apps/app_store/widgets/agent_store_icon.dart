import 'dart:math';
import 'package:flutter/material.dart';

class AgentStoreIcon extends StatelessWidget {
  final double size;

  const AgentStoreIcon({super.key, required this.size});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _AgentStoreIconPainter(),
      ),
    );
  }
}

/// Agent network constellation icon:
/// A strict equilateral triangle, with the triangle centroid = center node = geometric center of the icon
class _AgentStoreIconPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final center = Offset(s / 2, s / 2);

    // Side length of the equilateral triangle, determined by the desired circumradius R
    // Side a = R * sqrt(3), triangle height h = a * sqrt(3)/2 = R * 3/2
    // Distance from a vertex to the centroid = 2/3 * h = R
    // Distance from the base to the centroid = 1/3 * h = R/2
    final r = s * 0.5;

    // Coordinates of the three vertices (with center as the centroid)
    // Vertex pointing up: angles start from -90 degrees, every 120 degrees
    final top = Offset(center.dx, center.dy - r);
    final bottomLeft = Offset(
      center.dx - r * cos(pi / 6),
      center.dy + r * sin(pi / 6),
    );
    final bottomRight = Offset(
      center.dx + r * cos(pi / 6),
      center.dy + r * sin(pi / 6),
    );
    final nodes = [top, bottomRight, bottomLeft];

    final lineWidth = s * 0.055;

    // Radial connection lines (from the center to the three vertices)
    final linePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = lineWidth
      ..strokeCap = StrokeCap.round;

    for (final node in nodes) {
      canvas.drawLine(center, node, linePaint);
    }

    // Triangle edges (between the three vertices)
    final edgePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = lineWidth * 0.7
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < 3; i++) {
      canvas.drawLine(nodes[i], nodes[(i + 1) % 3], edgePaint);
    }

    // Glow of the center node
    final glowPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.10);
    canvas.drawCircle(center, s * 0.14, glowPaint);

    // Center node
    final centerPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, s * 0.11, centerPaint);

    // Peripheral nodes
    final nodePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    for (final node in nodes) {
      canvas.drawCircle(node, s * 0.07, nodePaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
