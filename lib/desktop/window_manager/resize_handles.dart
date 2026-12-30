import 'package:flutter/material.dart';

/// Resize direction enum
enum ResizeDirection {
  top,
  bottom,
  left,
  right,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
}

/// Window resize handles
/// Provides drag-to-resize handles in 8 directions
class ResizeHandles extends StatelessWidget {
  final Function(ResizeDirection direction, Offset delta) onResize;
  final VoidCallback onResizeStart;
  final VoidCallback onResizeEnd;
  final double handleSize;
  final double cornerSize;

  const ResizeHandles({
    super.key,
    required this.onResize,
    required this.onResizeStart,
    required this.onResizeEnd,
    this.handleSize = 6,
    this.cornerSize = 12,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Top edge
        _buildEdgeHandle(
          direction: ResizeDirection.top,
          cursor: SystemMouseCursors.resizeUp,
          top: 0,
          left: cornerSize,
          right: cornerSize,
          height: handleSize,
        ),
        // Bottom edge
        _buildEdgeHandle(
          direction: ResizeDirection.bottom,
          cursor: SystemMouseCursors.resizeDown,
          bottom: 0,
          left: cornerSize,
          right: cornerSize,
          height: handleSize,
        ),
        // Left edge
        _buildEdgeHandle(
          direction: ResizeDirection.left,
          cursor: SystemMouseCursors.resizeLeft,
          left: 0,
          top: cornerSize,
          bottom: cornerSize,
          width: handleSize,
        ),
        // Right edge
        _buildEdgeHandle(
          direction: ResizeDirection.right,
          cursor: SystemMouseCursors.resizeRight,
          right: 0,
          top: cornerSize,
          bottom: cornerSize,
          width: handleSize,
        ),
        // Top-left corner
        _buildCornerHandle(
          direction: ResizeDirection.topLeft,
          cursor: SystemMouseCursors.resizeUpLeft,
          top: 0,
          left: 0,
        ),
        // Top-right corner
        _buildCornerHandle(
          direction: ResizeDirection.topRight,
          cursor: SystemMouseCursors.resizeUpRight,
          top: 0,
          right: 0,
        ),
        // Bottom-left corner
        _buildCornerHandle(
          direction: ResizeDirection.bottomLeft,
          cursor: SystemMouseCursors.resizeDownLeft,
          bottom: 0,
          left: 0,
        ),
        // Bottom-right corner
        _buildCornerHandle(
          direction: ResizeDirection.bottomRight,
          cursor: SystemMouseCursors.resizeDownRight,
          bottom: 0,
          right: 0,
        ),
      ],
    );
  }

  Widget _buildEdgeHandle({
    required ResizeDirection direction,
    required MouseCursor cursor,
    double? top,
    double? bottom,
    double? left,
    double? right,
    double? width,
    double? height,
  }) {
    return Positioned(
      top: top,
      bottom: bottom,
      left: left,
      right: right,
      child: MouseRegion(
        cursor: cursor,
        child: GestureDetector(
          onPanStart: (_) => onResizeStart(),
          onPanUpdate: (details) => onResize(direction, details.delta),
          onPanEnd: (_) => onResizeEnd(),
          child: Container(
            width: width,
            height: height,
            color: Colors.transparent,
          ),
        ),
      ),
    );
  }

  Widget _buildCornerHandle({
    required ResizeDirection direction,
    required MouseCursor cursor,
    double? top,
    double? bottom,
    double? left,
    double? right,
  }) {
    return Positioned(
      top: top,
      bottom: bottom,
      left: left,
      right: right,
      child: MouseRegion(
        cursor: cursor,
        child: GestureDetector(
          onPanStart: (_) => onResizeStart(),
          onPanUpdate: (details) => onResize(direction, details.delta),
          onPanEnd: (_) => onResizeEnd(),
          child: Container(
            width: cornerSize,
            height: cornerSize,
            color: Colors.transparent,
          ),
        ),
      ),
    );
  }
}

