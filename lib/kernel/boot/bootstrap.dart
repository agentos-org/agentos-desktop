import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:get/get.dart';
// hide RuntimeTrString: avoid conflicting with the `.tr` extension of GetX
import 'package:agentos_runtime/agentos_runtime.dart'
    as runtime
    hide RuntimeTrString;

import '../../shared/logging/app_logger.dart';
import '../../services/system/installed_app_service.dart';
import '../../services/system/bundled_app_service.dart';
import '../../services/apps_catalog/catalog_install_recovery.dart';
import '../../services/system/pet_service.dart';
import '../../services/system/tray_service.dart';
import '../../services/system/deep_link_service.dart';
import '../../services/notification/native_notification_center.dart';
import '../../services/system/env_config_service.dart';
import '../../services/update/app_update_service.dart';
import '../../services/opentool/opentool_builtin_sync.dart';
import '../../services/opentool/app_open_tool_manager.dart';
import '../../apps/model_manager/model_manager_app.dart';
import '../../services/system/harness_runtime_paths.dart';
import 'flutter_runtime_host.dart';

/// AgentOS system bootstrap
///
/// Responsible for the system initialization sequence, starting each component in dependency order.
/// The core service orchestration (migration/process cleanup/Gateway/managed services) has moved down to agentos_runtime,
/// and this class handles the desktop-specific parts (deep links/tray/third-party apps/UI controllers).
class Bootstrap {
  static final Logger _logger = AppLogger.bootstrap;
  static bool _shutdownInProgress = false;
  static final List<StreamSubscription> _signalSubscriptions = [];
  static StreamSubscription<runtime.GatewayServerStatus>? _gatewayLifecycle;

  /// runtime instance (available after initialize)
  static runtime.AgentOSRuntime? _runtime;

  /// Shared runtime instance
  static runtime.AgentOSRuntime? get agentosRuntime => _runtime;

  /// Initialize the system
  ///
  /// Timing of the call: called by BootController after runApp.
  /// Window initialization was already completed early in main() to avoid a black screen.
  static Future<void> initialize() async {
    if (_runtime != null) {
      try {
        await _gatewayLifecycle?.cancel();
        _gatewayLifecycle = null;
        _runtime!.serviceLocator.appOpenToolProvider = null;
        AppOpenToolManager.instance.replaceAppKitService(
          null,
          closePreviousSubscriptions: true,
        );
        await AppOpenToolManager.instance.dispose();
        await _runtime!.stop();
      } catch (_) {}
      _runtime = null;
    }

    // 0. inject the runtime i18n bridge (the runtime's internal 'key'.tr goes through GetX translations)
    runtime.RuntimeI18n.translator = (key, [params]) =>
        params == null ? key.tr : key.trParams(params);

    // 1. resolve the data directory and create/start the runtime
    //    (root-switch migration -> process cleanup -> Gateway/Kernel initialization -> daemon services)
    final legacySupportDir = await getApplicationSupportDirectory();
    final dataDir = runtime.SupportLayout.canonicalDataDirFromLegacy(
      legacySupportDir.path,
    );
    _logger.info('Data directory: $dataDir (legacy: ${legacySupportDir.path})');

    // The host token must be prepared before the OpenTool daemon starts. If the old data root still has valid data,
    // the token is written into the old root first, and then the runtime migrates it to the new root together with the rest of the data,
    // to avoid creating the opentool directory under the new root early and blocking the whole-tree migration.
    final canonicalDataExists = await runtime.SupportLayout.hasMeaningfulData(
      dataDir,
    );
    final legacyDataExists = await runtime.SupportLayout.hasMeaningfulData(
      legacySupportDir.path,
    );
    final tokenDataDir = !canonicalDataExists && legacyDataExists
        ? legacySupportDir.path
        : dataDir;
    final hostToken = await OpenToolBuiltinSync.ensureHostTokenFile(
      tokenDataDir,
    );
    runtime.OpentoolDaemonService.hostTokenFilePath = p.join(
      dataDir,
      p.relative(hostToken.path, from: tokenDataDir),
    );

    final rt = await runtime.AgentOSRuntime.create(
      host: FlutterRuntimeHost(dataDir: dataDir),
      config: runtime.RuntimeConfig(
        gatewayPort: runtime.ApiConfig.defaultPort,
        startHarness: Platform.isMacOS || Platform.isWindows,
        harnessNodeBin: await HarnessRuntimePaths.findNodeBinary(),
        // Desktop model auto-run is handled by ModelManagerController (keeping the original behavior)
        autoRunModels: false,
        legacyDataDirs: [legacySupportDir.path],
      ),
      appCatalog: const DesktopAppCatalog(),
    );
    _runtime = rt;

    final runtimeStarted = await rt.start();
    if (!runtimeStarted) {
      final failure = rt.gateway.lastStartFailure;
      if (failure?.kind == runtime.GatewayStartFailureKind.coreInitError) {
        await _showCoreInitErrorDialog(failure?.error);
      } else {
        await _showPortOccupiedDialog(runtime.ApiConfig.defaultPort);
      }
      throw StateError('AgentOSRuntime failed to start: ${rt.gateway.lastStartFailure}');
    }

    // 2. load the server configuration (read after the migration completes, making sure it lands in the new data root)
    await EnvConfigService.instance.initialize();

    // 3. initialize deep links (agentos://)
    await DeepLinkService.instance.initialize();

    // 4. initialize the system tray
    await TrayService.instance.init();

    // 5. initialize the installed app service
    await InstalledAppService.instance.initialize();

    // App-owned OpenTool backends are external Desktop processes. Attach the
    // optional bridge without changing the daemon's own tool lifecycle.
    final appTools = AppOpenToolManager.instance;
    appTools.initialize(appKitService: rt.gateway.appKitService);
    _gatewayLifecycle = rt.gateway.statusStream.listen((status) {
      if (!identical(_runtime, rt)) return;
      switch (status.state) {
        case runtime.GatewayServerState.stopped:
        case runtime.GatewayServerState.error:
          appTools.replaceAppKitService(null, closePreviousSubscriptions: true);
        case runtime.GatewayServerState.running:
          appTools.replaceAppKitService(
            rt.gateway.appKitService,
            closePreviousSubscriptions: true,
          );
        case runtime.GatewayServerState.starting:
          break;
      }
    });
    rt.serviceLocator.appOpenToolProvider = appTools;
    // 6. initialize the built-in third-party app service (copy bundled apps, the most time-consuming)
    await BundledAppService.instance.initialize();

    await CatalogInstallRecovery.runAfterAppServicesReady(dataDir);

    await TrayService.instance.refreshMenu();

    // The desktop pet is shown by default and afterwards follows the user's last show / hide choice
    await PetService.instance.restore();

    // 6.1 initialize native system notifications (NotifyKit -> macOS / Windows notification center)
    //     Placed after the app service: a notification click needs to map the AppKit bundleId back to the desktop app.
    await NativeNotificationCenter.instance.initialize(notifyKit: rt.notifyKit);

    // 7. register signal handlers (used to catch signals such as Ctrl+C)
    _registerSignalHandlers();

    // 8. initialize the global ModelManagerController (making sure model state is globally available)
    final modelController = Get.put(ModelManagerController(), permanent: true);
    await modelController.waitForInitialization();

    // 9. run model auto-run (after all services have been initialized)
    ModelManagerController.performAutoRunOnStartup();
  }

  /// Pop up a confirmation dialog when the port is occupied
  static Future<void> _showPortOccupiedDialog(int port) async {
    await Get.dialog(
      AlertDialog(
        title: Text('portOccupiedTitle'.tr),
        content: Text('portOccupiedMessage'.trParams({'port': '$port'})),
        actions: [
          TextButton(onPressed: () => Get.back(), child: Text('confirm'.tr)),
        ],
      ),
      barrierDismissible: false,
    );
  }

  /// Pop up a dialog when core service initialization fails (distinct from port occupation)
  static Future<void> _showCoreInitErrorDialog(Object? error) async {
    await Get.dialog(
      AlertDialog(
        title: Text('coreInitFailedTitle'.tr),
        content: Text(
          'coreInitFailedMessage'.trParams({'error': '${error ?? ''}'}),
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: Text('confirm'.tr)),
        ],
      ),
      barrierDismissible: false,
    );
  }

  /// Register signal handlers
  ///
  /// Catch the SIGINT (Ctrl+C) and SIGTERM signals, and perform cleanup before exiting
  static void _registerSignalHandlers() {
    // Windows does not support Unix signals, skip
    if (Platform.isWindows) return;

    try {
      // Listen for SIGINT (Ctrl+C)
      final sigintSub = ProcessSignal.sigint.watch().listen((_) async {
        _logger.info('Received SIGINT, shutting down...');
        await shutdown();
        exit(0);
      });
      _signalSubscriptions.add(sigintSub);

      // Listen for SIGTERM
      final sigtermSub = ProcessSignal.sigterm.watch().listen((_) async {
        _logger.info('Received SIGTERM, shutting down...');
        await shutdown();
        exit(0);
      });
      _signalSubscriptions.add(sigtermSub);
    } catch (e) {
      _logger.warning('Failed to register signal handlers: $e');
      // A failure to register signal handlers must not prevent the app from starting
    }
  }

  /// Shut down the system
  ///
  /// Timing of the call: when the app exits
  static Future<void> shutdown() async {
    // Prevent repeated calls
    if (_shutdownInProgress) return;
    _shutdownInProgress = true;

    try {
      // Cancel the signal subscriptions
      for (final sub in _signalSubscriptions) {
        await sub.cancel();
      }
      _signalSubscriptions.clear();
      await _gatewayLifecycle?.cancel();
      _gatewayLifecycle = null;

      // Shut down in reverse order
      BundledAppService.instance.dispose();
      InstalledAppService.instance.dispose();
      // The desktop pet only lives together with Desktop: end it before the tray goes away
      await PetService.instance.shutdown();
      await TrayService.instance.dispose();

      _runtime?.serviceLocator.appOpenToolProvider = null;
      AppOpenToolManager.instance.replaceAppKitService(
        null,
        closePreviousSubscriptions: true,
      );
      await AppOpenToolManager.instance.dispose();

      // Shut down the runtime (daemon services + LLM/Whisper services + storage)
      await _runtime?.stop();

      // All child processes have stopped: if "Auto update" is on and the installer package is ready, finish the replacement after exit
      await AppUpdateService.instance.installStagedOnExit();
    } catch (e) {
      _logger.severe('Error while shutting down the system: $e');
    } finally {
      _shutdownInProgress = false;
    }
  }
}
