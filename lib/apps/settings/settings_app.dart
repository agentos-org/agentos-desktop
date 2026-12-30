import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:file_picker/file_picker.dart';
import 'package:agentos_auth/agentos_auth.dart';
import 'package:agentos_updater/agentos_updater.dart' as updater;
import 'package:agentos_runtime/agentos_runtime.dart'
    hide RuntimeTrString, AppLogger;
import '../../services/update/app_update_service.dart';
import '../../services/update/update_dialog.dart';
import '../../shared/constants/app_constants.dart';
import '../../services/remote/remote_api_exception.dart';
import '../../services/remote/remote_api_service.dart';
import '../../services/remote/model/account.dart';
import '../../services/system/notification_service.dart';
import '../../services/system/system_prefs_service.dart';
import '../../services/system/harness_runtime_paths.dart';
import '../../shared/theme/theme_controller.dart';
import '../../shared/i18n/app_strings.dart';
import '../../desktop/shell/wallpaper_controller.dart';
import '../../desktop/window_manager/system_provider.dart';
import '../../kernel/event/event_bus.dart';
import '../../kernel/event/events.dart';
import 'dialog/login_dialog.dart';
import 'dialog/logout_confirm_dialog.dart';
import 'panels/memory_debug_page.dart';
import '../../services/gateway/kernel_memory_debug_service.dart';
import '../../shared/logging/app_logger.dart';
import 'panels/api_debug_page.dart';
import 'panels/log_debug_page.dart';
import 'panels/update_debug_page.dart';
import 'panels/catalog_debug_page.dart';
import 'panels/account_panel.dart';
import 'panels/notification_panel.dart';
import 'panels/privacy_panel.dart';
import 'widgets/settings_switch.dart';

/// Settings app
/// Simulates the system settings UI
class SettingsApp extends StatefulWidget {
  const SettingsApp({super.key});

  @override
  State<SettingsApp> createState() => _SettingsAppState();
}

class _SettingsAppState extends State<SettingsApp> {
  int _selectedIndex = 0;
  
  // Version debug page: -1=not shown, 0=update debug, 1=log debug, 2=API, 3=Agent Store, 4=memory debug
  int _debugPageIndex = -1;
  static const _versionDebugTapThreshold = 10;
  static const _versionDebugTapWindow = Duration(seconds: 5);
  int _versionTapCount = 0;
  DateTime? _versionFirstTapTime;

  // Agent Server status
  bool _agentServerRunning = false;
  bool _agentServerLoading = false;
  String? _agentServerStatusKey;
  StreamSubscription<AgentServerStatus>? _agentServerSubscription;

  // Opentool Daemon status
  bool _opentoolDaemonRunning = false;
  bool _opentoolDaemonLoading = false;
  String? _opentoolDaemonStatusKey;
  StreamSubscription<OpentoolDaemonStatus>? _opentoolDaemonSubscription;

  // Harness server status
  bool _harnessServerRunning = false;
  bool _harnessServerLoading = false;
  String? _harnessServerStatusKey;
  StreamSubscription<HarnessServerStatus>? _harnessServerSubscription;

  /// The Harness sidecar is only started by the desktop bootstrap on macOS / Windows
  bool get _harnessServerSupported => Platform.isMacOS || Platform.isWindows;

  String get _agentServerStatusText {
    switch (_agentServerStatusKey) {
      case 'running_port': return 'runningOnPort'.trParams({'port': '${ApiConfig.defaultPort}'});
      case 'starting': return 'starting'.tr;
      case 'running': return 'running'.tr;
      default:
        if (_agentServerStatusKey != null && _agentServerStatusKey!.startsWith('error:')) {
          return 'errorPrefix'.trParams({'msg': _agentServerStatusKey!.substring(6)});
        }
        return 'stopped'.tr;
    }
  }

  String get _opentoolDaemonStatusText {
    switch (_opentoolDaemonStatusKey) {
      case 'running_port': return 'runningOnPort'.trParams({'port': '${ApiConfig.defaultPort}'});
      case 'starting': return 'starting'.tr;
      case 'running': return 'running'.tr;
      default:
        if (_opentoolDaemonStatusKey != null && _opentoolDaemonStatusKey!.startsWith('error:')) {
          return 'errorPrefix'.trParams({'msg': _opentoolDaemonStatusKey!.substring(6)});
        }
        return 'stopped'.tr;
    }
  }

  String get _harnessServerStatusText {
    switch (_harnessServerStatusKey) {
      case 'starting': return 'starting'.tr;
      case 'running': return 'running'.tr;
      default:
        if (_harnessServerStatusKey != null && _harnessServerStatusKey!.startsWith('error:')) {
          return 'errorPrefix'.trParams({'msg': _harnessServerStatusKey!.substring(6)});
        }
        return 'stopped'.tr;
    }
  }

  // Auth event subscription (used to respond to cross-module login)
  StreamSubscription<AuthEvent>? _authSubscription;

  // System information
  SystemInfo? _systemInfo;

  // Auth client
  AuthClient? _authClient;
  bool _isAuthenticated = false;
  
  // User information
  Account? _account;
  bool _isLoadingAccount = false;

  /// Whether the window was already stretched for the billing cards during this login.
  /// Reset on logout so that the next login fits the window again, while switching between
  /// settings tabs does not undo a size the user chose.
  bool _billingWindowFitted = false;

  final List<_SettingsItem> _settingsItems = [
    _SettingsItem(id: 'account', icon: Icons.person, color: const Color(0xFF007AFF)),
    _SettingsItem(id: 'appearance', icon: Icons.brightness_6, color: const Color(0xFF5856D6)),
    _SettingsItem(id: 'language', icon: Icons.language, color: const Color(0xFF007AFF)),
    // System notifications are supported only on macOS / Windows
    if (Platform.isMacOS || Platform.isWindows)
      _SettingsItem(id: 'notifications', icon: Icons.notifications, color: const Color(0xFFFF3B30)),
    _SettingsItem(id: 'privacy', icon: Icons.shield, color: const Color(0xFFFF9500)),
    _SettingsItem(id: 'systemServices', icon: Icons.dns, color: const Color(0xFF34C759)),
    _SettingsItem(id: 'systemInfo', icon: Icons.computer, color: const Color(0xFF667eea)),
    _SettingsItem(id: 'about', icon: Icons.info, color: const Color(0xFF8E8E93)),
  ];

  /// Unified decoration of card panels (aligned with the model_card style of model_manager)
  BoxDecoration _panelDecoration(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return BoxDecoration(
      color: isDark ? const Color(0xFF2C2C2E) : Colors.white,
      borderRadius: BorderRadius.circular(14),
      boxShadow: [
        BoxShadow(
          color: isDark
              ? Colors.black.withValues(alpha: 0.3)
              : Colors.black.withValues(alpha: 0.04),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    _initAgentServerStatus();
    _initOpentoolDaemonStatus();
    _initHarnessServerStatus();
    _initSystemInfo();
    _initAuthClient();

    // Listen for login events (for example when login is triggered from the model management page, sync the settings page state)
    _authSubscription = eventBus.on<AuthEvent>().listen((event) {
      if (event is AuthLoginEvent) {
        final remoteApi = RemoteApiService.instance;
        if (!mounted) return;
        setState(() {
          _authClient = remoteApi.authClient ?? _authClient;
          _isAuthenticated = remoteApi.isAuthenticated;
        });
        // After login, load the user information through the original flow
        _loadUserInfo();
      } else if (event is AuthLogoutEvent || event is AuthSessionExpiredEvent) {
        // Logged out elsewhere, or the session was rejected by the server: drop the account
        // data right away instead of keeping the previous identity and billing cards on screen.
        _resetAccountState();
      }
    });

  }

  /// Initialize the auth client
  Future<void> _initAuthClient() async {
    // The settings page only needs to reflect the current auth state and user information,
    // and no longer re-initializes or overrides the AuthClient of the global RemoteApiService.
    final remoteApi = RemoteApiService.instance;
    _authClient = remoteApi.authClient ?? _authClient;

    if (!mounted) return;

    setState(() {
      _isAuthenticated = remoteApi.isAuthenticated;
    });

    // If already authenticated, load the current user information
    if (_isAuthenticated) {
      _loadUserInfo();
    }
  }

  /// Initialize the system information
  Future<void> _initSystemInfo() async {
    _systemInfo = await SystemInfoService.instance.getSystemInfo();
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _agentServerSubscription?.cancel();
    _opentoolDaemonSubscription?.cancel();
    _harnessServerSubscription?.cancel();
    _authSubscription?.cancel();
    super.dispose();
  }

  /// Initialize the Agent Server status listener
  void _initAgentServerStatus() {
    _agentServerRunning = AgentServerService.instance.isRunning;
    _agentServerStatusKey = _agentServerRunning ? 'running' : null;

    _agentServerSubscription = AgentServerService.instance.statusStream.listen((status) {
      if (mounted) {
        setState(() {
          switch (status.state) {
            case AgentServerState.stopped:
              _agentServerRunning = false;
              _agentServerLoading = false;
              _agentServerStatusKey = null;
              break;
            case AgentServerState.starting:
              _agentServerLoading = true;
              _agentServerStatusKey = 'starting';
              break;
            case AgentServerState.running:
              _agentServerRunning = true;
              _agentServerLoading = false;
              _agentServerStatusKey = 'running_port';
              break;
            case AgentServerState.error:
              _agentServerRunning = false;
              _agentServerLoading = false;
              _agentServerStatusKey = 'error:${status.message}';
              break;
          }
        });
      }
    });
  }

  /// Initialize the Opentool Daemon status listener
  void _initOpentoolDaemonStatus() {
    _opentoolDaemonRunning = OpentoolDaemonService.instance.isRunning;
    _opentoolDaemonStatusKey = _opentoolDaemonRunning ? 'running' : null;

    _opentoolDaemonSubscription = OpentoolDaemonService.instance.statusStream.listen((status) {
      if (mounted) {
        setState(() {
          switch (status.state) {
            case OpentoolDaemonState.stopped:
              _opentoolDaemonRunning = false;
              _opentoolDaemonLoading = false;
              _opentoolDaemonStatusKey = null;
              break;
            case OpentoolDaemonState.starting:
              _opentoolDaemonLoading = true;
              _opentoolDaemonStatusKey = 'starting';
              break;
            case OpentoolDaemonState.running:
              _opentoolDaemonRunning = true;
              _opentoolDaemonLoading = false;
              _opentoolDaemonStatusKey = 'running_port';
              break;
            case OpentoolDaemonState.error:
              _opentoolDaemonRunning = false;
              _opentoolDaemonLoading = false;
              _opentoolDaemonStatusKey = 'error:${status.message}';
              break;
          }
        });
      }
    });
  }

  /// Initialize the Harness server status listener
  void _initHarnessServerStatus() {
    if (!_harnessServerSupported) return;

    _harnessServerRunning = HarnessServerService.instance.isRunning;
    _harnessServerStatusKey = _harnessServerRunning ? 'running' : null;

    _harnessServerSubscription = HarnessServerService.instance.statusStream.listen((status) {
      if (mounted) {
        setState(() {
          switch (status.state) {
            case HarnessServerState.stopped:
              _harnessServerRunning = false;
              _harnessServerLoading = false;
              _harnessServerStatusKey = null;
              break;
            case HarnessServerState.starting:
              _harnessServerLoading = true;
              _harnessServerStatusKey = 'starting';
              break;
            case HarnessServerState.running:
              _harnessServerRunning = true;
              _harnessServerLoading = false;
              _harnessServerStatusKey = 'running';
              break;
            case HarnessServerState.error:
              _harnessServerRunning = false;
              _harnessServerLoading = false;
              _harnessServerStatusKey = 'error:${status.message}';
              break;
          }
        });
      }
    });
  }

  /// Toggle the Agent Server state
  Future<void> _toggleAgentServer(bool enable) async {
    if (_agentServerLoading) return;

    setState(() {
      _agentServerLoading = true;
    });

    if (enable) {
      final result = await AgentServerService.instance.startServer();
      if (!result.success && mounted) {
        NotificationService.instance.error('startFailed'.tr, result.error ?? 'unknownError'.tr);
      }
    } else {
      await AgentServerService.instance.stopServer();
    }
  }

  /// Toggle the Opentool Daemon state
  Future<void> _toggleOpentoolDaemon(bool enable) async {
    if (_opentoolDaemonLoading) return;

    setState(() {
      _opentoolDaemonLoading = true;
    });

    if (enable) {
      final result = await OpentoolDaemonService.instance.startDaemon();
      if (!result.success && mounted) {
        NotificationService.instance.error('startFailed'.tr, result.error ?? 'unknownError'.tr);
      }
    } else {
      await OpentoolDaemonService.instance.stopDaemon();
    }
  }

  /// Toggle the Harness server state
  Future<void> _toggleHarnessServer(bool enable) async {
    if (_harnessServerLoading) return;

    setState(() {
      _harnessServerLoading = true;
    });

    if (enable) {
      final nodeBin = await HarnessRuntimePaths.findNodeBinary();
      final result = await HarnessServerService.instance.startServer(
        port: ApiConfig.defaultHarnessPort,
        gatewayPort: GatewayHost.instance.currentPort,
        nodeBin: nodeBin,
      );
      if (!result.success && mounted) {
        // Some failure paths do not emit a status event, so reset the loading flag explicitly
        setState(() {
          _harnessServerLoading = false;
        });
        NotificationService.instance.error('startFailed'.tr, result.error ?? 'unknownError'.tr);
      }
    } else {
      await HarnessServerService.instance.stopServer();
      if (mounted) {
        setState(() {
          _harnessServerLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sidebarColor = isDark
        ? const Color(0xFF1C2022)
        : const Color(0xFFF5F5F7);
    final contentBackgroundColor = isDark
        ? const Color(0xFF22262A)
        : const Color(0xFFF5F5F7);
    final titleColor = isDark
        ? Colors.white
        : const Color(0xFF1D1D1F);

    return Obx(() {
      // Observe language changes to trigger a rebuild
      Get.find<LocaleController>().locale.value;

      return Row(
        children: [
          Container(
            width: 200,
            color: sidebarColor,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                  child: Text(
                    'AgentOS',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _settingsItems.length,
                    itemBuilder: (context, index) {
                      final item = _settingsItems[index];
                      final isSelected = index == _selectedIndex;
                      
                      return InkWell(
                        onTap: () {
                          final enteringAbout =
                              item.id == 'about' && index != _selectedIndex;
                          setState(() => _selectedIndex = index);
                          // When entering the "About" page, silently check for updates once, with the result shown through in-page status text / the update dialog
                          if (enteringAbout) {
                            unawaited(
                              AppUpdateService.instance
                                  .checkWhenEnteringAbout(),
                            );
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          margin: const EdgeInsets.only(bottom: 4),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? const Color(0xFF007AFF).withValues(alpha: 0.1)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  color: item.color,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Icon(
                                  item.icon,
                                  color: Colors.white,
                                  size: 16,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  item.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: isSelected
                                        ? const Color(0xFF007AFF)
                                        : (isDark
                                            ? Colors.white
                                            : const Color(0xFF1D1D1F)),
                                    fontWeight: isSelected
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              color: contentBackgroundColor,
              padding: const EdgeInsets.all(24),
              child: _buildSettingsContent(),
            ),
          ),
        ],
      );
    });
  }

  Widget _buildSettingsContent() {
    final item = _settingsItems[_selectedIndex];

    switch (item.id) {
      case 'appearance':
        return _buildAppearanceSettings(item);
      case 'notifications':
        return NotificationPanel(color: item.color);
      case 'privacy':
        return PrivacyPanel(color: item.color);
      case 'systemServices':
        return _buildSystemServicesSettings(item);
      case 'language':
        return _buildLanguageSettings(item);
      case 'systemInfo':
        return _buildSystemInfoSettings(item);
      case 'about':
        return _buildAboutSettings(item);
      case 'account':
        return _buildLoginSettings(item);
      default:
        return const SizedBox.shrink();
    }
  }

  /// Build the language settings page
  Widget _buildLanguageSettings(_SettingsItem item) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final dropdownBg = isDark ? const Color(0xFF3A3A3C) : const Color(0xFFF2F2F7);
    final localeController = Get.find<LocaleController>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: item.color,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(item.icon, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 16),
            Text(
              'language'.tr,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 32),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          decoration: _panelDecoration(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'language'.tr,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: titleColor),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'languageDesc'.tr,
                        style: TextStyle(fontSize: 13, color: subtitleColor),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: dropdownBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Theme(
                    data: Theme.of(context).copyWith(
                      popupMenuTheme: PopupMenuThemeData(
                        color: cardColor,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      hoverColor: Colors.transparent,
                      highlightColor: Colors.transparent,
                      splashColor: Colors.transparent,
                      focusColor: Colors.transparent,
                    ),
                    child: PopupMenuButton<AppLocale>(
                      initialValue: localeController.locale.value,
                      onSelected: (locale) {
                        localeController.setLocale(locale);
                        final localeStr = locale == AppLocale.system ? 'system' : (locale == AppLocale.en ? 'en' : 'zh');
                        SystemPrefsService.instance.saveLocale(localeStr);
                        setState(() {});
                      },
                      offset: const Offset(0, 36),
                      position: PopupMenuPosition.under,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      color: cardColor,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 160),
                      popUpAnimationStyle: AnimationStyle(duration: const Duration(milliseconds: 150)),
                      itemBuilder: (_) => [
                        PopupMenuItem<AppLocale>(
                          value: AppLocale.system,
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: _LanguageMenuItem(
                            label: 'followSystem'.tr,
                            isSelected: localeController.locale.value == AppLocale.system,
                            defaultColor: titleColor,
                            hoverColor: isDark ? const Color(0xFF6CB4EE) : const Color(0xFF007AFF),
                          ),
                        ),
                        PopupMenuItem<AppLocale>(
                          value: AppLocale.zh,
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: _LanguageMenuItem(
                            label: '中文',
                            isSelected: localeController.locale.value == AppLocale.zh,
                            defaultColor: titleColor,
                            hoverColor: isDark ? const Color(0xFF6CB4EE) : const Color(0xFF007AFF),
                          ),
                        ),
                        PopupMenuItem<AppLocale>(
                          value: AppLocale.en,
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: _LanguageMenuItem(
                            label: 'English',
                            isSelected: localeController.locale.value == AppLocale.en,
                            defaultColor: titleColor,
                            hoverColor: isDark ? const Color(0xFF6CB4EE) : const Color(0xFF007AFF),
                          ),
                        ),
                      ],
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            localeController.displayName,
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: titleColor),
                          ),
                          const SizedBox(width: 4),
                          Icon(Icons.unfold_more, size: 16, color: subtitleColor),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Build the appearance settings page (theme mode + wallpaper)
  Widget _buildAppearanceSettings(_SettingsItem item) {
    final themeController = Get.find<ThemeController>();
    final wallpaperController = Get.find<WallpaperController>();

    return Obx(() {
      final mode = themeController.themeMode.value;
      final isDark =
          Theme.of(Get.context ?? Get.overlayContext!).brightness == Brightness.dark;
      final panelColor = isDark
          ? Colors.white.withValues(alpha: 0.04)
          : const Color(0xFFF5F5F7);
      final primaryTextColor =
          isDark ? Colors.white : const Color(0xFF1D1D1F);
      final secondaryTextColor =
          isDark ? Colors.white70 : const Color(0xFF48484A);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Title
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: item.color,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  item.icon,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              const SizedBox(width: 16),
              Text(
                'appearance'.tr,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: primaryTextColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Theme mode (Apple style: a three-way choice of cards)
                  _ThemeModeSection(
                    mode: mode,
                    isDark: isDark,
                    panelColor: panelColor,
                    primaryTextColor: primaryTextColor,
                    secondaryTextColor: secondaryTextColor,
                    onSystem: () => themeController.setSystem(),
                    onLight: () => themeController.setLight(),
                    onDark: () => themeController.setDark(),
                  ),
                  const SizedBox(height: 24),
                  // Wallpaper settings area
                  _WallpaperSection(
                    controller: wallpaperController,
                    isDark: isDark,
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      );
    });
  }

  /// Build the debug page with Tab switching
  Widget _buildDebugPageWithTabs() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
    final textColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final activeColor = const Color(0xFF007AFF);
    final inactiveColor = isDark ? Colors.white54 : Colors.grey.shade500;

    return Container(
      color: bgColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                IconButton(
                  icon: Icon(Icons.arrow_back, color: textColor, size: 20),
                  onPressed: () => setState(() => _debugPageIndex = -1),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                ),
                const SizedBox(width: 12),
                _buildDebugTab('debugTabUpdate'.tr, 0, activeColor, inactiveColor),
                const SizedBox(width: 16),
                _buildDebugTab('debugTabLog'.tr, 1, activeColor, inactiveColor),
                const SizedBox(width: 16),
                _buildDebugTab('debugTabApi'.tr, 2, activeColor, inactiveColor),
                const SizedBox(width: 16),
                _buildDebugTab('debugTabAgentStore'.tr, 3, activeColor, inactiveColor),
                const SizedBox(width: 16),
                _buildDebugTab('debugTabMemory'.tr, 4, activeColor, inactiveColor),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: switch (_debugPageIndex) {
              0 => UpdateDebugPage(onBack: null),
              2 => const ApiDebugPage(),
              3 => const CatalogDebugPage(),
              4 => _buildMemoryDebugTab(),
              _ => const LogDebugPage(),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDebugTab(String label, int index, Color activeColor, Color inactiveColor) {
    final isActive = _debugPageIndex == index;
    return GestureDetector(
      onTap: () => setState(() => _debugPageIndex = index),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isActive ? activeColor : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
            color: isActive ? activeColor : inactiveColor,
          ),
        ),
      ),
    );
  }

  Widget _buildMemoryDebugTab() {
    final kernelService = GatewayHost.instance.kernelMemoryDebugService;
    if (kernelService == null) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final textColor = isDark ? Colors.white60 : Colors.grey.shade600;
      return Center(
        child: Text(
          'kernelNotStarted'.tr,
          style: TextStyle(fontSize: 14, color: textColor),
        ),
      );
    }
    return MemoryDebugPage(kernelService: kernelService, onBack: null);
  }

  /// Handle consecutive clicks on the version text
  void _handleVersionTap() {
    final now = DateTime.now();
    if (_versionFirstTapTime == null ||
        now.difference(_versionFirstTapTime!) > _versionDebugTapWindow) {
      _versionTapCount = 0;
      _versionFirstTapTime = now;
    }
    _versionTapCount++;
    if (_versionTapCount >= _versionDebugTapThreshold) {
      _versionTapCount = 0;
      _versionFirstTapTime = null;
      setState(() => _debugPageIndex = 0);
    }
  }

  /// Build the About page
  Widget _buildAboutSettings(_SettingsItem item) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final updateService = AppUpdateService.instance;

    updateService.refreshSettings();

    if (_debugPageIndex >= 0) {
      return _buildDebugPageWithTabs();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: item.color,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(item.icon, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 16),
            const Text(
              'AgentOS',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: 32),
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  decoration: _panelDecoration(context),
                  child: Obx(() {
                    final status = updateService.updateStatus.value;

                    String statusText;
                    Color? statusColor;
                    switch (status) {
                      case updater.UpdateStatus.checking:
                        statusText = 'checkingForUpdates'.tr;
                        statusColor = subtitleColor;
                      case updater.UpdateStatus.available:
                        statusText = 'updateAvailable'.tr;
                        statusColor = const Color(0xFFFF9500);
                      case updater.UpdateStatus.downloading:
                        final fraction =
                            updateService.progress.value?.fraction;
                        statusText = fraction == null
                            ? ''
                            : '${(fraction * 100).toStringAsFixed(0)}%';
                        statusColor = subtitleColor;
                      case updater.UpdateStatus.preparing:
                        statusText = 'updatePreparing'.tr;
                        statusColor = subtitleColor;
                      case updater.UpdateStatus.downloaded:
                        statusText = 'updateReady'.tr;
                        statusColor = const Color(0xFF34C759);
                      case updater.UpdateStatus.installing:
                        statusText = 'updateInstalling'.tr;
                        statusColor = subtitleColor;
                      case updater.UpdateStatus.upToDate:
                        statusText = 'upToDate'.tr;
                        statusColor = const Color(0xFF34C759);
                      case updater.UpdateStatus.error:
                        statusText = 'updateCheckError'.tr;
                        statusColor = const Color(0xFFFF3B30);
                      case updater.UpdateStatus.idle:
                        statusText = '';
                        statusColor = null;
                    }

                    // The button is disabled while in progress; when there is an update to handle, the button opens the update dialog
                    final bool btnDisabled =
                        status == updater.UpdateStatus.checking ||
                        status == updater.UpdateStatus.installing;
                    final bool showUpdateDialog =
                        status == updater.UpdateStatus.available ||
                        status == updater.UpdateStatus.downloading ||
                        status == updater.UpdateStatus.preparing ||
                        status == updater.UpdateStatus.downloaded;
                    final bool isDownloaded =
                        status == updater.UpdateStatus.downloaded;
                    final bool showSpinner =
                        status == updater.UpdateStatus.checking ||
                        status == updater.UpdateStatus.downloading ||
                        status == updater.UpdateStatus.preparing ||
                        status == updater.UpdateStatus.installing;
                    final String btnText;
                    switch (status) {
                      case updater.UpdateStatus.checking:
                        btnText = 'updateCheckingBtn'.tr;
                      case updater.UpdateStatus.downloading:
                        btnText = 'updateDownloadingBtn'.tr;
                      case updater.UpdateStatus.preparing:
                        btnText = 'updatePreparing'.tr;
                      case updater.UpdateStatus.available:
                        btnText = 'updateViewBtn'.tr;
                      case updater.UpdateStatus.downloaded:
                        btnText = 'installUpdateBtn'.tr;
                      case updater.UpdateStatus.installing:
                        btnText = 'updateInstalling'.tr;
                      default:
                        btnText = 'checkForUpdatesTitle'.tr;
                    }

                    final autoCheck = updateService.autoCheckEnabled.value;
                    final autoDownload = updateService.autoDownloadEnabled.value;

                    return Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Row(
                            children: [
                              Expanded(
                                child: GestureDetector(
                                  onTap: _handleVersionTap,
                                  behavior: HitTestBehavior.opaque,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'version'.tr,
                                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: titleColor),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        AppConstants.appVersion,
                                        style: TextStyle(fontSize: 14, color: subtitleColor),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Column(
                                children: [
                                  SizedBox(
                                    height: 32,
                                    child: ElevatedButton(
                                      onPressed: btnDisabled
                                          ? null
                                          : showUpdateDialog
                                              ? showAppUpdateDialog
                                              : () => updateService.checkForUpdates(),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: isDownloaded
                                            ? const Color(0xFF34C759)
                                            : const Color(0xFF007AFF),
                                        foregroundColor: Colors.white,
                                        disabledBackgroundColor: isDark ? const Color(0xFF3A3A3C) : const Color(0xFFE5E5EA),
                                        padding: const EdgeInsets.symmetric(horizontal: 16),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                        elevation: 0,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (showSpinner) ...[
                                            SizedBox(
                                              width: 12,
                                              height: 12,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 1.5,
                                                color: btnDisabled
                                                    ? (isDark ? Colors.white38 : Colors.grey)
                                                    : Colors.white,
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                          ],
                                          Text(
                                            btnText,
                                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (statusText.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      statusText,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: statusColor ?? subtitleColor,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        if ((Platform.isMacOS || Platform.isWindows) && updateService.feedEnabled) ...[
                          Divider(height: 1, color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06)),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'autoCheckForUpdates'.tr,
                                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: titleColor),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'autoCheckForUpdatesDesc'.tr,
                                        style: TextStyle(fontSize: 13, color: subtitleColor),
                                      ),
                                    ],
                                  ),
                                ),
                                SettingsSwitch(
                                  value: autoCheck,
                                  activeTrackColor: const Color(0xFF34C759),
                                  onChanged: (value) => updateService.setAutoCheck(value),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (Platform.isMacOS && updateService.feedEnabled) ...[
                          Divider(height: 1, color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06)),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'autoDownloadUpdates'.tr,
                                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: titleColor),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'autoDownloadUpdatesDesc'.tr,
                                        style: TextStyle(fontSize: 13, color: subtitleColor),
                                      ),
                                    ],
                                  ),
                                ),
                                SettingsSwitch(
                                  value: autoDownload,
                                  activeTrackColor: const Color(0xFF34C759),
                                  onChanged: (value) => updateService.setAutoDownload(value),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (!AppUpdateService.platformSupported || !updateService.feedEnabled) ...[
                          Divider(height: 1, color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06)),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: Row(
                              children: [
                                Icon(Icons.info_outline, size: 16, color: subtitleColor),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    // Linux has no updater; a build without an update feed (fork / contributor / debug) has none by design
                                    (AppUpdateService.platformSupported
                                            ? 'updatesDisabledInThisBuild'
                                            : 'linuxUpdateNotSupported')
                                        .tr,
                                    style: TextStyle(fontSize: 13, color: subtitleColor),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    );
                  }),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ],
    );
  }
  
  /// Build the system information page
  Widget _buildSystemInfoSettings(_SettingsItem item) {
    final info = _systemInfo;
    
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Title
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: item.color,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                item.icon,
                color: Colors.white,
                size: 22,
              ),
            ),
            const SizedBox(width: 16),
            Text(
              'systemInfo'.tr,
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 32),
        
        if (info == null)
          const Center(child: CircularProgressIndicator())
        else
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  // System overview
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: _panelDecoration(context),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              _getOSIcon(info.os),
                              size: 20,
                              color: const Color(0xFF667eea),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'systemOverview'.tr,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _buildAboutInfoRow('cpuArch'.tr, info.archName),
                        const Divider(height: 20),
                        _buildAboutInfoRow('cpuCores'.tr, 'cpuCoresUnit'.trParams({'count': '${info.cpuCores}'})),
                        const Divider(height: 20),
                        _buildAboutInfoRow('systemMemory'.tr, info.memoryDisplay),
                        if (info.isAppleSilicon) ...[
                          const Divider(height: 20),
                          _buildAboutInfoRow('appleSilicon'.tr, 'appleSiliconYes'.tr),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  // SIMD support
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: _panelDecoration(context),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.speed, size: 20, color: Color(0xFF667eea)),
                            const SizedBox(width: 8),
                            Text(
                              'instructionSet'.tr,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _buildSIMDRow('AVX2', info.simdSupport.hasAVX2),
                        _buildSIMDRow('AVX', info.simdSupport.hasAVX),
                        _buildSIMDRow('SSE4.2', info.simdSupport.hasSSE42),
                        _buildSIMDRow('NEON (ARM)', info.simdSupport.hasNEON),
                        _buildSIMDRow('Metal (macOS)', info.simdSupport.hasMetal),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF667eea).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.bolt, color: Color(0xFF667eea), size: 18),
                              const SizedBox(width: 8),
                              Text(
                                '${'bestAcceleration'.tr}: ${info.simdSupport.bestAvailable}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFF667eea),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
      ],
    );
  }
  
  IconData _getOSIcon(OSType os) {
    switch (os) {
      case OSType.macOS:
        return Icons.laptop_mac;
      case OSType.windows:
        return Icons.desktop_windows;
      case OSType.linux:
        return Icons.computer;
      default:
        return Icons.device_unknown;
    }
  }
  
  Widget _buildSIMDRow(String name, bool supported) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          // Status icon: kept the same in light and dark modes
          Icon(
            supported ? Icons.check_circle : Icons.cancel,
            size: 16,
            color: supported ? const Color(0xFF34C759) : Colors.grey.shade400,
          ),
          const SizedBox(width: 8),
          Text(
            name,
            style: TextStyle(
              fontSize: 13,
              color: supported
                  ? (Theme.of(context).brightness == Brightness.dark
                      ? Colors.white
                      : Colors.black87)
                  : (Theme.of(context).brightness == Brightness.dark
                      ? Colors.white60
                      : Colors.grey.shade500),
            ),
          ),
        ],
      ),
    );
  }

  /// Build an info row of the About page
  Widget _buildAboutInfoRow(String label, String value) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: isDark ? Colors.white60 : Colors.grey.shade600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white : const Color(0xFF1D1D1F),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Build the system services settings page (merging LiteAgent, OpenTool, Harness)
  Widget _buildSystemServicesSettings(_SettingsItem item) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: item.color,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(item.icon, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 16),
            Text(
              'systemServices'.tr,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 32),
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // LiteAgent group
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: _panelDecoration(context),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: const Color(0xFF34C759),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Icon(Icons.smart_toy, color: Colors.white, size: 16),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'LiteAgent',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: titleColor),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _buildServiceRow(
                        'enableLiteAgent'.tr,
                        _agentServerStatusText,
                        trailing: _agentServerLoading
                            ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                            : SettingsSwitch(
                                value: _agentServerRunning,
                                onChanged: _toggleAgentServer,
                                activeTrackColor: const Color(0xFF34C759),
                              ),
                      ),
                      if (_agentServerRunning) ...[
                        Divider(height: 1, color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06)),
                        _buildServiceRow(
                          'apiAddress'.tr,
                          ApiConfig.getServiceUrl(ApiConfig.liteagentPath),
                          trailing: IconButton(
                            icon: const Icon(Icons.copy, size: 20),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: ApiConfig.getServiceUrl(ApiConfig.liteagentPath)));
                              NotificationService.instance.success('copied'.tr, 'apiAddressCopied'.tr);
                            },
                            tooltip: 'copyTooltip'.tr,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Text(
                        'liteAgentDesc'.tr,
                        style: TextStyle(fontSize: 13, color: subtitleColor, height: 1.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // OpenTool group
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: _panelDecoration(context),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: const Color(0xFF5856D6),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Icon(Icons.hub, color: Colors.white, size: 16),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'OpenTool',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: titleColor),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _buildServiceRow(
                        'enableOpentoolDaemon'.tr,
                        _opentoolDaemonStatusText,
                        trailing: _opentoolDaemonLoading
                            ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                            : SettingsSwitch(
                                value: _opentoolDaemonRunning,
                                onChanged: _toggleOpentoolDaemon,
                                activeTrackColor: const Color(0xFF5856D6),
                              ),
                      ),
                      if (_opentoolDaemonRunning) ...[
                        Divider(height: 1, color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06)),
                        _buildServiceRow(
                          'apiAddress'.tr,
                          ApiConfig.getServiceUrl(ApiConfig.opentoolPath),
                          trailing: IconButton(
                            icon: const Icon(Icons.copy, size: 20),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: ApiConfig.getServiceUrl(ApiConfig.opentoolPath)));
                              NotificationService.instance.success('copied'.tr, 'apiAddressCopied'.tr);
                            },
                            tooltip: 'copyTooltip'.tr,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Text(
                        'opentoolDaemonDesc'.tr,
                        style: TextStyle(fontSize: 13, color: subtitleColor, height: 1.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Harness server group (the sidecar only runs on macOS / Windows)
                if (_harnessServerSupported) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: _panelDecoration(context),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: const Color(0xFFFF9500),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(Icons.account_tree, color: Colors.white, size: 16),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              'Harness',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: titleColor),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        _buildServiceRow(
                          'enableHarnessServer'.tr,
                          _harnessServerStatusText,
                          trailing: _harnessServerLoading
                              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                              : SettingsSwitch(
                                  value: _harnessServerRunning,
                                  onChanged: _toggleHarnessServer,
                                  activeTrackColor: const Color(0xFFFF9500),
                                ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'harnessServerDesc'.tr,
                          style: TextStyle(fontSize: 13, color: subtitleColor, height: 1.5),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildServiceRow(String title, String subtitle, {Widget? trailing}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white : const Color(0xFF1D1D1F),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white70 : Colors.grey.shade600,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  /// Build the login settings page
  Widget _buildLoginSettings(_SettingsItem item) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Title
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: item.color,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                item.icon,
                color: Colors.white,
                size: 22,
              ),
            ),
            const SizedBox(width: 16),
            Text(
              'account'.tr,
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 32),
        // Content area
        Expanded(
          child: _isAuthenticated
              ? _buildUserInfo()
              : _buildLoginPrompt(item),
        ),
      ],
    );
  }

  /// Build the login prompt
  Widget _buildLoginPrompt(_SettingsItem item) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: item.color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(40),
            ),
            child: Icon(
              Icons.person_outline,
              size: 40,
              color: item.color,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'notLoggedIn'.tr,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'loginPrompt'.tr,
            style: TextStyle(
              fontSize: 14,
              color: Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 32),
          ElevatedButton(
            onPressed: () => _showLoginDialog(),
            style: ElevatedButton.styleFrom(
              backgroundColor: item.color,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: Text(
              'login'.tr,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Load the user information
  Future<void> _loadUserInfo() async {
    if (!_isAuthenticated || _isLoadingAccount) return;

    setState(() {
      _isLoadingAccount = true;
    });

    try {
      final account = await RemoteApiService.instance.getUserInfo();
      if (mounted) {
        setState(() {
          _account = account;
          _isLoadingAccount = false;
        });
      }
    } catch (e) {
      if (mounted) {
        AppLogger.settings.warning('Failed to fetch user info: $e');
        if (isAuthenticationFailure(e)) {
          // Not signed in (any more): show the login prompt rather than a stale identity.
          _resetAccountState();
        } else {
          setState(() {
            _isLoadingAccount = false;
          });
        }
      }
    }
  }

  /// Build the account page content (identity card plus subscription and balance overview)
  Widget _buildUserInfo() {
    return AccountPanel(
      account: _account,
      isLoadingAccount: _isLoadingAccount,
      serverAddress: _authClient?.currentServerAddress,
      accessToken: _authClient?.currentToken?.accessToken,
      onLogout: _handleLogout,
      onReloadAccount: _loadUserInfo,
      onBillingReady: _fitWindowForBilling,
    );
  }

  /// The balance and plan cards are tall: give the settings window the tallest height the desktop
  /// allows (below the top menu bar, with the same distance kept free at the bottom).
  void _fitWindowForBilling() {
    if (_billingWindowFitted || !mounted) return;
    _billingWindowFitted = true;
    if (!Get.isRegistered<SystemController>()) return;
    Get.find<SystemController>()
        .fitAppWindowVertically('settings', MediaQuery.sizeOf(context).height);
  }

  /// Show the login dialog
  Future<void> _showLoginDialog() async {
    await LoginDialog.show(
      context,
      authClient: _authClient,
      onLoginSuccess: (authClient) {
        setState(() {
          _authClient = authClient;
          _isAuthenticated = authClient.isAuthenticated;
        });
        // Get the user information
        _loadUserInfo();
      },
    );
  }

  /// Handle logout (revoke the Token remotely + clear local state)
  Future<void> _handleLogout() async {
    final confirmed = await LogoutConfirmDialog.show(context);

    if (confirmed && _authClient != null) {
      try {
        await _authClient!.logout();
        _applyLoggedOutState();
        NotificationService.instance.success('logoutSuccess'.tr, 'logoutSuccessMsg'.tr);
      } catch (e) {
        _applyLoggedOutState();
        NotificationService.instance.warning('logout'.tr, 'logoutErrorMsg'.tr);
      }
    }
  }

  void _applyLoggedOutState() {
    RemoteApiService.instance.clearAuthClient();
    eventBus.emit<AuthEvent>(AuthLogoutEvent());
    _resetAccountState();
  }

  /// Switches the page to the logged-out state and forgets everything tied to the account.
  void _resetAccountState() {
    if (!mounted) return;
    setState(() {
      _isAuthenticated = false;
      _account = null;
      _isLoadingAccount = false;
      _billingWindowFitted = false;
    });
  }

}

/// Default wallpaper preview: uses a light gradient to fill the whole thumbnail
Widget _buildDefaultWallpaperPreviewWidget() {
  return ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: Stack(
      fit: StackFit.expand,
      children: [
        // Dark half (bottom-right, filling as the bottom layer)
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF0B1020),
                Color(0xFF151B2E),
                Color(0xFF1E2740),
                Color(0xFF2A3354),
                Color(0xFF344068),
                Color(0xFF3F4C7C),
              ],
              stops: [0.0, 0.2, 0.4, 0.6, 0.8, 1.0],
            ),
          ),
          child: CustomPaint(
            painter: _WallpaperWavePainter(baseAlpha: 0.06, secondAlpha: 0.03),
            child: const SizedBox.expand(),
          ),
        ),
        // Light half (the left part)
        ClipPath(
          clipper: _LeftHalfClipper(),
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF667eea),
                  Color(0xFF764ba2),
                  Color(0xFFf093fb),
                  Color(0xFFf5576c),
                  Color(0xFF4facfe),
                  Color(0xFF00f2fe),
                ],
                stops: [0.0, 0.2, 0.4, 0.6, 0.8, 1.0],
              ),
            ),
            child: CustomPaint(
              painter: _WallpaperWavePainter(baseAlpha: 0.10, secondAlpha: 0.05),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Clip the left part
class _LeftHalfClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    return Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width / 2, size.height));
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> old) => false;
}

class _WallpaperWavePainter extends CustomPainter {
  final double baseAlpha;
  final double secondAlpha;

  const _WallpaperWavePainter({
    required this.baseAlpha,
    required this.secondAlpha,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;

    final path1 = Path();
    path1.moveTo(0, size.height * 0.7);
    path1.quadraticBezierTo(
      size.width * 0.25, size.height * 0.6,
      size.width * 0.5, size.height * 0.7,
    );
    path1.quadraticBezierTo(
      size.width * 0.75, size.height * 0.8,
      size.width, size.height * 0.65,
    );
    path1.lineTo(size.width, size.height);
    path1.lineTo(0, size.height);
    path1.close();
    canvas.drawPath(path1, paint..color = Colors.white.withValues(alpha: baseAlpha));

    final path2 = Path();
    path2.moveTo(0, size.height * 0.8);
    path2.quadraticBezierTo(
      size.width * 0.3, size.height * 0.75,
      size.width * 0.6, size.height * 0.85,
    );
    path2.quadraticBezierTo(
      size.width * 0.85, size.height * 0.92,
      size.width, size.height * 0.8,
    );
    path2.lineTo(size.width, size.height);
    path2.lineTo(0, size.height);
    path2.close();
    canvas.drawPath(path2, paint..color = Colors.white.withValues(alpha: secondAlpha));
  }

  @override
  bool shouldRepaint(covariant _WallpaperWavePainter old) =>
      baseAlpha != old.baseAlpha || secondAlpha != old.secondAlpha;
}

/// Theme mode selection (Apple style: three selectable cards)
class _ThemeModeSection extends StatelessWidget {
  final ThemeMode mode;
  final bool isDark;
  final Color panelColor;
  final Color primaryTextColor;
  final Color secondaryTextColor;
  final VoidCallback onSystem;
  final VoidCallback onLight;
  final VoidCallback onDark;

  const _ThemeModeSection({
    required this.mode,
    required this.isDark,
    required this.panelColor,
    required this.primaryTextColor,
    required this.secondaryTextColor,
    required this.onSystem,
    required this.onLight,
    required this.onDark,
  });

  static const _accentBlue = Color(0xFF007AFF);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: panelColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'appearanceLabel'.tr,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _ThemeModeCard(
                  label: 'lightMode'.tr,
                  subtitle: 'lightModeDesc'.tr,
                  icon: Icons.light_mode_outlined,
                  isSelected: mode == ThemeMode.light,
                  isDark: isDark,
                  onTap: onLight,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _ThemeModeCard(
                  label: 'darkMode'.tr,
                  subtitle: 'darkModeDesc'.tr,
                  icon: Icons.dark_mode_outlined,
                  isSelected: mode == ThemeMode.dark,
                  isDark: isDark,
                  onTap: onDark,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _ThemeModeCard(
                  label: 'autoMode'.tr,
                  subtitle: 'autoModeDesc'.tr,
                  icon: Icons.brightness_auto_outlined,
                  isSelected: mode == ThemeMode.system,
                  isDark: isDark,
                  onTap: onSystem,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ThemeModeCard extends StatefulWidget {
  final String label;
  final String subtitle;
  final IconData icon;
  final bool isSelected;
  final bool isDark;
  final VoidCallback onTap;

  const _ThemeModeCard({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.isSelected,
    required this.isDark,
    required this.onTap,
  });

  @override
  State<_ThemeModeCard> createState() => _ThemeModeCardState();
}

class _ThemeModeCardState extends State<_ThemeModeCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final borderColor = widget.isSelected
        ? _ThemeModeSection._accentBlue
        : (widget.isDark
            ? Colors.white.withValues(alpha: _hovered ? 0.2 : 0.08)
            : _hovered ? const Color(0xFFD1D1D6) : const Color(0xFFE5E5EA));
    final bgColor = widget.isSelected
        ? _ThemeModeSection._accentBlue.withValues(alpha: 0.12)
        : (widget.isDark
            ? Colors.white.withValues(alpha: _hovered ? 0.06 : 0.03)
            : _hovered ? const Color(0xFFF2F2F7) : const Color(0xFFF9F9FB));

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: borderColor, width: 2),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 22,
                color: widget.isSelected
                    ? _ThemeModeSection._accentBlue
                    : (widget.isDark ? Colors.white70 : const Color(0xFF48484A)),
              ),
              const SizedBox(height: 8),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: widget.isSelected ? FontWeight.w600 : FontWeight.w500,
                  color: widget.isSelected
                      ? _ThemeModeSection._accentBlue
                      : (widget.isDark ? Colors.white : const Color(0xFF1D1D1F)),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                widget.subtitle,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: widget.isDark ? Colors.white54 : const Color(0xFF636366),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Wallpaper selection area, supports expanding/collapsing one row
class _WallpaperSection extends StatefulWidget {
  final WallpaperController controller;
  final bool isDark;

  const _WallpaperSection({
    required this.controller,
    required this.isDark,
  });

  @override
  State<_WallpaperSection> createState() => _WallpaperSectionState();
}

class _WallpaperSectionState extends State<_WallpaperSection> {
  bool _expanded = false;

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp'],
      dialogTitle: 'selectWallpaper'.tr,
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.first.path;
    if (path == null) return;
    await widget.controller.addLocal(path);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final panelColor = isDark
        ? Colors.white.withValues(alpha: 0.04)
        : const Color(0xFFF5F5F7);
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);

    return Obx(() {
      // Read the Rx value synchronously inside Obx, to guarantee an immediate rebuild when the list updates
      final wallpapers = widget.controller.localWallpapers.toList();
      final currentConfig = widget.controller.current.value;

      return LayoutBuilder(
        builder: (context, constraints) {
          const spacing = 10.0;
          const minItemWidth = 100.0;
          final crossAxisCount =
              (constraints.maxWidth / (minItemWidth + spacing))
                  .floor()
                  .clamp(2, 12);

          // +1 default tile, +1 add tile
          final gridTotal = wallpapers.length + 2;
          final wallpaperCount = wallpapers.length + 1; // default + locals
          final needsExpand = gridTotal > crossAxisCount;
          final showCount =
              (_expanded || !needsExpand) ? gridTotal : crossAxisCount;

          final allTiles = <Widget>[
            _AddWallpaperTile(onTap: _pickFile),
            _DefaultWallpaperTile(
              isSelected: currentConfig.isBuiltIn,
              onTap: widget.controller.setBuiltIn,
            ),
            ...wallpapers.map(
              (path) => _LocalWallpaperTile(
                key: ValueKey(path),
                path: path,
                isSelected:
                    currentConfig.isLocal && currentConfig.filePath == path,
                onSelect: () => widget.controller.selectLocal(path),
                onDelete: () => widget.controller.removeLocal(path),
              ),
            ),
          ];

          final visibleTiles = allTiles.take(showCount).toList();

          return Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: panelColor,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'wallpaper'.tr,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: titleColor,
                      ),
                    ),
                    const Spacer(),
                    // Fixed placeholder, to avoid the whole row's height/width jittering when the number of wallpapers changes
                    SizedBox(
                      width: 88,
                      height: 32,
                      child: needsExpand
                          ? TextButton(
                              onPressed: () =>
                                  setState(() => _expanded = !_expanded),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                minimumSize: Size.zero,
                              ),
                              child: Text(
                                _expanded ? 'collapse'.tr : 'wallpaperShowAll'.trParams({'count': '$wallpaperCount'}),
                                style: const TextStyle(fontSize: 12),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                GridView.count(
                  crossAxisCount: crossAxisCount,
                  mainAxisSpacing: spacing,
                  crossAxisSpacing: spacing,
                  // Aspect ratio: slightly wider than tall, approximately a 16:10 thumbnail
                  childAspectRatio: 1.6,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  children: visibleTiles,
                ),
              ],
            ),
          );
        },
      );
    });
  }
}

/// Add wallpaper button tile
class _AddWallpaperTile extends StatefulWidget {
  final VoidCallback onTap;

  const _AddWallpaperTile({required this.onTap});

  @override
  State<_AddWallpaperTile> createState() => _AddWallpaperTileState();
}

class _AddWallpaperTileState extends State<_AddWallpaperTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark
        ? Colors.white.withValues(alpha: _hovered ? 0.10 : 0.06)
        : Colors.black.withValues(alpha: _hovered ? 0.10 : 0.06);
    final iconColor = isDark
        ? Colors.white.withValues(alpha: 0.55)
        : Colors.black.withValues(alpha: 0.40);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(Icons.image_outlined, size: 26, color: iconColor),
                  Positioned(
                    right: -5,
                    bottom: -3,
                    child: Container(
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF3A3A3C) : Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.add,
                        size: 11,
                        color: iconColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'addPhoto'.tr,
                style: TextStyle(fontSize: 10, color: iconColor),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Default wallpaper thumbnail (the selected state is indicated only by a blue border)
class _DefaultWallpaperTile extends StatelessWidget {
  final bool isSelected;
  final VoidCallback onTap;

  const _DefaultWallpaperTile({
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildDefaultWallpaperPreviewWidget(),
            // Selected/unselected border
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isSelected
                      ? const Color(0xFF007AFF)
                      : (isDark
                          ? Colors.white.withValues(alpha: 0.15)
                          : Colors.black.withValues(alpha: 0.08)),
                  width: isSelected ? 2.5 : 1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Local wallpaper thumbnail (selected border + delete button shown on hover)
class _LocalWallpaperTile extends StatefulWidget {
  final String path;
  final bool isSelected;
  final VoidCallback onSelect;
  final VoidCallback onDelete;

  const _LocalWallpaperTile({
    super.key,
    required this.path,
    required this.isSelected,
    required this.onSelect,
    required this.onDelete,
  });

  @override
  State<_LocalWallpaperTile> createState() => _LocalWallpaperTileState();
}

class _LocalWallpaperTileState extends State<_LocalWallpaperTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onSelect,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Image
              Image.file(
                File(widget.path),
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) {
                  return Container(
                    color: isDark ? Colors.white10 : Colors.grey.shade200,
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.broken_image_outlined,
                      size: 20,
                      color: isDark ? Colors.white54 : Colors.grey.shade500,
                    ),
                  );
                },
              ),
              // Selected/unselected border
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: widget.isSelected
                        ? const Color(0xFF007AFF)
                        : (isDark
                            ? Colors.white.withValues(alpha: 0.15)
                            : Colors.black.withValues(alpha: 0.08)),
                    width: widget.isSelected ? 2.5 : 1,
                  ),
                ),
              ),
              // Delete button: shown only on hover
              if (_hovered)
                Positioned(
                  top: 4,
                  right: 4,
                  child: GestureDetector(
                    onTap: widget.onDelete,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.close,
                        color: Colors.white,
                        size: 11,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LanguageMenuItem extends StatefulWidget {
  final String label;
  final bool isSelected;
  final Color defaultColor;
  final Color hoverColor;

  const _LanguageMenuItem({
    required this.label,
    required this.isSelected,
    required this.defaultColor,
    required this.hoverColor,
  });

  @override
  State<_LanguageMenuItem> createState() => _LanguageMenuItemState();
}

class _LanguageMenuItemState extends State<_LanguageMenuItem> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final textColor = _hovering ? widget.hoverColor : widget.defaultColor;
    final checkColor = _hovering ? widget.hoverColor : widget.defaultColor;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Row(
        children: [
          if (widget.isSelected)
            Icon(Icons.check, size: 14, color: checkColor)
          else
            const SizedBox(width: 14),
          const SizedBox(width: 8),
          Text(
            widget.label,
            style: TextStyle(fontSize: 14, color: textColor),
          ),
        ],
      ),
    );
  }
}

class _SettingsItem {
  final String id;
  final IconData icon;
  final Color color;

  _SettingsItem({
    required this.id,
    required this.icon,
    required this.color,
  });

  String get label {
    switch (id) {
      case 'account': return 'account'.tr;
      case 'appearance': return 'appearance'.tr;
      case 'language': return 'language'.tr;
      case 'notifications': return 'notifNativeTitle'.tr;
      case 'privacy': return 'privacy'.tr;
      case 'systemServices': return 'systemServices'.tr;
      case 'systemInfo': return 'systemInfo'.tr;
      case 'about': return 'about'.tr;
      default: return id;
    }
  }
}
