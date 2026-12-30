import 'package:flutter/material.dart';
import 'app_info.dart';

/// Base interface of system apps
/// 
/// Defines the standard interface and lifecycle of system apps
abstract class SystemApp {
  /// Unique identifier of the app
  String get id;

  /// App metadata
  AppInfo get info;

  /// Build the app Widget
  Widget build(BuildContext context);

  /// Lifecycle hook: called when the app starts
  Future<void> onLaunch() async {}

  /// Lifecycle hook: called when the app closes
  Future<void> onTerminate() async {}

  /// Lifecycle hook: called when the app is suspended (minimized)
  Future<void> onSuspend() async {}

  /// Lifecycle hook: called when the app resumes (restored from minimized)
  Future<void> onResume() async {}
}

/// App lifecycle state
enum AppLifecycleState {
  /// Not started
  inactive,
  
  /// Running
  active,
  
  /// Suspended (minimized)
  suspended,
  
  /// Closed
  terminated,
}
