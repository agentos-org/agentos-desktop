import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'controllers/app_installer_controller.dart';
import 'pages/app_installer_page.dart';

/// App manager
/// Used to install external apps onto the AgentOS desktop
class AppStoreApp extends StatelessWidget {
  const AppStoreApp({super.key});

  @override
  Widget build(BuildContext context) {
    return GetBuilder<AppInstallerController>(
      init: AppInstallerController(),
      builder: (controller) {
        return const AppInstallerPage();
      },
    );
  }
}
