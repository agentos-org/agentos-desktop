import 'package:flutter/material.dart';
import '../../apps/_framework/app_info.dart';
import '../../apps/settings/settings_app.dart';
import '../../apps/terminal/terminal_app.dart';
import '../../apps/app_store/app_store_app.dart';
import '../../apps/app_store/widgets/agent_store_app_icon.dart';
import '../../apps/model_manager/model_manager_app.dart';
import '../../apps/nearby_transfer/nearby_transfer_app.dart';
import '../../apps/opentool/opentool_app.dart';
/// App registry
///
/// Manages the registration and discovery of all available apps
class AppRegistry {
  /// Get all system apps
  static List<AppInfo> getSystemApps() => _builtInSystemApps();

  static List<AppInfo> _builtInSystemApps() {
    return [
      AppInfo(
        id: 'settings',
        name: 'Settings',
        icon: Icons.settings_rounded,
        iconColor: Colors.white,
        iconBackground: const Color(0xFF8E8E93),
        builder: () => const SettingsApp(),
        defaultSize: const Size(960, 640),
        minSize: const Size(800, 600),
      ),
      AppInfo(
        id: 'app_installer',
        name: 'Agent Store',
        assetIconPath: kAgentStoreIconAsset,
        icon: Icons.store_rounded,
        builder: () => const AppStoreApp(),
        defaultSize: const Size(1000, 700),
        minSize: const Size(800, 550),
      ),
      AppInfo(
        id: 'model_manager',
        name: 'Model Manager',
        icon: Icons.psychology_rounded,
        iconColor: Colors.white,
        iconBackground: const Color(0xFF667eea),
        builder: () => const ModelManagerApp(),
        defaultSize: const Size(1000, 700),
        minSize: const Size(800, 550),
      ),
      AppInfo(
        id: 'opentool',
        name: 'OpenTool',
        icon: Icons.hub_rounded,
        iconColor: Colors.white,
        iconBackground: const Color(0xFF5856D6),
        builder: () => const OpenToolApp(),
        defaultSize: const Size(960, 640),
        minSize: const Size(760, 500),
      ),
      AppInfo(
        id: 'nearby_transfer',
        name: 'Transfer',
        icon: Icons.wifi_tethering,
        iconColor: Colors.white,
        iconBackground: const Color(0xFF5AC8FA),
        builder: () => const NearbyTransferApp(),
        defaultSize: const Size(1050, 730),
        minSize: const Size(800, 600),
      ),
      AppInfo(
        id: 'terminal',
        name: 'Terminal',
        icon: Icons.terminal_rounded,
        iconColor: const Color(0xFF00FF00),
        iconBackground: const Color(0xFF1D1D1F),
        builder: () => const TerminalApp(),
        defaultSize: const Size(900, 600),
        minSize: const Size(500, 350),
      ),
    ];
  }

  /// Get all user apps
  static List<AppInfo> getUserApps() {
    return [];
  }

  /// Get all apps (system + user)
  static List<AppInfo> getAllApps() {
    return [...getSystemApps(), ...getUserApps()];
  }
}
