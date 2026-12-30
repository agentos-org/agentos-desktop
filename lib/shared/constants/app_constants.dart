import 'package:package_info_plus/package_info_plus.dart';

/// AgentOS app constants
class AppConstants {
  AppConstants._();

  /// App name
  static const String appName = 'AgentOS Desktop';

  /// App version (read from pubspec.yaml; init() must be called in main())
  static late String appVersion;

  /// App build number
  static late String buildNumber;

  /// Called at app startup to initialize the version information from pubspec.yaml
  static Future<void> init() async {
    final info = await PackageInfo.fromPlatform();
    appVersion = info.version;
    buildNumber = info.buildNumber;
  }

  /// Default window size
  static const double defaultWindowWidth = 1280;
  static const double defaultWindowHeight = 800;

  /// Minimum window size
  static const double minWindowWidth = 800;
  static const double minWindowHeight = 600;
}
