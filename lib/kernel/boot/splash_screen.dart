import 'dart:io';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';

import '../../services/registry/app_registry.dart';
import '../../services/system/installed_app_service.dart';
import '../../services/system/bundled_app_service.dart';
import '../../services/system/tray_service.dart';
import '../../desktop/shell/desktop_shell.dart';
import '../../desktop/window_manager/system_provider.dart';
import '../../apps/model_manager/model_manager_app.dart';

import 'boot_controller.dart';

/// Root Widget of splash screen -> main UI
///
/// Shows the Splash before initialization completes, and fades into DesktopShell after completion.
class BootGate extends StatefulWidget {
  const BootGate({super.key});

  @override
  State<BootGate> createState() => _BootGateState();
}

class _BootGateState extends State<BootGate> {
  late final BootController _bootController;

  @override
  void initState() {
    super.initState();
    _bootController = Get.put(BootController());
    _bootController.performBoot();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (_bootController.isReady.value) {
        return const _MainShell();
      }
      return _SplashView(controller: _bootController);
    });
  }
}

/// Splash screen
///
/// Centered logo + app name + linear progress bar + status text,
/// with a dark background, compatible with macOS/Windows.
class _SplashView extends StatefulWidget {
  final BootController controller;
  const _SplashView({required this.controller});

  @override
  State<_SplashView> createState() => _SplashViewState();
}

class _SplashViewState extends State<_SplashView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 0.7, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  String _resolveStatus(String key) {
    if (key.isEmpty) return '';
    try {
      return key.tr;
    } catch (_) {
      return key;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1A1A2E),
      body: Stack(
        children: [
          if (Platform.isWindows)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 32,
              child: GestureDetector(
                onPanStart: (_) => windowManager.startDragging(),
                behavior: HitTestBehavior.translucent,
                child: const SizedBox.expand(),
              ),
            ),
          Center(
            child: Obx(() {
              final failed = widget.controller.bootFailed.value;
              final statusKey = widget.controller.statusMessage.value;
              final error = widget.controller.bootError.value;
              return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FadeTransition(
                  opacity: failed
                      ? const AlwaysStoppedAnimation<double>(1)
                      : _pulseAnimation,
                  child: Image.asset(
                    'assets/images/logo_red.png',
                    width: 96,
                    height: 96,
                    errorBuilder: (_, __, ___) => const Icon(
                      Icons.memory,
                      size: 96,
                      color: Colors.white70,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                const Text(
                  'AgentOS Desktop',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                    letterSpacing: 1.2,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 48),
                if (!failed)
                  SizedBox(
                    width: 240,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: const LinearProgressIndicator(
                        minHeight: 3,
                        backgroundColor: Color(0xFF2A2A4A),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          Color(0xFF007AFF),
                        ),
                      ),
                    ),
                  )
                else
                  const SizedBox(
                    width: 240,
                    child: Divider(color: Color(0xFF3A3A5A), height: 3),
                  ),
                const SizedBox(height: 16),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: SizedBox(
                    width: 420,
                    child: Text(
                      _resolveStatus(statusKey),
                      key: ValueKey(statusKey),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFFBBBBD0),
                        fontWeight: FontWeight.w400,
                        height: 1.5,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ),
                if (failed && error.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: 420,
                    child: Text(
                      error,
                      textAlign: TextAlign.center,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF8888AA),
                        height: 1.4,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ],
              ],
            );
            }),
          ),
        ],
      ),
    );
  }
}

/// Main UI shell (initialization logic extracted from the original AgentOSApp.build)
class _MainShell extends StatelessWidget {
  const _MainShell();

  @override
  Widget build(BuildContext context) {
    final systemController = Get.put(SystemController());
    systemController.registerApps(AppRegistry.getAllApps());
    systemController.registerApps(BundledAppService.instance.bundledApps);
    systemController.registerApps(InstalledAppService.instance.installedApps);

    TrayService.instance.onOpenModelManager = (String modelId) async {
      await windowManager.show();
      await windowManager.focus();
      final screenSize = await windowManager.getSize();
      await systemController.launchApp('model_manager', screenSize);
      Future.delayed(const Duration(milliseconds: 300), () {
        try {
          final modelController = Get.find<ModelManagerController>();
          modelController.navigateToModel(modelId);
        } catch (_) {}
      });
    };

    return const DesktopShell();
  }
}
