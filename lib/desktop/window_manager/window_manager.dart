import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'system_provider.dart';
import 'app_window.dart';

/// Window manager
/// Manages all running app windows, handling window stacking and rendering
class WindowManager extends StatelessWidget {
  const WindowManager({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final system = Get.find<SystemController>();
      final windows = system.visibleWindows;

      return Stack(
        children: windows.map((windowState) {
          final appInfo = system.getAppInfo(windowState.appId);
          if (appInfo == null || appInfo.builder == null) return const SizedBox.shrink();

          return AppWindow(
            key: ValueKey(windowState.id),
            windowState: windowState,
            child: appInfo.builder!(),
          );
        }).toList(),
      );
    });
  }
}
