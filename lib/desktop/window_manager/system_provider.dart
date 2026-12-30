import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:get/get.dart';
import 'package:logging/logging.dart';
import '../../apps/_framework/app_info.dart';
import '../../services/registry/app_registry.dart';
import 'package:agentos_runtime/agentos_runtime.dart'
    hide RuntimeTrString, AppLogger;
import '../../shared/logging/app_logger.dart';
import 'models/window_layout.dart';
import 'models/window_state.dart';
import '../../services/system/installed_app_service.dart';
import '../../services/system/bundled_app_service.dart';
import '../../services/system/process_monitor_service.dart';
import '../../services/system/notification_service.dart';

/// System state manager
/// Manages all running windows, the app registry and global state
class SystemController extends GetxController {
  static final Logger _logger = AppLogger.systemProvider;
  
  // List of registered apps
  final RxList<AppInfo> _registeredApps = <AppInfo>[].obs;
  
  // List of running windows
  final RxList<WindowState> _windows = <WindowState>[].obs;
  
  // List of running external apps (used for Dock display)
  final RxList<AppInfo> _runningExternalApps = <AppInfo>[].obs;
  
  // Current highest z-index
  int _topZIndex = 0;
  
  // Current focused window ID
  final Rxn<String> _focusedWindowId = Rxn<String>();

  // Dock visibility state (now always shown, the variable is kept for compatibility)
  final RxBool _isDockVisible = true.obs;

  // Launchpad visibility state
  final RxBool _isLaunchpadVisible = false.obs;

  // Show-desktop mode state
  final RxBool _isDesktopMode = false.obs;
  
  // List of IDs of windows minimized before showing the desktop (used for restoring)
  List<String> _desktopModeWindows = [];
  
  // Dock edit mode state
  final RxBool _isDockEditMode = false.obs;
  
  // Custom order of system apps in the dock (list of app IDs)
  final RxList<String> _systemAppOrder = <String>[].obs;
  
  // Custom order of third-party apps in the dock (list of app IDs)
  final RxList<String> _externalAppOrder = <String>[].obs;
  
  // Set of app IDs hidden from the dock (persisted)
  final RxList<String> _hiddenDockApps = <String>[].obs;
  
  // Set of app IDs temporarily shown in the dock (hidden apps opened from the Launcher, not persisted)
  final RxList<String> _temporaryDockApps = <String>[].obs;

  @override
  void onInit() {
    super.onInit();
    // Load the system app order configuration
    _loadSystemAppOrder();
    // Start external app process monitoring
    _startExternalAppMonitoring();
  }

  @override
  void onClose() {
    // Stop process monitoring
    ProcessMonitorService.instance.stopMonitoring();
    super.onClose();
  }

  /// Start external app process monitoring
  void _startExternalAppMonitoring() {
    ProcessMonitorService.instance.startMonitoring(_checkExternalApps);
  }

  /// Check the process state of external apps
  Future<void> _checkExternalApps() async {
    final appsToRemove = <String>[];
    
    for (final app in _runningExternalApps) {
      if (app.externalPath != null) {
        final isRunning = await ProcessMonitorService.instance
            .checkProcessRunning(app.externalPath!);
        if (!isRunning) {
          appsToRemove.add(app.id);
          _logger.info('External app closed: ${app.name}');
        }
      }
    }
    
    // Remove apps that have closed
    if (appsToRemove.isNotEmpty) {
      for (final appId in appsToRemove) {
        _runningExternalApps.removeWhere((app) => app.id == appId);
        _checkAndRemoveTemporary(appId);
      }
    }
  }

  /// Add a running external app
  void addRunningExternalApp(AppInfo app) {
    if (!_runningExternalApps.any((a) => a.id == app.id)) {
      _runningExternalApps.add(app);
      _logger.info('Add external app to Dock: ${app.name}');
    }
  }

  /// Remove a running external app
  void removeRunningExternalApp(String appId) {
    _runningExternalApps.removeWhere((app) => app.id == appId);
    _logger.info('Remove external app from Dock: $appId');
  }

  /// Terminate an external app
  /// Terminate the process and remove it from the running list
  Future<bool> terminateExternalApp(String appId) async {
    final app = _runningExternalApps.firstWhereOrNull((a) => a.id == appId);
    if (app == null || app.externalPath == null) {
      _logger.warning('External app not found or path is empty: $appId');
      return false;
    }
    
    final success = await ProcessMonitorService.instance.terminateProcess(app.externalPath!);
    if (success) {
      removeRunningExternalApp(appId);
      // Check whether temporary apps need to be removed from the dock
      _checkAndRemoveTemporary(appId);
    }
    return success;
  }

  AppInfo? _appInfoForExternalLifecycle(String appId) {
    final registered = _registeredApps.firstWhereOrNull((a) => a.id == appId);
    if (registered != null) return registered;
    for (final a in InstalledAppService.instance.installedApps) {
      if (a.id == appId) return a;
    }
    for (final a in BundledAppService.instance.bundledApps) {
      if (a.id == appId) return a;
    }
    return null;
  }

  /// Before committing a catalog overwrite: stop the external app process.
  ///
  /// Returns false if processes still hold the install directory; callers should abort directory swap.
  Future<bool> stopExternalAppForCatalogOverwrite(
    String appId, {
    String? installRootPath,
  }) async {
    if (isExternalAppRunning(appId)) {
      await terminateExternalApp(appId);
    }

    final app = _appInfoForExternalLifecycle(appId);
    final exPath = app?.externalPath?.trim();
    if (exPath == null || exPath.isEmpty) {
      removeRunningExternalApp(appId);
      _checkAndRemoveTemporary(appId);
      return true;
    }

    if (app!.isNativeInstallerCatalogDelivery) {
      await ProcessMonitorService.instance.stopNativeInstallerDelivery(exPath);
      removeRunningExternalApp(appId);
      _checkAndRemoveTemporary(appId);
      return true;
    }

    final root = (installRootPath?.trim().isNotEmpty == true)
        ? installRootPath!.trim()
        : _catalogLayoutRootFromExternalPath(exPath);
    final stopped = await ProcessMonitorService.instance
        .ensureStoppedForCatalogOverwrite(
      exPath,
      installRootPath: root,
    );

    removeRunningExternalApp(appId);
    _checkAndRemoveTemporary(appId);
    if (!stopped) {
      _logger.warning(
        'Failed to terminate the app process before overwrite install: $appId (exe=$exPath root=$root)',
      );
    }
    return stopped;
  }

  /// `.../{id}/<platform>/Foo.app` → `.../{id}` (layout root containing `app.json`).
  String? _catalogLayoutRootFromExternalPath(String externalPath) {
    try {
      var current = FileSystemEntity.typeSync(externalPath) ==
              FileSystemEntityType.directory
          ? Directory(externalPath)
          : File(externalPath).parent;
      for (var i = 0; i < 8; i++) {
        if (File(p.join(current.path, 'app.json')).existsSync()) {
          return current.path;
        }
        final parent = current.parent;
        if (parent.path == current.path) break;
        current = parent;
      }
    } catch (_) {}
    return null;
  }

  /// Get the list of running external apps
  List<AppInfo> get runningExternalApps => _runningExternalApps.toList();
  
  /// Get the sorted list of installed external apps (including built-in apps, filtering out the hidden and non-temporary ones)
  List<AppInfo> get orderedExternalApps {
    // Merge built-in apps and user-installed apps
    final bundledApps = BundledAppService.instance.bundledApps;
    final installedApps = InstalledAppService.instance.installedApps;
    final allExternalApps = [...bundledApps, ...installedApps];
    
    // If there is no custom order, use the default order
    List<AppInfo> orderedApps;
    if (_externalAppOrder.isEmpty) {
      orderedApps = List.from(allExternalApps);
    } else {
      orderedApps = <AppInfo>[];
      final appMap = {for (var app in allExternalApps) app.id: app};
      
      for (final appId in _externalAppOrder) {
        if (appMap.containsKey(appId)) {
          orderedApps.add(appMap[appId]!);
          appMap.remove(appId);
        }
      }
      orderedApps.addAll(appMap.values);
    }
    
    // Filter out apps that are hidden and not in the temporary list
    return orderedApps.where((app) {
      if (_hiddenDockApps.contains(app.id)) {
        return _temporaryDockApps.contains(app.id);
      }
      return true;
    }).toList();
  }
  
  /// Check whether an external app is running
  bool isExternalAppRunning(String appId) {
    return _runningExternalApps.any((app) => app.id == appId);
  }

  /// Notify that the external app list was updated, and refresh the Dock
  void notifyExternalAppsChanged() {
    update();
  }

  /// Get the list of registered apps
  List<AppInfo> get registeredApps => _registeredApps.toList();

  /// Get the list of running windows (sorted by z-index)
  List<WindowState> get windows {
    final sorted = List<WindowState>.from(_windows);
    sorted.sort((a, b) => a.zIndex.compareTo(b.zIndex));
    return sorted;
  }

  /// Get the list of non-minimized windows
  List<WindowState> get visibleWindows {
    return windows.where((w) => !w.isMinimized).toList();
  }

  /// Get the current focused window ID
  String? get focusedWindowId => _focusedWindowId.value;

  /// Get the Dock visibility state (now always true)
  bool get isDockVisible => _isDockVisible.value;

  /// Get the launchpad visibility state
  bool get isLaunchpadVisible => _isLaunchpadVisible.value;

  /// Get the show-desktop mode state
  bool get isDesktopMode => _isDesktopMode.value;
  
  /// Get the dock edit mode state
  bool get isDockEditMode => _isDockEditMode.value;
  
  /// Get the sorted list of system apps (filtering out the hidden and non-temporary ones)
  List<AppInfo> get orderedSystemApps {
    final systemApps = AppRegistry.getSystemApps();
    
    // If there is no custom order, use the default order
    List<AppInfo> orderedApps;
    if (_systemAppOrder.isEmpty) {
      orderedApps = List.from(systemApps);
    } else {
      orderedApps = <AppInfo>[];
      final appMap = {for (var app in systemApps) app.id: app};
      
      for (final appId in _systemAppOrder) {
        if (appMap.containsKey(appId)) {
          orderedApps.add(appMap[appId]!);
          appMap.remove(appId);
        }
      }
      orderedApps.addAll(appMap.values);
    }
    
    // Filter out apps that are hidden and not in the temporary list
    return orderedApps.where((app) {
      if (_hiddenDockApps.contains(app.id)) {
        return _temporaryDockApps.contains(app.id);
      }
      return true;
    }).toList();
  }
  
  /// Get the system app order list
  List<String> get systemAppOrder => _systemAppOrder.toList();

  /// Register an app
  void registerApp(AppInfo app) {
    final i = _registeredApps.indexWhere((a) => a.id == app.id);
    if (i >= 0) {
      _registeredApps[i] = app;
    } else {
      _registeredApps.add(app);
    }
    update(); // Notify the UI to refresh
  }

  /// Register apps in batch
  void registerApps(List<AppInfo> apps) {
    bool added = false;
    for (final app in apps) {
      if (!_registeredApps.any((a) => a.id == app.id)) {
        _registeredApps.add(app);
        added = true;
      }
    }
    if (added) {
      update(); // Notify the UI to refresh
    }
  }
  
  /// Unregister an app
  void unregisterApp(String appId) {
    _registeredApps.removeWhere((a) => a.id == appId);
    // Close all windows of the app
    final windowsToClose = _windows.where((w) => w.appId == appId).toList();
    for (final window in windowsToClose) {
      closeWindow(window.id);
    }
    update();
  }

  /// Launch an app (create a new window or activate an existing one)
  Future<void> launchApp(String appId, Size screenSize) async {
    final app = _registeredApps.firstWhere(
      (a) => a.id == appId,
      orElse: () => throw Exception('App not found: $appId'),
    );
    
    // If the app is hidden, add it to the temporary display list
    if (_hiddenDockApps.contains(appId) && !_temporaryDockApps.contains(appId)) {
      _temporaryDockApps.add(appId);
      update();
      _logger.info('Hidden app temporarily shown in the Dock: ${app.name}');
    }

    // If it is an external app, launch the external process directly and add it to the running list
    if (app.isExternal && app.externalPath != null) {
      if (app.isNativeInstallerCatalogDelivery) {
        final ok = await InstalledAppService.instance.launchExternalApp(app.externalPath!);
        if (!ok) {
          _logger.warning('Failed to open installer: ${app.name} (${app.externalPath})');
          NotificationService.instance.error('startFailed'.tr, app.localizedName);
        } else {
          addRunningExternalApp(app);
        }
        return;
      }
      if (Platform.isMacOS || Platform.isWindows) {
        final alreadyRunning = await ProcessMonitorService.instance
            .checkProcessRunning(app.externalPath!);
        if (alreadyRunning) {
          _logger.info('App is already running: ${app.name}, opening panel');
          addRunningExternalApp(app);
          if (Platform.isMacOS) {
            await Process.run('open', [app.externalPath!]);
            return;
          }
          if (app.id == 'harness') {
            // Hidden tray windows may have no MainWindowHandle. Harness's
            // single-instance handler restores the existing window on launch.
            await Process.start(
              app.externalPath!,
              [],
              mode: ProcessStartMode.detached,
            );
            return;
          }
          final activated = await ProcessMonitorService.instance
              .activateWindowByPath(app.externalPath!);
          if (activated) return;
          // The process is still alive but has no main window that can be activated (hidden/tray, or a process left over from before an upgrade restart).
          // It must not return silently here, otherwise clicking the Dock icon would do nothing;
          // continue into the real launch flow below, and let the app's own single-instance logic decide whether to reuse or open a new one.
          _logger.warning('App process exists but has no window to activate, relaunching: ${app.name}');
        }
      }

      bool success;
      final exPath = app.externalPath!;
      // Choose the launch implementation by the on-disk root directory, decoupled from the semantics of AppInfo.isBuiltIn / isCatalogBundled
      if (InstalledAppService.instance.isPathUnderInstalledAppsRoot(exPath)) {
        _logger.info('Launching installed_apps app: ${app.name} ($exPath)');
        success = await InstalledAppService.instance.launchExternalApp(exPath);
      } else if (BundledAppService.instance.shouldLaunchViaBundledLauncher(exPath)) {
        _logger.info('Launching built-in/preset app: ${app.name} ($exPath)');
        success = await BundledAppService.instance.launchBundledApp(exPath);
      } else {
        _logger.info('Launching external-path app: ${app.name} ($exPath)');
        success = await InstalledAppService.instance.launchExternalApp(exPath);
      }
      
      if (success) {
        // Add to the list of running external apps so it is shown in the Dock
        addRunningExternalApp(app);
        _logger.info('App launched successfully: ${app.name}');
      } else {
        _logger.warning('App launch failed: ${app.name} ($exPath)');
        // A failure must not only be logged: give the user visible feedback, to avoid "clicked but nothing happens"
        NotificationService.instance.error('startFailed'.tr, app.localizedName);
      }
      return;
    }

    // Check whether the app already has a window
    final existingWindows = getAppWindows(appId);
    if (existingWindows.isNotEmpty) {
      // There is already a window, activate the last one
      final lastWindow = existingWindows.last;
      if (lastWindow.isMinimized) {
        // If it is minimized, restore it first
        restoreWindow(lastWindow.id);
      } else {
        // Otherwise bring it to the front directly
        bringToFront(lastWindow.id);
      }
      return;
    }

    // Compute the initial window position (centered)
    final windowSize = app.defaultSize;
    final position = Offset(
      (screenSize.width - windowSize.width) / 2,
      (screenSize.height - windowSize.height) / 2,
    );

    final windowId = '${appId}_${DateTime.now().millisecondsSinceEpoch}';
    _topZIndex++;

    final window = WindowState(
      id: windowId,
      appId: appId,
      title: app.localizedName,
      position: position,
      size: windowSize,
      minSize: app.minSize,
      zIndex: _topZIndex,
    );

    _windows.add(window);
    _focusedWindowId.value = windowId;
  }

  /// Close a window
  void closeWindow(String windowId) {
    final window = _windows.firstWhereOrNull((w) => w.id == windowId);
    final appId = window?.appId;
    
    _windows.removeWhere((w) => w.id == windowId);
    if (_focusedWindowId.value == windowId) {
      _focusedWindowId.value = _windows.isNotEmpty ? _windows.last.id : null;
    }
    
    // Check whether temporary apps need to be removed from the dock
    if (appId != null) {
      _checkAndRemoveTemporary(appId);
    }
  }

  /// Minimize a window
  void minimizeWindow(String windowId) {
    final index = _windows.indexWhere((w) => w.id == windowId);
    if (index != -1) {
      _windows[index].isMinimized = true;
      _windows.refresh();
      if (_focusedWindowId.value == windowId) {
        // Find the next focusable window
        final visibleWindows = _windows.where((w) => !w.isMinimized).toList();
        _focusedWindowId.value = visibleWindows.isNotEmpty ? visibleWindows.last.id : null;
      }
    }
  }

  /// Restore a window
  void restoreWindow(String windowId) {
    final index = _windows.indexWhere((w) => w.id == windowId);
    if (index != -1) {
      _windows[index].isMinimized = false;
      _windows.refresh();
      bringToFront(windowId);
    }
  }

  // Dock layout constants
  static const double dockLeft = 12;
  /// Top of the Dock and of maximized windows; it equals the height of the top menu bar.
  static const double dockTop = 32;
  static const double dockWidth = 80;
  static const double dockWindowGap = 12; // Right margin between the window and the Dock

  /// Maximize/restore a window
  void toggleMaximize(String windowId, Size screenSize) {
    final index = _windows.indexWhere((w) => w.id == windowId);
    if (index == -1) return;
    
    final window = _windows[index];
    
    if (window.isMaximized) {
      // Restore a window
      if (window.preMaximizePosition != null && window.preMaximizeSize != null) {
        window.position = window.preMaximizePosition!;
        window.size = window.preMaximizeSize!;
      }
      window.isMaximized = false;
    } else {
      // Maximize a window
      window.savePreMaximizeState();
      // The left side is 2 from the Dock's right margin, and the top is aligned with the Dock's top
      final maxLeft = dockLeft + dockWidth + dockWindowGap;
      final maxTop = dockTop;
      window.position = Offset(maxLeft, maxTop);
      window.size = Size(
        screenSize.width - maxLeft,
        screenSize.height - maxTop,
      );
      window.isMaximized = true;
    }
    _windows.refresh();
    bringToFront(windowId);
  }

  /// Stretch the app's window to the tallest height the desktop allows.
  ///
  /// The window starts right below the top menu bar ([dockTop]) and leaves the same distance free
  /// at the bottom; width and horizontal position are not touched. A maximized window already
  /// uses the full height and is left alone. Returns whether a window was resized.
  bool fitAppWindowVertically(String appId, double screenHeight) {
    final candidates = getAppWindows(appId).where((w) => !w.isMaximized);
    if (candidates.isEmpty) return false;

    final window = candidates.last;
    final frame = fitWindowVertically(
      position: window.position,
      size: window.size,
      minSize: window.minSize,
      screenHeight: screenHeight,
      topInset: dockTop,
      bottomInset: dockTop,
    );
    window.position = frame.position;
    window.size = frame.size;
    _windows.refresh();
    return true;
  }

  /// Bring a window to the front
  void bringToFront(String windowId) {
    final index = _windows.indexWhere((w) => w.id == windowId);
    if (index != -1) {
      _topZIndex++;
      _windows[index].zIndex = _topZIndex;
      _focusedWindowId.value = windowId;
      _windows.refresh();
    }
  }

  /// Update the window position
  void updateWindowPosition(String windowId, Offset position) {
    final index = _windows.indexWhere((w) => w.id == windowId);
    if (index != -1) {
      _windows[index].position = position;
      _windows[index].isMaximized = false;
      _windows.refresh();
    }
  }

  /// Update the window size
  void updateWindowSize(String windowId, Size size) {
    final index = _windows.indexWhere((w) => w.id == windowId);
    if (index != -1) {
      final window = _windows[index];
      // Make sure it is not smaller than the minimum size
      window.size = Size(
        size.width.clamp(window.minSize.width, double.infinity),
        size.height.clamp(window.minSize.height, double.infinity),
      );
      window.isMaximized = false;
      _windows.refresh();
    }
  }

  /// Update the window position and size at the same time
  void updateWindowPositionAndSize(String windowId, Offset position, Size size) {
    final index = _windows.indexWhere((w) => w.id == windowId);
    if (index != -1) {
      final window = _windows[index];
      window.position = position;
      window.size = Size(
        size.width.clamp(window.minSize.width, double.infinity),
        size.height.clamp(window.minSize.height, double.infinity),
      );
      window.isMaximized = false;
      _windows.refresh();
    }
  }

  /// Get app information by app ID
  AppInfo? getAppInfo(String appId) {
    try {
      return _registeredApps.firstWhere((a) => a.id == appId);
    } catch (_) {
      return null;
    }
  }

  /// Get the given window
  WindowState? getWindow(String windowId) {
    try {
      return _windows.firstWhere((w) => w.id == windowId);
    } catch (_) {
      return null;
    }
  }

  /// Check whether the app has running windows
  bool hasRunningWindow(String appId) {
    return _windows.any((w) => w.appId == appId);
  }

  /// Get all running windows of the app
  List<WindowState> getAppWindows(String appId) {
    return _windows.where((w) => w.appId == appId).toList();
  }

  /// Close all windows of the app
  void closeAppWindows(String appId) {
    final windowsToClose = getAppWindows(appId);
    for (final window in windowsToClose) {
      _windows.removeWhere((w) => w.id == window.id);
      if (_focusedWindowId.value == window.id) {
        _focusedWindowId.value = _windows.isNotEmpty ? _windows.last.id : null;
      }
    }
    // Check the temporary app state uniformly
    _checkAndRemoveTemporary(appId);
  }

  /// Hide (minimize) all windows of the app
  void hideAppWindows(String appId) {
    final windowsToHide = getAppWindows(appId);
    for (final window in windowsToHide) {
      if (!window.isMinimized) {
        minimizeWindow(window.id);
      }
    }
  }

  /// Maximize the focused window of the app
  void maximizeAppFocusedWindow(String appId, Size screenSize) {
    final windows = getAppWindows(appId);
    if (windows.isEmpty) return;
    
    // Find the focused window or the last window
    final focusedWindow = _focusedWindowId.value != null
        ? windows.firstWhereOrNull((w) => w.id == _focusedWindowId.value)
        : null;
    final targetWindow = focusedWindow ?? windows.last;
    
    // If the window is minimized, restore it first
    if (targetWindow.isMinimized) {
      restoreWindow(targetWindow.id);
    }
    
    toggleMaximize(targetWindow.id, screenSize);
  }

  /// Check whether all windows of the app are minimized
  bool isAppAllWindowsMinimized(String appId) {
    final windows = getAppWindows(appId);
    if (windows.isEmpty) return false;
    return windows.every((w) => w.isMinimized);
  }

  /// Check whether the focused window of the app is in full-screen state
  bool isAppWindowMaximized(String appId) {
    final windows = getAppWindows(appId);
    if (windows.isEmpty) return false;
    
    // Find the focused window or the last window
    final focusedWindow = _focusedWindowId.value != null
        ? windows.firstWhereOrNull((w) => w.id == _focusedWindowId.value)
        : null;
    final targetWindow = focusedWindow ?? windows.last;
    
    return targetWindow.isMaximized;
  }

  /// Get the list of apps that have running windows (sorted by the order the windows were first opened, deduplicated)
  /// Includes internal window apps and externally running apps
  List<AppInfo> get runningApps {
    // Access .value or .length explicitly so that Obx can track changes
    final windowsList = _windows.toList();
    final externalApps = _runningExternalApps.toList();
    
    // Get unique appIds in the order of the windows in the list (keeping the open order)
    final seenAppIds = <String>{};
    final result = <AppInfo>[];
    
    // Add internal window apps first
    for (final window in windowsList) {
      if (!seenAppIds.contains(window.appId)) {
        seenAppIds.add(window.appId);
        final app = _registeredApps.firstWhereOrNull((app) => app.id == window.appId);
        if (app != null) {
          result.add(app);
        }
      }
    }
    
    // Then add externally running apps
    for (final app in externalApps) {
      if (!seenAppIds.contains(app.id)) {
        seenAppIds.add(app.id);
        result.add(app);
      }
    }
    
    return result;
  }

  /// Toggle the launchpad display state
  void toggleLaunchpad() {
    _isLaunchpadVisible.value = !_isLaunchpadVisible.value;
  }

  /// Close the launchpad
  void closeLaunchpad() {
    _isLaunchpadVisible.value = false;
  }

  /// Toggle show-desktop mode
  void toggleDesktopMode() {
    if (_isDesktopMode.value) {
      // Restore the previously minimized windows
      for (final windowId in _desktopModeWindows) {
        restoreWindow(windowId);
      }
      _desktopModeWindows.clear();
      _isDesktopMode.value = false;
    } else {
      // Record the currently non-minimized windows, then minimize them all
      _desktopModeWindows = _windows
          .where((w) => !w.isMinimized)
          .map((w) => w.id)
          .toList();
      for (final windowId in _desktopModeWindows) {
        minimizeWindow(windowId);
      }
      _isDesktopMode.value = true;
    }
  }
  
  // ==================== Dock hide/keep related ====================
  
  /// Hide an app from the dock
  void hideAppFromDock(String appId) {
    if (!_hiddenDockApps.contains(appId)) {
      _hiddenDockApps.add(appId);
      
      // Move the app to the end of the sorted list, ensuring it ranks last when it is shown again next time
      _moveToEndOfOrder(appId);
      
      // If the app is currently open, add it to the temporary list so it temporarily stays in the Dock
      final hasWindow = _windows.any((w) => w.appId == appId);
      final isExternalRunning = _runningExternalApps.any((a) => a.id == appId);
      if (hasWindow || isExternalRunning) {
        if (!_temporaryDockApps.contains(appId)) {
          _temporaryDockApps.add(appId);
        }
      } else {
        _temporaryDockApps.remove(appId);
      }
      
      _saveDockConfig();
      update();
      _logger.info('Hiding app from the Dock: $appId');
    }
  }
  
  /// Move the app to the end of the sorted list it belongs to
  void _moveToEndOfOrder(String appId) {
    // Determine whether it is a system app or an external app
    final isSystemApp = AppRegistry.getSystemApps().any((app) => app.id == appId);
    
    if (isSystemApp) {
      // Make sure the sorted list is initialized
      if (_systemAppOrder.isEmpty) {
        _systemAppOrder.addAll(AppRegistry.getSystemApps().map((app) => app.id));
      }
      if (_systemAppOrder.contains(appId)) {
        _systemAppOrder.remove(appId);
        _systemAppOrder.add(appId);
      }
    } else {
      // Make sure the sorted list is initialized
      if (_externalAppOrder.isEmpty) {
        _externalAppOrder.addAll(BundledAppService.instance.bundledApps.map((app) => app.id));
        _externalAppOrder.addAll(InstalledAppService.instance.installedApps.map((app) => app.id));
      }
      if (_externalAppOrder.contains(appId)) {
        _externalAppOrder.remove(appId);
        _externalAppOrder.add(appId);
      }
    }
  }
  
  /// Keep an app in the dock (turn the temporary state into a permanent one)
  void keepAppInDock(String appId) {
    _hiddenDockApps.remove(appId);
    _temporaryDockApps.remove(appId);
    _saveDockConfig();
    update();
    _logger.info('Keeping app in the Dock: $appId');
  }
  
  /// Check whether the app is hidden from the dock
  bool isAppHiddenFromDock(String appId) {
    return _hiddenDockApps.contains(appId);
  }
  
  /// Check whether the app is temporarily shown in the dock
  bool isAppTemporaryInDock(String appId) {
    return _temporaryDockApps.contains(appId);
  }
  
  /// Check whether temporary apps need to be removed from the dock (after all windows are closed)
  void _checkAndRemoveTemporary(String appId) {
    if (!_temporaryDockApps.contains(appId)) return;
    
    final hasWindow = _windows.any((w) => w.appId == appId);
    final isExternalRunning = _runningExternalApps.any((a) => a.id == appId);
    
    if (!hasWindow && !isExternalRunning) {
      _temporaryDockApps.remove(appId);
      update();
      _logger.info('Temporary app removed from the Dock: $appId');
    }
  }
  
  // ==================== Dock edit mode related ====================
  
  /// Enter dock edit mode
  void enterDockEditMode() {
    _isDockEditMode.value = true;
  }
  
  /// Exit dock edit mode
  void exitDockEditMode() {
    _isDockEditMode.value = false;
  }
  
  /// Toggle dock edit mode
  void toggleDockEditMode() {
    _isDockEditMode.value = !_isDockEditMode.value;
  }
  
  /// Reorder system apps
  /// [oldIndex] and [newIndex] are indexes in the visible Dock list
  void reorderSystemApp(int oldIndex, int newIndex) {
    final visibleApps = orderedSystemApps;
    
    if (oldIndex < 0 || oldIndex >= visibleApps.length ||
        newIndex < 0 || newIndex >= visibleApps.length) {
      return;
    }
    if (oldIndex == newIndex) return;
    
    // Get the dragged app ID and the app ID at the target position from the visible list
    final movedAppId = visibleApps[oldIndex].id;
    final targetAppId = visibleApps[newIndex].id;
    
    // Make sure the order list is initialized
    if (_systemAppOrder.isEmpty) {
      _systemAppOrder.addAll(AppRegistry.getSystemApps().map((app) => app.id));
    }
    
    // Find the corresponding real index in the sorted list
    final realOldIndex = _systemAppOrder.indexOf(movedAppId);
    final realNewIndex = _systemAppOrder.indexOf(targetAppId);
    
    if (realOldIndex == -1 || realNewIndex == -1) return;
    
    final item = _systemAppOrder.removeAt(realOldIndex);
    _systemAppOrder.insert(realNewIndex, item);
    
    _saveDockConfig();
    update();
  }
  
  /// Reorder external apps (including built-in apps)
  /// [oldIndex] and [newIndex] are indexes in the visible Dock list
  void reorderExternalApp(int oldIndex, int newIndex) {
    final visibleApps = orderedExternalApps;
    
    if (oldIndex < 0 || oldIndex >= visibleApps.length ||
        newIndex < 0 || newIndex >= visibleApps.length) {
      return;
    }
    if (oldIndex == newIndex) return;
    
    // Get the dragged app ID and the app ID at the target position from the visible list
    final movedAppId = visibleApps[oldIndex].id;
    final targetAppId = visibleApps[newIndex].id;
    
    // Make sure the order list is initialized
    if (_externalAppOrder.isEmpty) {
      _externalAppOrder.addAll(BundledAppService.instance.bundledApps.map((app) => app.id));
      _externalAppOrder.addAll(InstalledAppService.instance.installedApps.map((app) => app.id));
    }
    
    // Find the corresponding real index in the sorted list
    final realOldIndex = _externalAppOrder.indexOf(movedAppId);
    final realNewIndex = _externalAppOrder.indexOf(targetAppId);
    
    if (realOldIndex == -1 || realNewIndex == -1) return;
    
    final item = _externalAppOrder.removeAt(realOldIndex);
    _externalAppOrder.insert(realNewIndex, item);
    
    _saveDockConfig();
    update();
  }
  
  /// Load the Dock configuration (system app order and external app order)
  ///
  /// Data source: [HiveStorage.dockConfigBox]. Versions before 0.4.0 automatically write the old `<appSupportDir>/dock_config.json`
  /// into this Box during the MigrationRunner phase.
  Future<void> _loadSystemAppOrder() async {
    try {
      final box = HiveStorage.dockConfigBox;

      final systemOrder = box.get('systemAppOrder');
      if (systemOrder is List) {
        _systemAppOrder.clear();
        _systemAppOrder.addAll(systemOrder.whereType<String>());
      }

      final externalOrder = box.get('externalAppOrder');
      if (externalOrder is List) {
        _externalAppOrder.clear();
        _externalAppOrder.addAll(externalOrder.whereType<String>());
      }

      final hiddenApps = box.get('hiddenDockApps');
      if (hiddenApps is List) {
        _hiddenDockApps.clear();
        _hiddenDockApps.addAll(hiddenApps.whereType<String>());
      } else {
        // A brand-new user (who never customized the Dock): apply the factory default (nothing hidden)
        _hiddenDockApps.clear();
        _saveDockConfig();
      }

      update();
    } catch (e) {
      _logger.severe('Failed to load Dock config', e);
    }
  }

  /// Save the Dock configuration (system app order and external app order)
  Future<void> _saveDockConfig() async {
    try {
      final box = HiveStorage.dockConfigBox;
      await box.putAll(<String, dynamic>{
        'systemAppOrder': _systemAppOrder.toList(),
        'externalAppOrder': _externalAppOrder.toList(),
        'hiddenDockApps': _hiddenDockApps.toList(),
      });
    } catch (e) {
      _logger.severe('Failed to save Dock config', e);
    }
  }
}
