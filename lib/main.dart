import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';

// Edition
import 'edition/current_edition.dart';

// Kernel
import 'kernel/boot/bootstrap.dart';
import 'kernel/boot/splash_screen.dart';

// Theme
import 'shared/theme/theme_controller.dart';
import 'shared/app_root_rebuild.dart';

// i18n
import 'shared/i18n/app_strings.dart';
import 'shared/i18n/app_translations.dart';

// Logging
import 'shared/logging/logging.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Get.put(AppRootRebuild(), permanent: true);

  // Minimal window initialization: let the window show up as soon as possible with Splash content
  await windowManager.ensureInitialized();
  const windowOptions = WindowOptions(
    size: Size(1280, 800),
    minimumSize: Size(800, 600),
    center: true,
    backgroundColor: Color(0xFF1A1A2E),
    skipTaskbar: false,
    titleBarStyle: TitleBarStyle.hidden,
  );
  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  runApp(const AgentOSApp());
}

/// AgentOS desktop app
/// A Flutter-based cross-platform desktop OS simulator
class AgentOSApp extends StatefulWidget {
  const AgentOSApp({super.key});

  @override
  State<AgentOSApp> createState() => _AgentOSAppState();
}

class _AgentOSAppState extends State<AgentOSApp>
    with WidgetsBindingObserver, WindowListener {
  static const _lifecycleChannel = MethodChannel('com.agentos.desktop/lifecycle');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    windowManager.addListener(this);
    _setupWindowCloseInterception();
    if (Platform.isMacOS) {
      _setupLifecycleChannel();
    }
  }

  Future<void> _setupWindowCloseInterception() async {
    await windowManager.setPreventClose(true);
  }

  void _setupLifecycleChannel() {
    _lifecycleChannel.setMethodCallHandler((call) async {
      if (call.method == 'requestShutdown') {
        await Bootstrap.shutdown();
        await LoggerConfig.dispose();
        await _lifecycleChannel.invokeMethod('shutdownComplete');
      }
    });
  }

  @override
  void onWindowClose() async {
    if (Platform.isMacOS) {
      // macOS: closing the window = hide (exit is intercepted and handled by applicationShouldTerminate)
      await windowManager.hide();
    } else if (Platform.isWindows) {
      // Windows: closing the window = hide to the tray (exit is handled by TrayService._quitApp)
      await windowManager.hide();
      await windowManager.setSkipTaskbar(true);
    } else {
      // Linux: closing the window = exit (performs the full cleanup)
      await Bootstrap.shutdown();
      await LoggerConfig.dispose();
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
      exit(0);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      // The app is about to be destroyed by the system (fallback cleanup, covering scenarios such as Windows shutdown)
      Bootstrap.shutdown();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GetBuilder<AppRootRebuild>(
      builder: (_) => _buildApp(),
    );
  }

  Widget _buildApp() {
    // Before BootController finishes, ThemeController / LocaleController may not be registered yet.
    // Render the Splash with static defaults first; after BootController finishes initializing,
    // these two controllers get registered, and when BootGate switches to _MainShell
    // Obx notices their changes and triggers a rebuild.
    final hasTheme = Get.isRegistered<ThemeController>();
    final hasLocale = Get.isRegistered<LocaleController>();

    if (hasTheme && hasLocale) {
      return _buildThemedApp();
    }
    return _buildSplashApp();
  }

  /// Splash phase: no Theme / Locale controller yet
  Widget _buildSplashApp() {
    return GetMaterialApp(
      title: productDisplayName,
      debugShowCheckedModeBanner: false,
      translations: AppTranslations(),
      locale: _guessInitialLocale(),
      fallbackLocale: const Locale('en', 'US'),
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: _getSystemFontFamily(),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF007AFF),
          brightness: Brightness.dark,
        ),
      ),
      defaultTransition: Transition.fadeIn,
      home: const Scaffold(body: BootGate()),
    );
  }

  /// Main UI phase: Theme / Locale are ready
  Widget _buildThemedApp() {
    final themeController = Get.find<ThemeController>();

    return Obx(() {
      final localeController = Get.find<LocaleController>();
      final effectiveLocale = localeController.effectiveLocale;
      final flutterLocale = effectiveLocale == AppLocale.zh
          ? const Locale('zh', 'CN')
          : const Locale('en', 'US');

      return GetMaterialApp(
        title: productDisplayName,
        debugShowCheckedModeBanner: false,
        translations: AppTranslations(),
        locale: flutterLocale,
        fallbackLocale: const Locale('en', 'US'),
        theme: ThemeData(
          useMaterial3: true,
          fontFamily: _getSystemFontFamily(),
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF007AFF),
            brightness: Brightness.light,
          ),
          switchTheme: SwitchThemeData(
            thumbColor: WidgetStatePropertyAll(Colors.white),
          ),
        ),
        darkTheme: ThemeData(
          useMaterial3: true,
          fontFamily: _getSystemFontFamily(),
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF007AFF),
            brightness: Brightness.dark,
          ),
          switchTheme: SwitchThemeData(
            thumbColor: WidgetStatePropertyAll(Colors.white),
          ),
        ),
        themeMode: themeController.themeMode.value,
        builder: (context, child) {
          return child ?? const SizedBox.shrink();
        },
        defaultTransition: Transition.fadeIn,
        home: const Scaffold(body: BootGate()),
      );
    });
  }
}

Locale _guessInitialLocale() {
  final lang = Platform.localeName;
  if (lang.startsWith('zh')) return const Locale('zh', 'CN');
  return const Locale('en', 'US');
}

String? _getSystemFontFamily() {
  if (Platform.isMacOS) return '.AppleSystemUIFont';
  if (Platform.isWindows) return 'Microsoft YaHei';
  if (Platform.isLinux) return 'Roboto';
  return null;
}
