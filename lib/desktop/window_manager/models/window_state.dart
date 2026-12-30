import 'package:flutter/material.dart';

/// Window state model
/// Manages all the state information of a single app window
class WindowState {
  final String id;
  final String appId;
  final String title;
  Offset position;
  Size size;
  final Size minSize;
  bool isMaximized;
  bool isMinimized;
  int zIndex;
  
  // Position and size before maximizing, used for restoring
  Offset? _preMaximizePosition;
  Size? _preMaximizeSize;

  WindowState({
    required this.id,
    required this.appId,
    required this.title,
    required this.position,
    required this.size,
    this.minSize = const Size(400, 300),
    this.isMaximized = false,
    this.isMinimized = false,
    this.zIndex = 0,
  });

  /// Save the state before maximizing
  void savePreMaximizeState() {
    _preMaximizePosition = position;
    _preMaximizeSize = size;
  }

  /// Get the position before maximizing
  Offset? get preMaximizePosition => _preMaximizePosition;

  /// Get the size before maximizing
  Size? get preMaximizeSize => _preMaximizeSize;

  /// Create a copy of the window state
  WindowState copyWith({
    String? id,
    String? appId,
    String? title,
    Offset? position,
    Size? size,
    Size? minSize,
    bool? isMaximized,
    bool? isMinimized,
    int? zIndex,
  }) {
    return WindowState(
      id: id ?? this.id,
      appId: appId ?? this.appId,
      title: title ?? this.title,
      position: position ?? this.position,
      size: size ?? this.size,
      minSize: minSize ?? this.minSize,
      isMaximized: isMaximized ?? this.isMaximized,
      isMinimized: isMinimized ?? this.isMinimized,
      zIndex: zIndex ?? this.zIndex,
    );
  }
}

