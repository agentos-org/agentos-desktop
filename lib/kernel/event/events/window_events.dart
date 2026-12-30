import 'package:flutter/material.dart';

/// Window-level event definitions

/// Window event base class
abstract class WindowEvent {
  final String windowId;
  final DateTime timestamp;

  WindowEvent({required this.windowId}) : timestamp = DateTime.now();
}

/// Window created event
class WindowCreatedEvent extends WindowEvent {
  final String appId;
  final Size size;
  final Offset position;

  WindowCreatedEvent({
    required super.windowId,
    required this.appId,
    required this.size,
    required this.position,
  });
}

/// Window closed event
class WindowClosedEvent extends WindowEvent {
  WindowClosedEvent({required super.windowId});
}

/// Window minimized event
class WindowMinimizedEvent extends WindowEvent {
  WindowMinimizedEvent({required super.windowId});
}

/// Window restored event
class WindowRestoredEvent extends WindowEvent {
  WindowRestoredEvent({required super.windowId});
}

/// Window maximized event
class WindowMaximizedEvent extends WindowEvent {
  WindowMaximizedEvent({required super.windowId});
}

/// Window focused event
class WindowFocusedEvent extends WindowEvent {
  WindowFocusedEvent({required super.windowId});
}

/// Window moved event
class WindowMovedEvent extends WindowEvent {
  final Offset position;
  WindowMovedEvent({required super.windowId, required this.position});
}

/// Window resized event
class WindowResizedEvent extends WindowEvent {
  final Size size;
  WindowResizedEvent({required super.windowId, required this.size});
}
