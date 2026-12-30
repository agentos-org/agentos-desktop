import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;
import 'package:get/get.dart';
import 'package:agentos_runtime/api.dart' show AppInfo;
import 'package:agentos_api/agentos_api.dart' show NotifyKitLevel;
// hide RuntimeTrString: avoid conflicting with the `.tr` extension of GetX
import 'package:agentos_runtime/agentos_runtime.dart'
    as runtime
    hide RuntimeTrString;

import '../../services/system/bundled_app_service.dart';
import '../../services/system/installed_app_service.dart';
import '../../services/system/notification_service.dart';
import '../../shared/logging/logger_config.dart';
import 'bootstrap.dart';

/// Desktop RuntimeHost implementation
///
/// Bridges the platform capabilities required by agentos_runtime to the Flutter / desktop environment:
/// - data directory: the slim root `com.litevar.agentos` (resolved by Bootstrap and injected)
/// - assets: rootBundle
/// - notifications: NotificationService (shown after GetX translation)
/// - service log directory: LoggerConfig
class FlutterRuntimeHost implements runtime.RuntimeHost {
  FlutterRuntimeHost({required this.dataDir});

  @override
  final String dataDir;

  @override
  List<String> get binSearchPaths => const [];

  @override
  String? serviceLogDir(String serviceName) =>
      LoggerConfig.getServiceLogDir(serviceName);

  @override
  Future<String> loadAsset(String key) => rootBundle.loadString(key);

  @override
  void notify(runtime.RuntimeNotification notification) {
    final title = notification.titleKey.tr;
    final message = notification.params == null
        ? notification.messageKey.tr
        : notification.messageKey.trParams(notification.params!);

    // Merged into NotifyKit: goes into the notification records uniformly, and is forwarded by the native bridge when the window is not in the foreground.
    // The in-app toast is kept (it is still the primary feedback when the window is in the foreground).
    _publishToNotifyKit(notification.level, title, message);

    switch (notification.level) {
      case runtime.RuntimeNotificationLevel.info:
        NotificationService.instance.info(title, message);
      case runtime.RuntimeNotificationLevel.success:
        NotificationService.instance.success(title, message);
      case runtime.RuntimeNotificationLevel.warning:
        NotificationService.instance.warning(title, message);
      case runtime.RuntimeNotificationLevel.error:
        NotificationService.instance.error(title, message);
    }
  }

  /// Register runtime notifications as `runtime.notification` (a trusted system source, not rate-limited by the App).
  void _publishToNotifyKit(
    runtime.RuntimeNotificationLevel level,
    String title,
    String message,
  ) {
    try {
      Bootstrap.agentosRuntime?.notifyKit.publishSystem(
        source: 'runtime',
        eventType: 'runtime.notification',
        title: title.isEmpty ? 'AgentOS' : title,
        message: message.isEmpty ? title : message,
        level: switch (level) {
          runtime.RuntimeNotificationLevel.info => NotifyKitLevel.info,
          runtime.RuntimeNotificationLevel.success => NotifyKitLevel.success,
          runtime.RuntimeNotificationLevel.warning => NotifyKitLevel.warning,
          runtime.RuntimeNotificationLevel.error => NotifyKitLevel.error,
        },
      );
    } catch (_) {
      // A failure to record the notification must not affect the in-app hint
    }
  }

  @override
  runtime.RuntimeProfile get profile => runtime.RuntimeProfile.desktop;
}

/// Desktop app catalog: aggregates built-in third-party apps and user-installed apps
class DesktopAppCatalog extends runtime.AppCatalogProvider {
  const DesktopAppCatalog();

  @override
  Future<List<AppInfo>> getAppInfoList() async {
    final appList = <AppInfo>[];

    // Built-in third-party apps
    final bundledApps = BundledAppService.instance.bundledApps;
    for (final app in bundledApps) {
      appList.add(
        AppInfo(
          bundleId: app.id,
          name: app.name,
          version: app.version ?? '1.0.0',
          description: app.description ?? 'builtinApp'.tr,
        ),
      );
    }

    // Third-party apps installed by the user
    final installedApps = InstalledAppService.instance.installedApps;
    for (final app in installedApps) {
      appList.add(
        AppInfo(
          bundleId: app.id,
          name: app.name,
          version: app.version ?? '1.0.0',
          description: app.description ?? 'userInstalled'.tr,
        ),
      );
    }

    return appList;
  }

  @override
  Stream<void> get changes => StreamGroupLite.merge([
    BundledAppService.instance.appsStream.map((_) {}),
    InstalledAppService.instance.appsStream.map((_) {}),
  ]);
}

/// Lightweight Stream merge utility (avoids introducing the async package dependency)
class StreamGroupLite {
  static Stream<T> merge<T>(List<Stream<T>> streams) {
    final controller = StreamController<T>.broadcast();
    final subs = <StreamSubscription<T>>[];
    controller.onListen = () {
      for (final s in streams) {
        subs.add(s.listen(controller.add, onError: controller.addError));
      }
    };
    controller.onCancel = () async {
      for (final s in subs) {
        await s.cancel();
      }
      subs.clear();
    };
    return controller.stream;
  }
}
