import 'package:flutter/material.dart';

/// Where a window ends up after being stretched vertically.
typedef WindowFrame = ({Offset position, Size size});

/// Stretches a window to the tallest height the desktop allows, without touching it horizontally.
///
/// The window starts [topInset] below the top of the screen (right under the top menu bar) and
/// leaves [bottomInset] free at the bottom. The width and the horizontal position are kept. When
/// the screen is too short for [minSize], the window keeps its minimum height instead.
WindowFrame fitWindowVertically({
  required Offset position,
  required Size size,
  required Size minSize,
  required double screenHeight,
  required double topInset,
  required double bottomInset,
}) {
  final availableHeight = screenHeight - topInset - bottomInset;
  final height = availableHeight < minSize.height
      ? minSize.height
      : availableHeight;
  return (
    position: Offset(position.dx, topInset),
    size: Size(size.width, height),
  );
}
