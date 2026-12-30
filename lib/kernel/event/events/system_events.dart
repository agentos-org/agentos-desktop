/// System-level event definitions

/// System event base class
abstract class SystemEvent {
  final DateTime timestamp;

  SystemEvent() : timestamp = DateTime.now();
}

/// System startup completed event
class SystemReadyEvent extends SystemEvent {}

/// System shutdown event
class SystemShutdownEvent extends SystemEvent {
  final String? reason;
  SystemShutdownEvent({this.reason});
}

/// Service status changed event
class ServiceStatusEvent extends SystemEvent {
  final String serviceId;
  final ServiceStatus status;
  final String? message;

  ServiceStatusEvent({
    required this.serviceId,
    required this.status,
    this.message,
  });
}

enum ServiceStatus {
  starting,
  running,
  stopping,
  stopped,
  error,
}
