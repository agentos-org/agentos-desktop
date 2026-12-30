import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:agentos_runtime/agentos_runtime.dart'
    show RuntimeEnv, SupportLayout;
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import '../../apps/_framework/app_info.dart';
import '../../shared/logging/app_logger.dart';
import '../apps_catalog/apps_catalog_client.dart';
import '../apps_catalog/catalog_install_transaction.dart';
import 'application_catalog_installer.dart';

/// Installed app service
/// Manages the installation, uninstallation and launch of external apps
class InstalledAppService {
  static InstalledAppService? _instance;
  static InstalledAppService get instance => _instance ??= InstalledAppService._();
  
  static final Logger _logger = AppLogger.installedAppService;
  
  InstalledAppService._();
  
  final List<AppInfo> _installedApps = [];
  String? _installDir;
  String? _configPath;

  /// Layout install: `appId` -> subdirectory name under `installed_apps`
  final Map<String, String> _folderByAppId = {};

  /// An overwrite update uninstalls first and then installs: record the index before uninstalling and insert it back in place on reinstall.
  final Map<String, int> _reinstallOrderHints = {};
  
  final _appsController = StreamController<List<AppInfo>>.broadcast();
  
  /// Installed app list stream
  Stream<List<AppInfo>> get appsStream => _appsController.stream;
  
  /// Get the installed app list
  List<AppInfo> get installedApps => List.unmodifiable(_installedApps);

  /// Root of `installed_apps` (used by catalog install recovery).
  String? get installRootPath => _installDir;

  /// Catalog overwrite rollback: restore a list entry from a transaction snapshot (disk is restored by directory swap).
  Future<void> restoreCatalogRollbackAppInfo(Map<String, dynamic> json) async {
    final info = AppInfo.fromJson(json);
    _upsertInstalledApp(info);
    final folder = _folderByAppId[info.id] ?? info.id;
    _folderByAppId[info.id] = folder;
    await _saveConfig();
    _appsController.add(_installedApps);
  }

  String? get catalogTransactionsDataDir =>
      _installDir == null ? null : path.dirname(_installDir!);

  /// Whether [absolutePath] is under the `installed_apps/` root directory managed by this service.
  bool isPathUnderInstalledAppsRoot(String absolutePath) {
    final root = _installDir;
    if (root == null || root.isEmpty) return false;
    try {
      final nRoot = path.normalize(root);
      final nPath = path.normalize(absolutePath);
      final rel = path.relative(nPath, from: nRoot);
      return rel != '..' && !rel.startsWith('..${path.separator}');
    } catch (_) {
      return false;
    }
  }

  /// Initialize the service
  Future<void> initialize() async {
    final dataDir = RuntimeEnv.isBound
        ? RuntimeEnv.dataDir
        : (await getApplicationSupportDirectory()).path;
    _installDir = path.join(dataDir, SupportLayout.iappDirName);
    _configPath = path.join(_installDir!, 'apps.json');

    await Directory(_installDir!).create(recursive: true);
    try {
      final legacyIcons = Directory(path.join(_installDir!, 'icons'));
      if (await legacyIcons.exists()) {
        await legacyIcons.delete(recursive: true);
      }
    } catch (_) {}

    // Load installed apps
    await _loadConfig();
    await _pruneInstalledLegacyVersionTxt();
  }

  /// Reload installed apps from disk (full configuration reload).
  Future<void> reloadFromDisk() => _loadConfig();

  /// Only re-read the metadata (version/name, etc.) of apps in the `installed_apps/` layout.
  Future<void> reloadSandboxMetadataFromDisk() async {
    if (_installDir == null) {
      await initialize();
    }
    if (_installDir == null) return;

    var changed = false;
    for (var i = 0; i < _installedApps.length; i++) {
      final app = _installedApps[i];
      final folder = _folderByAppId[app.id];
      if (folder == null) continue;
      final marker = File(path.join(_installDir!, folder, 'app.json'));
      if (!await marker.exists()) continue;

      final info = await _loadLayoutAppInfo(folder, metadataOnly: true);
      if (info == null) continue;
      _installedApps[i] = info;
      _folderByAppId[info.id] = folder;
      changed = true;
    }

    if (changed) {
      _appsController.add(_installedApps);
    }
  }
  
  /// Check whether the app is installed
  /// Return the installed app information, or null if not installed
  Future<AppInfo?> checkInstalled(String appPath) async {
    if (_installDir == null) {
      await initialize();
    }
    
    // Parse the app information
    final appInfo = await _parseAppInfo(appPath);
    if (appInfo == null) return null;
    
    // Check whether it is installed
    try {
      return _installedApps.firstWhere((app) => app.id == appInfo.id);
    } catch (_) {
      return null;
    }
  }
  
  /// Parse the app information (public method)
  Future<AppInfo?> parseAppInfo(String appPath) async {
    return _parseAppInfo(appPath);
  }

  /// Read a macOS App bundle's icon without retaining the converted temp file.
  Future<Uint8List?> readMacOSAppIcon(String appPath) async {
    if (!Platform.isMacOS) return null;
    String? iconPath;
    try {
      final plist = File(path.join(appPath, 'Contents', 'Info.plist'));
      if (!await plist.exists()) return null;
      final content = await plist.readAsString();
      final bundleId =
          _extractPlistValue(content, 'CFBundleIdentifier') ??
          path.basenameWithoutExtension(appPath);
      iconPath = await _extractMacOSIcon(appPath, content, bundleId);
      return iconPath == null ? null : await File(iconPath).readAsBytes();
    } catch (error) {
      _logger.fine('Could not read the macOS App icon: $error');
      return null;
    } finally {
      if (iconPath != null) {
        try {
          await File(iconPath).delete();
        } on FileSystemException {
          // Icon cleanup must not prevent the settings page from loading.
        }
      }
    }
  }

  /// Install an app (written to `installed_apps/{folder}/`, consistent with the Agent Store catalog layout)
  /// When [forceOverwrite] is true, force overwriting the installed app
  /// Returns the AppInfo after installation, or null on failure
  Future<AppInfo?> installApp(String appPath, {bool forceOverwrite = false}) async {
    _logger.info('Installing app: $appPath, force overwrite: $forceOverwrite');

    if (_installDir == null) {
      await initialize();
    }

    final isDirectory = await Directory(appPath).exists();
    final isFile = await File(appPath).exists();
    _logger.fine('Source path is a directory: $isDirectory, is a file: $isFile');

    if (!isDirectory && !isFile) {
      _logger.warning('Source path does not exist: $appPath');
      return null;
    }

    try {
      _logger.fine('Parsing app info...');
      final appInfo = await _parseAppInfo(appPath);
      if (appInfo == null) {
        _logger.warning('Cannot parse app: $appPath');
        return null;
      }
      _logger.info('Parsed successfully: ${appInfo.name}');

      int? overwriteIndex;
      final existingIndex = _installedApps.indexWhere((app) => app.id == appInfo.id);
      if (existingIndex != -1) {
        if (!forceOverwrite) {
          _logger.info('App already installed: ${appInfo.name}');
          return null;
        }
        _logger.info('Overwrite install: ${appInfo.name}');
        overwriteIndex = existingIndex;
        final oldApp = _installedApps[existingIndex];
        if (oldApp.imagePath != null && oldApp.imagePath != appInfo.imagePath) {
          final oldIconFile = File(oldApp.imagePath!);
          if (await oldIconFile.exists()) {
            await oldIconFile.delete();
          }
        }
        _folderByAppId.remove(appInfo.id);
        _installedApps.removeAt(existingIndex);
      }

      final folder = _sanitizeFolderName(appInfo.id);
      final root = Directory(path.join(_installDir!, folder));
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
      await root.create(recursive: true);

      final platform = AppsCatalogApiClient.currentPlatformKey();
      if (platform == null) {
        _logger.warning('Unsupported platform');
        return null;
      }
      final platformDir = Directory(path.join(root.path, platform));
      await platformDir.create(recursive: true);

      String relativeBinary;
      if (isDirectory) {
        final baseName = path.basename(appPath);
        await _copyDirectory(Directory(appPath), Directory(path.join(platformDir.path, baseName)));
        relativeBinary = _posixRel(platform, baseName);
      } else if (Platform.isWindows) {
        final exeName = path.basename(appPath);
        final sourceDir = Directory(path.dirname(appPath));
        await _copyDirectory(sourceDir, platformDir);
        relativeBinary = _posixRel(platform, exeName);
      } else {
        final appName = path.basename(appPath);
        final destFile = File(path.join(platformDir.path, appName));
        await File(appPath).copy(destFile.path);
        await Process.run('chmod', ['+x', destFile.path]);
        relativeBinary = _posixRel(platform, appName);
      }

      final targetPath = path.join(root.path, relativeBinary.replaceAll('/', path.separator));

      final meta = <String, dynamic>{
        'id': appInfo.id,
        'name': appInfo.name,
        'version': appInfo.version ?? '1.0.0',
        'platforms': {platform: relativeBinary},
        'installSource': 'external',
        'iconColor': appInfo.iconColor.toARGB32(),
        'iconBackground': appInfo.iconBackground.toARGB32(),
        'defaultWidth': appInfo.defaultSize.width,
        'defaultHeight': appInfo.defaultSize.height,
        'minWidth': appInfo.minSize.width,
        'minHeight': appInfo.minSize.height,
      };

      String? imagePath;
      final layoutIcon = path.join(root.path, 'icon.png');
      if (appInfo.imagePath != null && await File(appInfo.imagePath!).exists()) {
        await File(appInfo.imagePath!).copy(layoutIcon);
        imagePath = layoutIcon;
      }

      await File(path.join(root.path, 'app.json')).writeAsString(
        const JsonEncoder.withIndent('  ').convert(meta),
      );

      final installedApp = AppInfo(
        id: appInfo.id,
        name: appInfo.name,
        iconColor: appInfo.iconColor,
        iconBackground: appInfo.iconBackground,
        imagePath: imagePath ?? appInfo.imagePath,
        isExternal: true,
        externalPath: targetPath,
        version: appInfo.version,
        isBuiltIn: false,
        isCatalogBundled: false,
      );

      if (overwriteIndex != null) {
        _installedApps.insert(overwriteIndex, installedApp);
      } else {
        _installedApps.add(installedApp);
      }
      _folderByAppId[appInfo.id] = folder;
      await _saveConfig();
      _appsController.add(_installedApps);

      if (Platform.isMacOS) {
        await Process.run('xattr', ['-rd', 'com.apple.quarantine', targetPath]);
      }

      _logger.info('App installed successfully: ${installedApp.name}');
      return installedApp;
    } catch (e) {
      _logger.severe('Install failed: $e');
      return null;
    }
  }

  /// Record the index of [appId] in the installed list (called before an overwrite update uninstalls)
  void captureReinstallListIndex(String appId) {
    final index = _installedApps.indexWhere((a) => a.id == appId);
    if (index >= 0) {
      _reinstallOrderHints[appId] = index;
    }
  }

  /// Replace in place if it exists, otherwise insert at the pre-uninstall index or append to the end
  void _upsertInstalledApp(AppInfo info, {String? orderHintAppId}) {
    final index = _installedApps.indexWhere((a) => a.id == info.id);
    if (index >= 0) {
      _installedApps[index] = info;
      _reinstallOrderHints.remove(info.id);
      if (orderHintAppId != null) {
        _reinstallOrderHints.remove(orderHintAppId);
      }
      return;
    }
    var hint = _reinstallOrderHints.remove(info.id);
    if (hint == null && orderHintAppId != null) {
      hint = _reinstallOrderHints.remove(orderHintAppId);
    }
    if (hint != null) {
      _installedApps.insert(hint.clamp(0, _installedApps.length), info);
    } else {
      _installedApps.add(info);
    }
  }

  /// Install from the app catalog into `installed_apps/{id}/` (full information in `app.json`)
  Future<AppInfo?> installFromApplicationCatalog({
    required String baseUrl,
    required String appId,
    String? catalogStorageFolder,
    String? localInstallId,
    void Function(double progress01)? onProgress,
    Future<void> Function()? waitWhilePaused,
    bool overwriteExisting = false,
    AppInfo? previousAppInfoForRollback,
    Future<bool> Function(String localInstallId)? onBeforeDirectorySwap,
  }) async {
    if (_installDir == null) {
      await initialize();
    }

    final result = await downloadAndInstallCatalogLayout(
      logger: _logger,
      installParentDir: _installDir!,
      apiBaseUrl: baseUrl,
      appId: appId,
      catalogStorageFolder: catalogStorageFolder,
      localInstallId: localInstallId,
      installSource: 'catalog',
      onProgress: onProgress,
      waitWhilePaused: waitWhilePaused,
      overwriteExisting: overwriteExisting,
      catalogTransactionsDataDir: catalogTransactionsDataDir,
      installParentKind: CatalogInstallParentKind.installedApps,
      previousAppInfoForRollback: previousAppInfoForRollback,
      onBeforeDirectorySwap: onBeforeDirectorySwap,
    );
    if (result == null) return null;

    final resolvedId = result.resolvedId;
    _folderByAppId[resolvedId] = resolvedId;

    final info = await _loadLayoutAppInfo(resolvedId);
    if (info == null) return null;
    _upsertInstalledApp(info, orderHintAppId: localInstallId);
    await _saveConfig();
    _appsController.add(_installedApps);
    return info;
  }

  /// Whether a directory install layout (`app.json`) exists under `installed_apps/{appId}/`
  Future<bool> hasCatalogInstalledLayout(String appId) async {
    if (_installDir == null) {
      await initialize();
    }
    return File(path.join(_installDir!, appId, 'app.json')).exists();
  }

  /// Resolve `installed_apps/{folder}/icon.png` or the recorded [AppInfo.imagePath] (no network)
  Future<String?> resolveSandboxIconPath(String appId) async {
    final index = _installedApps.indexWhere((a) => a.id == appId);
    if (index >= 0) {
      final recorded = _installedApps[index].imagePath;
      if (recorded != null && await File(recorded).exists()) {
        return recorded;
      }
    }
    if (_installDir == null) {
      await initialize();
    }
    if (_installDir == null) return null;
    final folder = _folderByAppId[appId] ?? appId;
    final diskIcon = path.join(_installDir!, folder, 'icon.png');
    if (await File(diskIcon).exists()) return diskIcon;
    return null;
  }

  /// Root directory of the directory install layout (containing `app.json`); returns null when it does not exist.
  Future<String?> resolveLayoutRoot(String appId) async {
    if (_installDir == null) {
      await initialize();
    }
    if (_installDir == null) return null;
    final folder = _folderByAppId[appId] ?? appId;
    final root = path.join(_installDir!, folder);
    if (await File(path.join(root, 'app.json')).exists()) return root;
    return null;
  }

  /// Refresh a directory-installed app entry from disk (called after a store install/uninstall)
  Future<void> refreshCatalogInstalledEntry(String appId, {bool metadataOnly = false}) async {
    if (_installDir == null) {
      await initialize();
    }
    final folder = _folderByAppId[appId] ?? appId;
    final info = await _loadLayoutAppInfo(folder, metadataOnly: metadataOnly);
    if (info != null) {
      _folderByAppId[info.id] = folder;
      _upsertInstalledApp(info);
      _appsController.add(_installedApps);
    }
  }
  
  /// Update the app description (only `installSource: external`, written to the app directory `app.json`)
  Future<bool> updateAppDescription(String appId, String description) async {
    try {
      final index = _installedApps.indexWhere((app) => app.id == appId);
      if (index == -1) return false;

      final folder = _folderByAppId[appId];
      if (folder != null && _installDir != null) {
        final appJsonPath = path.join(_installDir!, folder, 'app.json');
        final appJsonFile = File(appJsonPath);
        if (await appJsonFile.exists()) {
          final doc = jsonDecode(await appJsonFile.readAsString()) as Map<String, dynamic>;
          if (doc['installSource'] == 'catalog') return false;
          doc['description'] = description;
          await appJsonFile.writeAsString(const JsonEncoder.withIndent('  ').convert(doc));
        }
      }

      final oldApp = _installedApps[index];

      final updatedApp = AppInfo(
        id: oldApp.id,
        name: oldApp.name,
        icon: oldApp.icon,
        iconColor: oldApp.iconColor,
        iconBackground: oldApp.iconBackground,
        builder: oldApp.builder,
        defaultSize: oldApp.defaultSize,
        minSize: oldApp.minSize,
        imagePath: oldApp.imagePath,
        isExternal: oldApp.isExternal,
        externalPath: oldApp.externalPath,
        isBuiltIn: oldApp.isBuiltIn,
        isCatalogBundled: oldApp.isCatalogBundled,
        version: oldApp.version,
        description: description,
        chineseDescription: oldApp.chineseDescription,
        englishDescription: oldApp.englishDescription,
        chineseAlias: oldApp.chineseAlias,
        appKitBundleId: oldApp.appKitBundleId,
        catalogAppId: oldApp.catalogAppId,
        catalogAppIdDebug: oldApp.catalogAppIdDebug,
      );

      _installedApps[index] = updatedApp;
      await _saveConfig();
      _appsController.add(_installedApps);

      _logger.info('App description updated: ${oldApp.name}');
      return true;
    } catch (e) {
      _logger.severe('Failed to update app description: $e');
      return false;
    }
  }

  /// Uninstall an app
  Future<bool> uninstallApp(String appId) async {
    try {
      final index = _installedApps.indexWhere((app) => app.id == appId);
      if (index == -1) return false;

      final app = _installedApps[index];
      final folder = _folderByAppId[appId];

      if (folder != null && _installDir != null) {
        final root = Directory(path.join(_installDir!, folder));
        if (await root.exists()) {
          await root.delete(recursive: true);
        }
        _folderByAppId.remove(appId);
      } else if (app.externalPath != null) {
        if (Platform.isWindows && app.externalPath!.endsWith('.exe')) {
          final appDir = Directory(path.dirname(app.externalPath!));
          if (await appDir.exists()) {
            await appDir.delete(recursive: true);
          }
        } else {
          final appDir = Directory(app.externalPath!);
          final appFile = File(app.externalPath!);
          if (await appDir.exists()) {
            await appDir.delete(recursive: true);
          } else if (await appFile.exists()) {
            await appFile.delete();
          }
        }
      }

      if (app.imagePath != null && folder == null) {
        final iconFile = File(app.imagePath!);
        if (await iconFile.exists()) {
          await iconFile.delete();
        }
      }

      _installedApps.removeAt(index);
      await _saveConfig();
      _appsController.add(_installedApps);

      _logger.info('App uninstalled: ${app.name}');
      return true;
    } catch (e) {
      _logger.severe('Uninstall failed: $e');
      return false;
    }
  }
  
  /// Launch the external app
  Future<bool> launchExternalApp(String appPath) async {
    try {
      if (Platform.isMacOS) {
        // macOS uses the open command
        final result = await Process.run('open', [appPath]);
        return result.exitCode == 0;
      } else if (Platform.isWindows) {
        // Windows launches the executable directly
        final exePath = await _findWindowsExecutable(appPath);
        if (exePath != null) {
          await Process.start(exePath, [], mode: ProcessStartMode.detached);
          return true;
        }
      } else if (Platform.isLinux) {
        // Linux tries to execute it directly
        await Process.start(appPath, [], mode: ProcessStartMode.detached);
        return true;
      }
      return false;
    } catch (e) {
      _logger.severe('Failed to launch app: $e');
      return false;
    }
  }
  
  /// Parse the app information
  Future<AppInfo?> _parseAppInfo(String appPath) async {
    if (Platform.isMacOS && appPath.endsWith('.app')) {
      return _parseMacOSApp(appPath);
    } else if (Platform.isWindows) {
      if (appPath.endsWith('.exe') || appPath.endsWith('.msi')) {
        return _parseWindowsApp(appPath);
      }
    } else if (Platform.isLinux) {
      return _parseLinuxApp(appPath);
    }
    return null;
  }
  
  /// Parse a macOS .app app
  Future<AppInfo?> _parseMacOSApp(String appPath) async {
    _logger.fine('Parsing macOS app: $appPath');
    try {
      final infoPlistPath = path.join(appPath, 'Contents', 'Info.plist');
      _logger.fine('Info.plist path: $infoPlistPath');
      final infoPlistFile = File(infoPlistPath);
      
      if (!await infoPlistFile.exists()) {
        _logger.warning('Info.plist does not exist: $infoPlistPath');
        return null;
      }
      
      _logger.fine('Reading Info.plist...');
      final content = await infoPlistFile.readAsString();
      _logger.fine('Info.plist content length: ${content.length}');
      
      // Parse the app name
      String? appName = _extractPlistValue(content, 'CFBundleDisplayName');
      appName ??= _extractPlistValue(content, 'CFBundleName');
      appName ??= path.basenameWithoutExtension(appPath);
      _logger.fine('App name: $appName');
      
      // Parse the bundle identifier as the ID
      String? bundleId = _extractPlistValue(content, 'CFBundleIdentifier');
      bundleId ??= 'external_${appName.toLowerCase().replaceAll(' ', '_')}';
      _logger.fine('Bundle ID: $bundleId');
      
      // Parse the version information (Bundle version string short)
      String? version = _extractPlistValue(content, 'CFBundleShortVersionString');
      version ??= _extractPlistValue(content, 'CFBundleVersion');
      version ??= '1.0.0';
      _logger.fine('Version: $version');
      
      // Extract the icon
      _logger.fine('Extracting icon...');
      String? iconPath = await _extractMacOSIcon(appPath, content, bundleId);
      _logger.fine('Icon path: $iconPath');
      
      return AppInfo(
        id: bundleId,
        name: appName,
        iconColor: Colors.white,
        iconBackground: const Color(0xFF5AC8FA),
        imagePath: iconPath,
        isExternal: true,
        externalPath: appPath,
        version: version,
      );
    } catch (e) {
      _logger.severe('Failed to parse macOS app: $e');
      return null;
    }
  }
  
  /// Extract a value from the plist content
  String? _extractPlistValue(String content, String key) {
    // Simple XML parsing
    final keyPattern = RegExp('<key>$key</key>\\s*<string>([^<]+)</string>');
    final match = keyPattern.firstMatch(content);
    return match?.group(1);
  }
  
  /// Extract the macOS app icon
  Future<String?> _extractMacOSIcon(String appPath, String plistContent, String appId) async {
    try {
      // Get the icon file name
      String? iconFileName = _extractPlistValue(plistContent, 'CFBundleIconFile');
      iconFileName ??= _extractPlistValue(plistContent, 'CFBundleIconName');
      
      if (iconFileName == null) return null;
      
      // Make sure it has the .icns extension
      if (!iconFileName.endsWith('.icns')) {
        iconFileName = '$iconFileName.icns';
      }
      
      final icnsPath = path.join(appPath, 'Contents', 'Resources', iconFileName);
      final icnsFile = File(icnsPath);
      
      if (!await icnsFile.exists()) {
        _logger.warning('Icon file does not exist: $icnsPath');
        return null;
      }
      
      // Use sips to convert .icns to PNG
      final pngPath = path.join(
        Directory.systemTemp.path,
        'aos_mac_ico_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      
      final result = await Process.run('sips', [
        '-s', 'format', 'png',
        '-z', '128', '128',  // Resize to 128x128
        icnsPath,
        '--out', pngPath,
      ]);
      
      if (result.exitCode == 0 && await File(pngPath).exists()) {
        return pngPath;
      }
      
      _logger.warning('Icon conversion failed: ${result.stderr}');
      return null;
    } catch (e) {
      _logger.severe('Failed to extract icon: $e');
      return null;
    }
  }
  
  /// Parse a Windows app
  /// Read the exe's version information and icon through PowerShell
  Future<AppInfo?> _parseWindowsApp(String appPath) async {
    _logger.fine('Parsing Windows app: $appPath');
    final fileName = path.basenameWithoutExtension(appPath);
    
    String appName = fileName;
    String? version;
    String? iconPath;
    
    try {
      // Read the exe's FileVersionInfo through PowerShell
      final versionResult = await Process.run('powershell', [
        '-NoProfile', '-NonInteractive', '-Command',
        '[Console]::OutputEncoding = [Text.Encoding]::UTF8; '
        '\$v = (Get-Item "${appPath.replaceAll("'", "''")}").VersionInfo; '
        '\$v.ProductName; \$v.FileVersion; \$v.FileDescription',
      ]);
      
      if (versionResult.exitCode == 0) {
        final lines = versionResult.stdout.toString().trim().split('\n')
            .map((l) => l.trim()).toList();
        if (lines.isNotEmpty && lines[0].isNotEmpty) {
          appName = lines[0];
        }
        if (lines.length > 1 && lines[1].isNotEmpty) {
          version = lines[1];
        }
        // FileDescription as the fallback name
        if (appName == fileName && lines.length > 2 && lines[2].isNotEmpty) {
          appName = lines[2];
        }
        _logger.fine('Version info - name: $appName, version: $version');
      }
    } catch (e) {
      _logger.fine('Failed to read version info: $e');
    }
    
    try {
      final pngPath = path.join(
        Directory.systemTemp.path,
        'aos_win_ico_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      final escapedExe = appPath.replaceAll("'", "''");
      final escapedPng = pngPath.replaceAll("'", "''");

      final iconResult = await Process.run('powershell', [
          '-NoProfile', '-NonInteractive', '-Command',
          'Add-Type -AssemblyName System.Drawing; '
          'Add-Type -TypeDefinition \''
          'using System; using System.Runtime.InteropServices; '
          'public class IconUtil { '
          '[DllImport("user32.dll")] '
          'public static extern int PrivateExtractIcons(string f, int i, int cx, int cy, IntPtr[] h, int[] id, int n, int fl); '
          '[DllImport("user32.dll")] '
          'public static extern bool DestroyIcon(IntPtr h); '
          '}\'; '
          '\$h = New-Object IntPtr[] 1; \$d = New-Object int[] 1; '
          '\$ok = \$false; '
          'foreach (\$sz in @(256, 128, 48)) { '
          '  \$r = [IconUtil]::PrivateExtractIcons("$escapedExe", 0, \$sz, \$sz, \$h, \$d, 1, 0); '
          '  if (\$r -gt 0 -and \$h[0] -ne [IntPtr]::Zero) { '
          '    \$ico = [System.Drawing.Icon]::FromHandle(\$h[0]); '
          '    \$bmp = \$ico.ToBitmap(); '
          '    \$bmp.Save("$escapedPng", [System.Drawing.Imaging.ImageFormat]::Png); '
          '    \$bmp.Dispose(); \$ico.Dispose(); '
          '    [IconUtil]::DestroyIcon(\$h[0]) | Out-Null; '
          '    \$ok = \$true; break '
          '  } '
          '} '
          'if (\$ok) { Write-Output "OK" }',
        ]);
        
        if (iconResult.exitCode == 0 && 
            iconResult.stdout.toString().trim().contains('OK') &&
            await File(pngPath).exists()) {
          iconPath = pngPath;
          _logger.fine('Icon extracted: $pngPath');
        }
    } catch (e) {
      _logger.fine('Failed to extract icon: $e');
    }
    
    return AppInfo(
      id: 'external_${fileName.toLowerCase().replaceAll(' ', '_')}',
      name: appName,
      iconColor: Colors.white,
      iconBackground: const Color(0xFF0078D4),
      imagePath: iconPath,
      isExternal: true,
      externalPath: appPath,
      version: version,
    );
  }
  
  /// Parse a Linux app
  Future<AppInfo?> _parseLinuxApp(String appPath) async {
    final fileName = path.basenameWithoutExtension(appPath);
    return AppInfo(
      id: 'external_${fileName.toLowerCase().replaceAll(' ', '_')}',
      name: fileName,
      iconColor: Colors.white,
      iconBackground: const Color(0xFFE95420),
      isExternal: true,
      externalPath: appPath,
    );
  }
  
  /// Find the Windows executable
  Future<String?> _findWindowsExecutable(String appPath) async {
    if (appPath.endsWith('.exe')) {
      return appPath;
    }
    // If it is a directory, look for the .exe file in it
    final dir = Directory(appPath);
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.exe')) {
          return entity.path;
        }
      }
    }
    return null;
  }
  
  /// Copy the directory recursively
  Future<void> _copyDirectory(Directory source, Directory destination) async {
    await destination.create(recursive: true);

    await for (final entity in source.list(recursive: false)) {
      final newPath = path.join(destination.path, path.basename(entity.path));

      if (entity is Directory) {
        await _copyDirectory(entity, Directory(newPath));
      } else if (entity is File) {
        await entity.copy(newPath);
      }
    }
  }

  static String _posixRel(String platformKey, String fileName) {
    return '$platformKey/${path.basename(fileName)}'.replaceAll('\\', '/');
  }

  String _sanitizeFolderName(String raw) {
    var s = raw.replaceAll(RegExp(r'[/\\\?\%\*:\|"<>]'), '_');
    if (s.isEmpty) s = 'app';
    return s;
  }

  Color _parseColorValue(dynamic colorValue) {
    if (colorValue is int) {
      return Color(colorValue);
    }
    if (colorValue is String) {
      var hex = colorValue.replaceAll('#', '');
      if (hex.length == 6) {
        hex = 'FF$hex';
      }
      return Color(int.parse(hex, radix: 16));
    }
    return Colors.grey;
  }

  static String? _optionalTrimmedString(dynamic value) {
    final s = value?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  Future<AppInfo?> _loadLayoutAppInfo(String folder, {bool metadataOnly = false}) async {
    if (_installDir == null) return null;
    final root = path.join(_installDir!, folder);
    final appJsonFile = File(path.join(root, 'app.json'));
    if (!await appJsonFile.exists()) return null;

    try {
      var doc = jsonDecode(await appJsonFile.readAsString()) as Map<String, dynamic>;
      final legacyMeta = File(path.join(root, 'metadata.json'));
      if (await legacyMeta.exists()) {
        final embedded = jsonDecode(await legacyMeta.readAsString()) as Map<String, dynamic>;
        if (!doc.containsKey('platforms')) {
          doc = Map<String, dynamic>.from(embedded);
        } else {
          doc = {...embedded, ...doc};
        }
        await appJsonFile.writeAsString(const JsonEncoder.withIndent('  ').convert(doc));
        await legacyMeta.delete();
      }

      if (!doc.containsKey('platforms')) {
        return null;
      }

      final platformInfo = AppsCatalogApiClient.currentPlatformKey();
      if (platformInfo == null) return null;

      final platforms = doc['platforms'] as Map<String, dynamic>?;
      if (platforms == null || !platforms.containsKey(platformInfo)) {
        _logger.warning('Layout app $folder does not support the current platform');
        return null;
      }

      final relativeBinaryPath = (platforms[platformInfo] as String).replaceAll('\\', '/');
      final installedPath = path.normalize(path.join(root, relativeBinaryPath.replaceAll('/', path.separator)));
      final exists = await File(installedPath).exists() || await Directory(installedPath).exists();
      if (!exists) {
        _logger.warning('Layout app $folder is missing its binary: $installedPath');
        return null;
      }

      if (!metadataOnly && Platform.isMacOS) {
        await Process.run('xattr', ['-cr', installedPath]);
        await Process.run('xattr', ['-cr', root]);
        final platformRoot = path.join(root, platformInfo);
        if (await Directory(platformRoot).exists()) {
          await Process.run('xattr', ['-cr', platformRoot]);
        }
        if (installedPath.endsWith('.app')) {
          final verify = await Process.run('codesign', ['--verify', '--deep', installedPath]);
          if (verify.exitCode != 0) {
            _logger.fine('Layout app signature verification failed, trying ad hoc re-sign: $installedPath');
            final r = await Process.run('codesign', [
              '--sign', '-',
              '--force',
              '--deep',
              installedPath,
            ]);
            if (r.exitCode != 0) {
              _logger.warning('ad hoc re-sign failed: ${r.stderr}');
            }
          }
        }
      }

      String? iconPath;
      final diskIcon = File(path.join(root, 'icon.png'));
      if (await diskIcon.exists()) {
        iconPath = diskIcon.path;
      }

      var iconColor = Colors.white;
      var iconBackground = const Color(0xFF667eea);
      if (doc['iconColor'] != null) {
        iconColor = _parseColorValue(doc['iconColor']);
      }
      if (doc['iconBackground'] != null) {
        iconBackground = _parseColorValue(doc['iconBackground']);
      }

      final id = doc['id'] as String? ?? folder;
      final version = doc['version']?.toString() ?? '1.0.0';
      final catalog = (doc['installSource'] as String?) == 'catalog';
      var catalogAppId =
          doc[AppsCatalogLegacyIdBindings.kCatalogAppIdKey] as String?;
      var catalogAppIdDebug =
          doc[AppsCatalogLegacyIdBindings.kCatalogAppIdDebugKey] as String?;
      if ((catalogAppId == null || catalogAppId.trim().isEmpty) &&
          RegExp(r'^\d+$').hasMatch(id.trim())) {
        catalogAppId = id.trim();
      }

      return AppInfo(
        id: id,
        name: doc['name'] as String? ?? id,
        iconColor: iconColor,
        iconBackground: iconBackground,
        imagePath: iconPath,
        isExternal: true,
        externalPath: installedPath,
        isBuiltIn: false,
        isCatalogBundled: catalog,
        version: version,
        description: doc['description'] as String?,
        chineseDescription: _optionalTrimmedString(doc['chineseDescription']),
        englishDescription: _optionalTrimmedString(doc['englishDescription']),
        chineseAlias: _optionalTrimmedString(doc['chineseAlias']),
        appKitBundleId: _optionalTrimmedString(doc['appKitBundleId']),
        catalogAppId: catalogAppId,
        catalogAppIdDebug: catalogAppIdDebug,
        installerDeliveryKind: _optionalTrimmedString(doc['installerDeliveryKind']),
        defaultSize: Size(
          (doc['defaultWidth'] as num?)?.toDouble() ?? 800,
          (doc['defaultHeight'] as num?)?.toDouble() ?? 600,
        ),
        minSize: Size(
          (doc['minWidth'] as num?)?.toDouble() ?? 400,
          (doc['minHeight'] as num?)?.toDouble() ?? 300,
        ),
      );
    } catch (e, st) {
      _logger.warning('Failed to parse layout app $folder', e, st);
      return null;
    }
  }

  Future<void> _pruneInstalledLegacyVersionTxt() async {
    if (_installDir == null) return;
    final root = Directory(_installDir!);
    if (!await root.exists()) return;
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      if (path.basename(entity.path) == 'icons') continue;
      final vf = File(path.join(entity.path, 'version.txt'));
      if (await vf.exists()) {
        try {
          await vf.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _appendOrphansFromDiskLayout() async {
    if (_installDir == null) return;
    final dir = Directory(_installDir!);
    if (!await dir.exists()) return;

    final knownIds = _installedApps.map((e) => e.id).toSet();
    final knownFolders = _folderByAppId.values.toSet();
    var added = false;

    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = path.basename(entity.path);
      if (name == 'icons') continue;
      if (knownFolders.contains(name)) continue;
      final marker = File(path.join(entity.path, 'app.json'));
      if (!await marker.exists()) continue;

      final info = await _loadLayoutAppInfo(name);
      if (info == null) continue;
      if (knownIds.contains(info.id)) continue;

      _installedApps.add(info);
      _folderByAppId[info.id] = name;
      added = true;
    }

    if (added) {
      await _saveConfig();
    }
  }

  /// Save the configuration (only the `id` + `folder` pointer)
  Future<void> _saveConfig() async {
    if (_configPath == null) return;

    final appsOut = <Map<String, dynamic>>[];
    for (final app in _installedApps) {
      final f = _folderByAppId[app.id];
      if (f != null) {
        appsOut.add({'id': app.id, 'folder': f});
      } else {
        appsOut.add(app.toJson());
      }
    }

    final config = {'apps': appsOut};
    final file = File(_configPath!);
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(config));
  }

  /// Load the configuration
  Future<void> _loadConfig() async {
    if (_configPath == null) return;

    _installedApps.clear();
    _folderByAppId.clear();

    final file = File(_configPath!);
    if (await file.exists()) {
      try {
        final content = await file.readAsString();
        final config = jsonDecode(content) as Map<String, dynamic>;
        final apps = config['apps'] as List<dynamic>?;

        if (apps != null) {
          for (final raw in apps) {
            final m = raw as Map<String, dynamic>;
            final layoutFolder = m['folder'] as String?;
            final isMinimal = layoutFolder != null && m['id'] is String && !m.containsKey('externalPath');
            if (isMinimal) {
              final id = m['id'] as String;
              _folderByAppId[id] = layoutFolder;
              final info = await _loadLayoutAppInfo(layoutFolder);
              if (info != null) {
                _installedApps.add(info);
              }
            } else {
              final app = AppInfo.fromJson(m);
              if (app.externalPath != null) {
                final ex = app.externalPath!;
                final d = Directory(ex);
                final f = File(ex);
                if (await d.exists() || await f.exists()) {
                  _installedApps.add(app);
                  final inferred = _inferLayoutFolderFromExternalPath(ex);
                  if (inferred != null) {
                    _folderByAppId[app.id] = inferred;
                  }
                }
              }
            }
          }
        }
      } catch (e) {
        _logger.severe('Failed to load config: $e');
      }
    }

    await _appendOrphansFromDiskLayout();
    _appsController.add(_installedApps);
  }

  String? _inferLayoutFolderFromExternalPath(String externalPath) {
    if (_installDir == null) return null;
    final rel = path.relative(externalPath, from: _installDir!);
    final seg = rel.split(path.separator).where((s) => s.isNotEmpty).toList();
    if (seg.isEmpty || seg.first == 'icons') return null;
    return seg.first;
  }
  
  /// Release resources
  void dispose() {
    _appsController.close();
  }
}

