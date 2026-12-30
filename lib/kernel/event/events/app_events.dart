/// App-level event definitions

/// App event base class
abstract class AppEvent {
  final String appId;
  final DateTime timestamp;

  AppEvent({required this.appId}) : timestamp = DateTime.now();
}

/// App started event
class AppLaunchEvent extends AppEvent {
  AppLaunchEvent({required super.appId});
}

/// App closed event
class AppCloseEvent extends AppEvent {
  AppCloseEvent({required super.appId});
}

/// App registered event
class AppRegisteredEvent extends AppEvent {
  final String appName;
  AppRegisteredEvent({required super.appId, required this.appName});
}

/// App uninstalled event
class AppUnregisteredEvent extends AppEvent {
  AppUnregisteredEvent({required super.appId});
}
