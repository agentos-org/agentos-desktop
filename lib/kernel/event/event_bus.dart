import 'dart:async';

/// AgentOS event bus
/// 
/// Provides a cross-module event communication mechanism, similar to the IPC of an operating system
class EventBus {
  static final EventBus _instance = EventBus._();
  static EventBus get instance => _instance;

  EventBus._();

  final _controllers = <Type, StreamController<dynamic>>{};

  /// Get the stream of events of a specific type
  Stream<T> on<T>() {
    if (!_controllers.containsKey(T)) {
      _controllers[T] = StreamController<T>.broadcast();
    }
    return _controllers[T]!.stream as Stream<T>;
  }

  /// Send an event
  void emit<T>(T event) {
    if (_controllers.containsKey(T)) {
      _controllers[T]!.add(event);
    }
    // Also send to the generic listeners
    if (_controllers.containsKey(dynamic)) {
      _controllers[dynamic]!.add(event);
    }
  }

  /// Listen to all events
  Stream<dynamic> get allEvents {
    if (!_controllers.containsKey(dynamic)) {
      _controllers[dynamic] = StreamController<dynamic>.broadcast();
    }
    return _controllers[dynamic]!.stream;
  }

  /// Release resources
  void dispose() {
    for (final controller in _controllers.values) {
      controller.close();
    }
    _controllers.clear();
  }
}

/// Convenient access
EventBus get eventBus => EventBus.instance;
