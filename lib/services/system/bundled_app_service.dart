import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:agentos_runtime/agentos_runtime.dart'
    show RuntimeEnv, SupportLayout;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import '../../apps/_framework/app_info.dart';
import '../../shared/logging/app_logger.dart';
import '../apps_catalog/catalog_install_transaction.dart';
import '../apps_catalog/shared/apps_catalog_legacy_id_bindings.dart';
import 'application_catalog_installer.dart';

/// Built-in app install result.
/// - [path]: the currently usable binary/app path (newly written or the old file kept); null means unavailable.
/// - [updateDeferred]: a new version was expected to be written this time but it failed (such as the old file being in use, the source missing, etc.);
///   in that case the on-disk version metadata must not be advanced to the new version, so the install is retried at the next startup.
/// - [replacedFromAssets]: a new file was really written from assets this time. Only then is syncing
///   the assets app.json / icon allowed; when the install is skipped because the version is already sufficient, the bundled metadata must not be written back.
typedef _BundledInstallOutcome = ({
  String? path,
  bool updateDeferred,
  bool replacedFromAssets,
});

/// Built-in third-party app service
/// Manages third-party apps preset by developers in assets
/// 
/// All platforms uniformly read app information from the app.json configuration file
class BundledAppService {
  static BundledAppService? _instance;
  static BundledAppService get instance => _instance ??= BundledAppService._();

  static final Logger _logger = AppLogger.bundledAppService;

  BundledAppService._();

  final List<AppInfo> _bundledApps = [];
  String? _bundledAppsDir;

  /// An overwrite update uninstalls first and then installs: record the index before uninstalling and insert it back in place on reinstall.
  final Map<String, int> _reinstallOrderHints = {};

  /// App id in manifest.json (distinguished from on-disk directory installs)
  final Set<String> _manifestAppIds = {};

  /// Consistent with the order of the `apps` array in manifest.json (used for list sorting)
  final List<String> _manifestAppIdsOrdered = [];

  /// App ids listed under `systemApps` in manifest.json: installed like any manifest app, but hidden
  /// from Dock / Launchpad / Agent Store ([AppInfo.isSystemBuiltIn]).
  final Set<String> _systemAppIds = {};

  final _appsController = StreamController<List<AppInfo>>.broadcast();

  /// User-facing built-in app list stream (system built-in apps are never emitted)
  Stream<List<AppInfo>> get appsStream => _appsController.stream;

  /// Get the user-facing built-in app list (Dock / Launchpad / Agent Store / authorization lists).
  /// System built-in apps ([AppInfo.isSystemBuiltIn]) are installed and kept in sync like every other bundled app,
  /// but are hidden here; use [systemBuiltInApps] to reach them.
  List<AppInfo> get bundledApps =>
      List.unmodifiable(_bundledApps.where((a) => !a.isSystemBuiltIn));

  /// System built-in apps (such as the desktop pet) that Desktop starts and controls itself.
  List<AppInfo> get systemBuiltInApps =>
      List.unmodifiable(_bundledApps.where((a) => a.isSystemBuiltIn));

  /// Split a manifest.json document into the user-facing `apps` ids and the `systemApps` ids.
  @visibleForTesting
  static ({List<String> apps, List<String> systemApps}) parseManifestIds(Map<String, dynamic> manifest) {
    List<String> ids(String key) {
      final raw = manifest[key];
      return raw is List ? raw.whereType<String>().toList(growable: false) : const [];
    }
    return (apps: ids('apps'), systemApps: ids('systemApps'));
  }

  /// Find a bundled app by id, including system built-in apps that [bundledApps] hides.
  AppInfo? findBundledAppById(String appId) =>
      _bundledApps.where((a) => a.id == appId).firstOrNull;

  /// Emit the user-facing list to [appsStream].
  void _publishApps() => _appsController.add(bundledApps);

  /// Root of `bundled_apps` (used by catalog install recovery).
  String? get bundledAppsRootPath => _bundledAppsDir;

  String? get catalogTransactionsDataDir =>
      _bundledAppsDir == null ? null : path.dirname(_bundledAppsDir!);

  /// Record the index of [appId] in the built-in list (called before an overwrite update uninstalls)
  void captureReinstallListIndex(String appId) {
    final index = _bundledApps.indexWhere((a) => a.id == appId);
    if (index >= 0) {
      _reinstallOrderHints[appId] = index;
    }
  }

  /// Initialize the service
  Future<void> initialize() async {
    _logger.info('Initializing...');
    _logger.info('kDebugMode=$kDebugMode, cwd=${Directory.current.path}, exe=${Platform.resolvedExecutable}');

    final dataDir = RuntimeEnv.isBound
        ? RuntimeEnv.dataDir
        : (await getApplicationSupportDirectory()).path;
    _bundledAppsDir = path.join(dataDir, SupportLayout.appDirName);

    await Directory(_bundledAppsDir!).create(recursive: true);
    try {
      final legacyIcons = Directory(path.join(_bundledAppsDir!, 'icons'));
      if (await legacyIcons.exists()) {
        await legacyIcons.delete(recursive: true);
      }
    } catch (_) {}

    // Load built-in apps
    await _loadBundledApps();

    _logger.info('Initialization complete, loaded ${_bundledApps.length} bundled app(s)');
    await _pruneBundledLegacyVersionTxt();
  }

  /// Load built-in apps
  Future<void> _loadBundledApps() async {
    try {
      _bundledApps.clear();
      _manifestAppIds.clear();
      _manifestAppIdsOrdered.clear();
      _systemAppIds.clear();

      // Read the manifest file
      final manifestJson = await _loadAssetJson('assets/bin/bundled_apps/manifest.json');
      if (manifestJson == null) {
        _logger.warning('Bundled apps manifest not found');
        _publishApps();
        return;
      }

      final manifestVersion = manifestJson['version'] as int? ?? 0;
      final localManifestVersion = await _loadLocalManifestVersion();
      final forceUpdate = manifestVersion > localManifestVersion;

      if (forceUpdate) {
        _logger.info('Manifest version changed: $localManifestVersion -> $manifestVersion, forcing update of all bundled apps');
      }

      final manifestIds = parseManifestIds(manifestJson);
      final appIds = manifestIds.apps;
      _systemAppIds.addAll(manifestIds.systemApps);
      _manifestAppIds.addAll(appIds);
      _manifestAppIds.addAll(_systemAppIds);
      _manifestAppIdsOrdered.addAll(appIds);
      _logger.info('Found ${appIds.length} bundled app config(s): $appIds, system bundled apps: ${manifestIds.systemApps}');

      for (final appId in [...appIds, ...manifestIds.systemApps.where((id) => !appIds.contains(id))]) {
        final appInfo = await _loadBundledApp(appId, forceUpdate: forceUpdate);
        if (appInfo != null) {
          _bundledApps.add(appInfo);
          _logger.info('App $appId loaded successfully: ${appInfo.name}');
        } else {
          _logger.warning('App $appId failed to load, skipping');
        }
      }

      if (manifestVersion != localManifestVersion) {
        await _saveLocalManifestVersion(manifestVersion);
      }

      await _loadSandboxCatalogBundledApps();

      _publishApps();
    } catch (e, stackTrace) {
      _logger.severe('Failed to load bundled apps', e, stackTrace);
    }
  }

  /// Read the locally saved manifest version number
  Future<int> _loadLocalManifestVersion() async {
    try {
      final versionFile = File(path.join(_bundledAppsDir!, 'manifest_version.txt'));
      if (await versionFile.exists()) {
        final content = await versionFile.readAsString();
        return int.tryParse(content.trim()) ?? 0;
      }
    } catch (e) {
      _logger.fine('Failed to read local manifest version: $e');
    }
    return 0;
  }

  /// File (inside `<bundledAppsDir>/<appId>/`) that records the package stamp the sandbox copy of a system built-in app was installed from.
  static const String _packageStampFileName = 'package_stamp.txt';

  /// Cached [_currentPackageStamp]; the running package cannot change during a process lifetime.
  String? _packageStamp;

  /// Identity of the Desktop package that is running: size and modification time of its own executable.
  ///
  /// A fresh install or an upgrade of Desktop replaces that file, so the stamp changes even when the version
  /// number does not. The system built-in apps it ships are then applied to the sandbox once (see [bundledPackageStampChanged]).
  /// Re-opening the same installation keeps the stamp, so nothing is copied again.
  Future<String> _currentPackageStamp() async {
    final cached = _packageStamp;
    if (cached != null) return cached;

    String stamp;
    try {
      final stat = await File(Platform.resolvedExecutable).stat();
      if (stat.type == FileSystemEntityType.notFound) {
        throw const FileSystemException('executable not found');
      }
      stamp = '${stat.size}-${stat.modified.millisecondsSinceEpoch}';
    } catch (e) {
      // The package cannot be identified: use a value that is unique per launch, so the copy shipped in the package is applied (the safe side).
      stamp = 'unknown-${DateTime.now().microsecondsSinceEpoch}';
      _logger.warning('Cannot identify the current install package, this launch will overwrite the sandbox with the bundled apps: $e');
    }
    _packageStamp = stamp;
    return stamp;
  }

  /// Package stamp the sandbox copy of [appId] was last installed from; null when it was never recorded.
  Future<String?> _readInstalledPackageStamp(String appId) async {
    if (_bundledAppsDir == null) return null;
    try {
      final file = File(path.join(_bundledAppsDir!, appId, _packageStampFileName));
      if (!await file.exists()) return null;
      return (await file.readAsString()).trim();
    } catch (e) {
      _logger.fine('Failed to read bundled app package stamp: $appId ($e)');
      return null;
    }
  }

  /// Record that the sandbox copy of [appId] now comes from the package identified by [stamp].
  Future<void> _writeInstalledPackageStamp(String appId, String stamp) async {
    if (_bundledAppsDir == null) return;
    try {
      final appRoot = path.join(_bundledAppsDir!, appId);
      await Directory(appRoot).create(recursive: true);
      await File(path.join(appRoot, _packageStampFileName)).writeAsString(stamp);
    } catch (e) {
      // Not recorded: the app is simply applied from the package again at the next startup.
      _logger.warning('Failed to save bundled app package stamp: $appId ($e)');
    }
  }

  /// Save the manifest version number locally
  Future<void> _saveLocalManifestVersion(int version) async {
    try {
      final versionFile = File(path.join(_bundledAppsDir!, 'manifest_version.txt'));
      await versionFile.writeAsString(version.toString());
    } catch (e) {
      _logger.warning('Failed to save manifest version: $e');
    }
  }

  /// Apps declared in manifest.json use the project assets layout under debug; other apps always read the sandbox.
  bool _usesDebugAssetLayout(String appId) =>
      kDebugMode && _manifestAppIds.contains(appId);

  /// Load the apps in the sandbox `bundled_apps/` that were installed through the Agent Store and are not in the manifest.
  Future<void> _loadSandboxCatalogBundledApps({bool metadataOnly = false}) async {
    if (_bundledAppsDir == null) return;
    final root = Directory(_bundledAppsDir!);
    if (!await root.exists()) return;

    final loadedIds = _bundledApps.map((a) => a.id).toSet();

    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final folderName = path.basename(entity.path);
      if (loadedIds.contains(folderName)) continue;
      // Manifest apps only use assets under debug and do not read the sandbox directory
      if (_usesDebugAssetLayout(folderName)) continue;
      if (!await File(path.join(entity.path, 'app.json')).exists()) continue;

      final info = await _loadCatalogBundledFromDisk(folderName, metadataOnly: metadataOnly);
      if (info == null) continue;
      _bundledApps.add(info);
      loadedIds.add(info.id);
      _logger.info('Sandbox directory app $folderName loaded successfully: ${info.name} v${info.version}');
    }
  }

  /// Load a single built-in app
  Future<AppInfo?> _loadBundledApp(String appId, {bool forceUpdate = false}) async {
    try {
      _logger.fine('Loading app: $appId');

      final platformInfo = _getPlatformInfo();
      if (platformInfo == null) {
        _logger.warning('Unsupported platform');
        return null;
      }

      // All platforms uniformly read the configuration from app.json
      return _loadConfigBasedApp(appId, platformInfo, forceUpdate: forceUpdate);
    } catch (e) {
      _logger.severe('Failed to load app $appId', e);
      return null;
    }
  }

  /// Load the app from the app.json configuration (common to all platforms)
  Future<AppInfo?> _loadConfigBasedApp(String appId, String platformInfo, {bool forceUpdate = false}) async {
    // Read the app configuration
    final configJson = await _loadAssetJson('assets/bin/bundled_apps/$appId/app.json');
    if (configJson == null) {
      _logger.warning('App config not found: $appId');
      return null;
    }

    if (_usesDebugAssetLayout(appId)) {
      final sandboxJson = await _readSandboxBundledAppJson(appId);
      return _buildManifestBundledAppInfoFromAssets(
        appId,
        configJson,
        platformInfo,
        sandboxCatalogJson: sandboxJson,
      );
    }

    // Release: built-in apps updated through the Agent Store follow the sandbox, to avoid being rolled back by assets at startup.
    final existingSandboxJson = await _readSandboxBundledAppJson(appId);
    if (isCatalogInstallSource(existingSandboxJson)) {
      final catalogInfo = await _loadCatalogBundledFromDisk(appId);
      if (catalogInfo != null) {
        final assetVersion = (configJson['version'] as String?)?.trim() ?? '1.0.0';
        final installedVersion = catalogInfo.version?.trim();
        final shouldReplace = bundledAssetInstallNeeded(
          targetExists: true,
          installedVersion: installedVersion,
          assetVersion: assetVersion,
        );
        if (!shouldReplace) {
          _logger.info(
            'App $appId uses the Agent Store sandbox version: v$installedVersion (skipping assets v$assetVersion)',
          );
          return catalogInfo;
        }
        _logger.info(
          'App $appId assets v$assetVersion is newer than the store sandbox v$installedVersion, advancing with the bundled resources',
        );
      } else {
        _logger.warning(
          'App $appId is marked as catalog but the sandbox binary is unavailable, falling back to assets install',
        );
      }
    }

    // Get the platform configuration
    final platforms = configJson['platforms'] as Map<String, dynamic>?;
    if (platforms == null || !platforms.containsKey(platformInfo)) {
      _logger.warning('App $appId does not support platform $platformInfo');
      return null;
    }

    final relativeBinaryPath = platforms[platformInfo] as String;
    final version = configJson['version'] as String? ?? '1.0.0';

    _logger.fine('App $appId: binaryPath=$relativeBinaryPath, version=$version');

    String? installedPath;
    String? iconPath;

    // System built-in apps (manifest `systemApps`, e.g. the desktop pet) follow the package: every installation of the Desktop package
    // applies the copy it ships once, whatever the app version is (the sandbox copy is replaced when it was installed from a different
    // package, or from none that was recorded). All other built-in apps keep the version based rule only: `reinstallFromPackage` stays false.
    final isSystemApp = _systemAppIds.contains(appId);
    String? packageStamp;
    var reinstallFromPackage = false;
    if (isSystemApp) {
      final currentStamp = await _currentPackageStamp();
      final installedPackageStamp = await _readInstalledPackageStamp(appId);
      packageStamp = currentStamp;
      reinstallFromPackage = forceUpdate || bundledPackageStampChanged(installedPackageStamp, currentStamp);
      if (reinstallFromPackage) {
        _logger.fine('System bundled app $appId will update the sandbox with the version shipped in the current install package (package=$currentStamp, installed=$installedPackageStamp)');
      }
    }

    // release mode: install the app into the user data directory (macOS .app bundle, directory-type app, or single-file binary)
    final _BundledInstallOutcome installOutcome;
    if (Platform.isMacOS && relativeBinaryPath.endsWith('.app')) {
      installOutcome = await _installMacOSAppBundle(appId, platformInfo, relativeBinaryPath, configJson, forceUpdate: reinstallFromPackage);
    } else if (relativeBinaryPath.contains('/') && _isDirectoryApp(appId, relativeBinaryPath)) {
      installOutcome = await _installAppDirectory(appId, platformInfo, relativeBinaryPath, configJson, forceUpdate: reinstallFromPackage);
    } else {
      _logger.fine('Installing app $appId in single-file mode (isDir=${_isDirectoryApp(appId, relativeBinaryPath)})');
      installOutcome = await _installBinary(appId, platformInfo, relativeBinaryPath, configJson, forceUpdate: reinstallFromPackage);
    }

    installedPath = installOutcome.path;
    if (installedPath == null) {
      _logger.warning('Failed to install app: $appId');
      return null;
    }

    // When the update is deferred (the old file is in use, the source is missing, etc.), keep the old version metadata on disk,
    // so that the per-app version comparison at the next startup still decides "needs update", thereby retrying automatically;
    // if it were still synced to the new version here, it would cause "the binary is still old but the version is already new" and never retry.
    // For a system app the old package stamp is kept as well, so the stamp comparison retries it too.
    if (installOutcome.updateDeferred) {
      _logger.warning('Bundled app $appId update deferred, keeping old version metadata, will retry on next launch');
    } else if (installOutcome.replacedFromAssets) {
      await _syncManifestBundledAppJsonFromAssets(appId, configJson, followPackage: isSystemApp);
      await _syncManifestBundledIconFromAssets(appId);
      if (packageStamp != null) {
        await _writeInstalledPackageStamp(appId, packageStamp);
      }
    }
    await _deleteLegacyBundledVersionTxt(appId);
    final sandboxIcon = File(path.join(_bundledAppsDir!, appId, 'icon.png'));
    if (await sandboxIcon.exists()) {
      iconPath = sandboxIcon.path;
    }

    // Parse the color
    Color iconColor = Colors.white;
    Color iconBackground = const Color(0xFF667eea);

    if (configJson['iconColor'] != null) {
      iconColor = _parseColor(configJson['iconColor']);
    }
    if (configJson['iconBackground'] != null) {
      iconBackground = _parseColor(configJson['iconBackground']);
    }

    // Release: display metadata prefers the sandbox app.json (which contains chineseAlias etc. after a store update), falling back to assets when missing.
    final sandboxJson = await _readSandboxBundledAppJson(appId);
    final fromCatalog =
        sandboxJson != null && sandboxJson['installSource'] == 'catalog';
    final displayVersion = (await _readSandboxBundledAppVersion(appId)) ?? version;
    final displayName = _optionalTrimmedString(sandboxJson?['name']) ??
        (configJson['name'] as String?) ??
        appId;

    return AppInfo(
      id: configJson['id'] as String? ?? appId,
      name: displayName,
      iconColor: iconColor,
      iconBackground: iconBackground,
      imagePath: iconPath,
      isExternal: true,
      externalPath: installedPath,
      isBuiltIn: true,
      isSystemBuiltIn: _systemAppIds.contains(appId),
      isCatalogBundled: fromCatalog,
      version: displayVersion,
      description: _optionalTrimmedString(sandboxJson?['description']) ??
          (configJson['description'] as String?),
      chineseDescription: _optionalTrimmedString(sandboxJson?['chineseDescription']) ??
          _optionalTrimmedString(configJson['chineseDescription']),
      englishDescription: _optionalTrimmedString(sandboxJson?['englishDescription']) ??
          _optionalTrimmedString(configJson['englishDescription']),
      chineseAlias: _optionalTrimmedString(sandboxJson?['chineseAlias']) ??
          _optionalTrimmedString(configJson['chineseAlias']),
      appKitBundleId: _optionalTrimmedString(sandboxJson?['appKitBundleId']) ??
          _optionalTrimmedString(configJson['appKitBundleId']),
      catalogAppId: fromCatalog
          ? sandboxJson![AppsCatalogLegacyIdBindings.kCatalogAppIdKey] as String?
          : null,
      catalogAppIdDebug: fromCatalog
          ? sandboxJson![AppsCatalogLegacyIdBindings.kCatalogAppIdDebugKey] as String?
          : null,
      defaultSize: Size(
        (configJson['defaultWidth'] as num?)?.toDouble() ?? 800,
        (configJson['defaultHeight'] as num?)?.toDouble() ?? 600,
      ),
      minSize: Size(
        (configJson['minWidth'] as num?)?.toDouble() ?? 400,
        (configJson['minHeight'] as num?)?.toDouble() ?? 300,
      ),
    );
  }

  /// Reload built-in apps from disk (full initialization, including the manifest sync).
  Future<void> reloadFromDisk() => _loadBundledApps();

  /// Only re-read the metadata (version/name, etc.) of apps installed through the Agent Store in the sandbox, without going through the manifest install flow again.
  Future<void> reloadSandboxMetadataFromDisk() async {
    if (_bundledAppsDir == null) return;

    for (var i = 0; i < _bundledApps.length; i++) {
      final app = _bundledApps[i];
      if (!app.isCatalogBundled) continue;
      final info = await _loadCatalogBundledFromDisk(app.id, metadataOnly: true);
      if (info != null) {
        _bundledApps[i] = info;
      }
    }

    await _loadSandboxCatalogBundledApps(metadataOnly: true);
    _publishApps();
  }

  /// Under debug, **manifest built-in** apps: the binary comes from `assets/bin/bundled_apps`.
  /// Bilingual display fields (chineseAlias / description) take the sandbox store metadata first, falling back to assets when missing.
  Future<AppInfo?> _buildManifestBundledAppInfoFromAssets(
    String appId,
    Map<String, dynamic> configJson,
    String platformInfo, {
    Map<String, dynamic>? sandboxCatalogJson,
  }) async {
    final platforms = configJson['platforms'] as Map<String, dynamic>?;
    if (platforms == null || !platforms.containsKey(platformInfo)) {
      _logger.warning('[DEBUG] App $appId does not support platform $platformInfo');
      return null;
    }

    final relativeBinaryPath = platforms[platformInfo] as String;
    final assetPaths = await _resolveManifestBundledAssetPaths(appId, relativeBinaryPath);
    if (assetPaths == null) {
      _logger.warning('[DEBUG] Binary not found in the project directory: assets/bin/bundled_apps/$appId/$relativeBinaryPath');
      return null;
    }
    _logger.info('[DEBUG] App $appId uses assets: ${assetPaths.binaryPath}');

    Color iconColor = Colors.white;
    Color iconBackground = const Color(0xFF667eea);
    if (configJson['iconColor'] != null) {
      iconColor = _parseColor(configJson['iconColor']);
    }
    if (configJson['iconBackground'] != null) {
      iconBackground = _parseColor(configJson['iconBackground']);
    }

    final fromCatalog =
        sandboxCatalogJson != null && sandboxCatalogJson['installSource'] == 'catalog';

    return AppInfo(
      id: configJson['id'] as String? ?? appId,
      name: configJson['name'] as String? ?? appId,
      iconColor: iconColor,
      iconBackground: iconBackground,
      imagePath: assetPaths.iconPath,
      isExternal: true,
      externalPath: assetPaths.binaryPath,
      isBuiltIn: true,
      isSystemBuiltIn: _systemAppIds.contains(appId),
      isCatalogBundled: fromCatalog,
      version: _optionalTrimmedString(sandboxCatalogJson?['version']) ??
          (configJson['version'] as String?) ??
          '1.0.0',
      description: configJson['description'] as String?,
      chineseDescription: _optionalTrimmedString(sandboxCatalogJson?['chineseDescription']) ??
          _optionalTrimmedString(configJson['chineseDescription']),
      englishDescription: _optionalTrimmedString(sandboxCatalogJson?['englishDescription']) ??
          _optionalTrimmedString(configJson['englishDescription']),
      chineseAlias: _optionalTrimmedString(sandboxCatalogJson?['chineseAlias']) ??
          _optionalTrimmedString(configJson['chineseAlias']),
      appKitBundleId:
          _optionalTrimmedString(sandboxCatalogJson?['appKitBundleId']) ??
              _optionalTrimmedString(configJson['appKitBundleId']),
      catalogAppId: fromCatalog
          ? sandboxCatalogJson[AppsCatalogLegacyIdBindings.kCatalogAppIdKey] as String?
          : null,
      catalogAppIdDebug: fromCatalog
          ? sandboxCatalogJson[AppsCatalogLegacyIdBindings.kCatalogAppIdDebugKey] as String?
          : null,
      defaultSize: Size(
        (configJson['defaultWidth'] as num?)?.toDouble() ?? 800,
        (configJson['defaultHeight'] as num?)?.toDouble() ?? 600,
      ),
      minSize: Size(
        (configJson['minWidth'] as num?)?.toDouble() ?? 400,
        (configJson['minHeight'] as num?)?.toDouble() ?? 300,
      ),
    );
  }
  
  /// Under debug, manifest built-in apps: the binary and icon always point to the project `assets/bin/bundled_apps`.
  Future<({String binaryPath, String? iconPath})?> _resolveManifestBundledAssetPaths(
    String appId,
    String relativeBinaryPath,
  ) async {
    final devBinaryPath = _findDevAssetPath('assets/bin/bundled_apps/$appId/$relativeBinaryPath');
    if (devBinaryPath == null) return null;
    if (!await File(devBinaryPath).exists() && !await Directory(devBinaryPath).exists()) {
      return null;
    }
    if (Platform.isMacOS && devBinaryPath.endsWith('.app')) {
      await Process.run('xattr', ['-cr', devBinaryPath]);
    }
    String? iconPath;
    final devIconPath = _findDevAssetPath('assets/bin/bundled_apps/$appId/icon.png');
    if (devIconPath != null && await File(devIconPath).exists()) {
      iconPath = devIconPath;
    }
    return (binaryPath: devBinaryPath, iconPath: iconPath);
  }

  /// Determine whether it is a directory-type app (the directory containing the exe/binary also contains other required files)
  bool _isDirectoryApp(String appId, String relativeBinaryPath) {
    // relativeBinaryPath looks like "windows-x64/Chat/Chat.exe"
    // Check whether the directory containing the exe in the development environment contains other files (DLLs, data, etc.)
    final binaryDir = path.dirname(relativeBinaryPath); // "windows-x64/Chat"
    final devDirPath = _findDevAssetPath('assets/bin/bundled_apps/$appId/$binaryDir');
    if (devDirPath != null && Directory(devDirPath).existsSync()) {
      final entries = Directory(devDirPath).listSync();
      // The directory has more than 1 entry (not just the exe itself), indicating a directory-type app
      return entries.length > 1;
    }
    return false;
  }

  /// Install a directory-type app (Windows/Linux Flutter apps, etc.; the whole directory needs to be copied)
  Future<_BundledInstallOutcome> _installAppDirectory(
    String appId,
    String platformInfo,
    String relativeBinaryPath,
    Map<String, dynamic> assetAppJson, {
    bool forceUpdate = false,
  }) async {
    final version = (assetAppJson['version'] as String?)?.trim() ?? '1.0.0';
    // relativeBinaryPath: "windows-x64/Chat/Chat.exe"
    final binaryName = path.basename(relativeBinaryPath); // "Chat.exe"
    final relativeDir = path.dirname(relativeBinaryPath); // "windows-x64/Chat"
    final dirName = path.basename(relativeDir); // "Chat"
    final targetDir = path.join(_bundledAppsDir!, appId, platformInfo, dirName);
    final targetPath = path.join(targetDir, binaryName);

    final targetFile = File(targetPath);
    final sandboxJson = await _readSandboxBundledAppJson(appId);
    final needsUpdate = forceUpdate || bundledAssetInstallNeeded(
      targetExists: await targetFile.exists(),
      installedVersion: sandboxJson?['version']?.toString(),
      assetVersion: version,
    );

    if (needsUpdate) {
      _logger.info('Installing directory-type app: $appId ($version)');

      final sourceAssetDir = 'assets/bin/bundled_apps/$appId/$relativeDir';
      final sourceDirPath = _findDevAssetPath(sourceAssetDir);

      if (sourceDirPath == null || !await Directory(sourceDirPath).exists()) {
        _logger.warning('App directory not found: $sourceAssetDir (resolved=$sourceDirPath), keeping the old version to retry later');
        final exists = await File(targetPath).exists();
        return (path: exists ? targetPath : null, updateDeferred: true, replacedFromAssets: false);
      }

      _logger.fine('Source directory: $sourceDirPath -> target: $targetDir');

      // If the target already exists, delete it first to make sure the update is clean
      final targetDirObj = Directory(targetDir);
      if (await targetDirObj.exists()) {
        try {
          await targetDirObj.delete(recursive: true);
        } catch (e) {
          _logger.warning('Failed to delete old directory (files may be in use), keeping the old version to retry next time: $targetDir, $e');
          // When the file is in use, skip the update, keep the existing version and leave it for the next retry
          final exists = await File(targetPath).exists();
          return (path: exists ? targetPath : null, updateDeferred: true, replacedFromAssets: false);
        }
      }

      // Copy the whole app directory
      try {
        await _copyDirectory(Directory(sourceDirPath), targetDirObj);

        // Set execute permission (Unix systems)
        if (!Platform.isWindows) {
          await Process.run('chmod', ['+x', targetPath]);
        }

        _logger.info('Directory-type app installed: $targetDir');
      } catch (e) {
        _logger.severe('Failed to copy app directory: $e');
        final exists = await File(targetPath).exists();
        return (path: exists ? targetPath : null, updateDeferred: true, replacedFromAssets: false);
      }
      return (path: targetPath, updateDeferred: false, replacedFromAssets: true);
    }

    _logger.fine('App is already up to date: $appId v$version');
    return (path: targetPath, updateDeferred: false, replacedFromAssets: false);
  }

  /// macOS: install the .app bundle to the user directory
  Future<_BundledInstallOutcome> _installMacOSAppBundle(
    String appId,
    String platformInfo,
    String relativeAppPath,
    Map<String, dynamic> assetAppJson, {
    bool forceUpdate = false,
  }) async {
    final version = (assetAppJson['version'] as String?)?.trim() ?? '1.0.0';
    final appName = path.basename(relativeAppPath);
    final targetDir = path.join(_bundledAppsDir!, appId, platformInfo);
    final targetAppPath = path.join(targetDir, appName);

    final sandboxJson = await _readSandboxBundledAppJson(appId);
    final needsUpdate = forceUpdate || bundledAssetInstallNeeded(
      targetExists: await Directory(targetAppPath).exists(),
      installedVersion: sandboxJson?['version']?.toString(),
      assetVersion: version,
    );

    if (needsUpdate) {
      _logger.info('Installing macOS .app bundle: $appId ($version)');

      // Find the source .app bundle path
      final sourcePath = _findDevAssetPath('assets/bin/bundled_apps/$appId/$relativeAppPath');
      if (sourcePath == null || !await Directory(sourcePath).exists()) {
        _logger.warning('.app bundle source not found: $relativeAppPath, keeping the old version to retry later');
        final exists = await Directory(targetAppPath).exists();
        return (path: exists ? targetAppPath : null, updateDeferred: true, replacedFromAssets: false);
      }

      // If the target already exists, delete it first
      final targetAppDir = Directory(targetAppPath);
      if (await targetAppDir.exists()) {
        try {
          await targetAppDir.delete(recursive: true);
        } catch (e) {
          _logger.warning('Failed to delete old .app bundle (may be in use), keeping the old version to retry next time: $targetAppPath, $e');
          return (path: targetAppPath, updateDeferred: true, replacedFromAssets: false);
        }
      }

      // Create the target directory
      await Directory(targetDir).create(recursive: true);

      // Copy the .app bundle with ditto (preserving symlinks, permissions and code signature)
      try {
        final dittoResult = await Process.run('ditto', [sourcePath, targetAppPath]);
        if (dittoResult.exitCode != 0) {
          _logger.severe('ditto copy failed: ${dittoResult.stderr}');
          final exists = await Directory(targetAppPath).exists();
          return (path: exists ? targetAppPath : null, updateDeferred: true, replacedFromAssets: false);
        }

        // Clear all extended attributes (quarantine + provenance) to prevent Gatekeeper from blocking the run
        await Process.run('xattr', ['-cr', targetAppPath]);
        _logger.info('macOS .app bundle installed: $targetAppPath');
      } catch (e) {
        _logger.severe('Failed to copy .app bundle', e);
        final exists = await Directory(targetAppPath).exists();
        return (path: exists ? targetAppPath : null, updateDeferred: true, replacedFromAssets: false);
      }
      return (path: targetAppPath, updateDeferred: false, replacedFromAssets: true);
    }

    _logger.fine('macOS app is already up to date: $appId v$version');
    return (path: targetAppPath, updateDeferred: false, replacedFromAssets: false);
  }

  /// Install the binary to the user directory
  Future<_BundledInstallOutcome> _installBinary(
    String appId,
    String platformInfo,
    String relativeBinaryPath,
    Map<String, dynamic> assetAppJson, {
    bool forceUpdate = false,
  }) async {
    final version = (assetAppJson['version'] as String?)?.trim() ?? '1.0.0';
    final binaryName = path.basename(relativeBinaryPath);
    final targetDir = path.join(_bundledAppsDir!, appId, platformInfo);
    final targetPath = path.join(targetDir, binaryName);

    final sandboxJson = await _readSandboxBundledAppJson(appId);
    final needsUpdate = forceUpdate || bundledAssetInstallNeeded(
      targetExists: await File(targetPath).exists(),
      installedVersion: sandboxJson?['version']?.toString(),
      assetVersion: version,
    );

    if (needsUpdate) {
      _logger.info('Installing binary: $appId ($version)');

      // Create the target directory
      await Directory(targetDir).create(recursive: true);

      // Copy the binary from assets
      try {
        final assetPath = 'assets/bin/bundled_apps/$appId/$relativeBinaryPath';
        final binaryData = await rootBundle.load(assetPath);
        await File(targetPath).writeAsBytes(binaryData.buffer.asUint8List());

        if (!Platform.isWindows) {
          await Process.run('chmod', ['+x', targetPath]);
        }

        _logger.info('Binary installed: $targetPath');
      } catch (e) {
        _logger.fine('Copy from rootBundle failed: $e');

        // Try to copy from the development environment path
        final devPath = _findDevAssetPath('assets/bin/bundled_apps/$appId/$relativeBinaryPath');
        if (devPath != null && await File(devPath).exists()) {
          try {
            await File(devPath).copy(targetPath);
            if (!Platform.isWindows) {
              await Process.run('chmod', ['+x', targetPath]);
            }
            _logger.info('Copied from the dev environment: $targetPath');
          } catch (copyError) {
            _logger.warning('Failed to copy binary (file may be in use), keeping the old version to retry next time: $copyError');
            final exists = await File(targetPath).exists();
            return (path: exists ? targetPath : null, updateDeferred: true, replacedFromAssets: false);
          }
        } else {
          // Source does not exist: if an old version is already on disk, keep it and leave it for a retry, otherwise unavailable
          if (await File(targetPath).exists()) {
            _logger.warning('Binary source not found, keeping the installed old version to retry later: $targetPath');
            return (path: targetPath, updateDeferred: true, replacedFromAssets: false);
          }
          return (path: null, updateDeferred: true, replacedFromAssets: false);
        }
      }
      return (path: targetPath, updateDeferred: false, replacedFromAssets: true);
    }

    _logger.fine('App is already up to date: $appId v$version');
    return (path: targetPath, updateDeferred: false, replacedFromAssets: false);
  }

  /// Sync `assets/bin/bundled_apps/{appId}/app.json` into the sandbox.
  ///
  /// Do not overwrite when the sandbox version >= assets. Written when the sandbox is older; a catalog install only advances
  /// `version` and keeps the store metadata (catalogAppId / description, etc.).
  ///
  /// [followPackage] (system built-in apps only) is for an app that was just replaced from the package whatever the version numbers
  /// are: the metadata then follows the package too, so a same-version reinstall does not keep stale descriptions / platform paths,
  /// and an unreadable sandbox `app.json` is rewritten instead of skipped.
  Future<void> _syncManifestBundledAppJsonFromAssets(
    String appId,
    Map<String, dynamic> assetConfigJson, {
    bool followPackage = false,
  }) async {
    if (_bundledAppsDir == null) return;
    final f = File(path.join(_bundledAppsDir!, appId, 'app.json'));
    if (await f.exists()) {
      try {
        final cur = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        final installed = cur['version']?.toString().trim();
        final asset = (assetConfigJson['version'] as String?)?.trim() ?? '';
        if (!followPackage &&
            installed != null &&
            installed.isNotEmpty &&
            compareBundledAppVersions(installed, asset) >= 0) {
          return;
        }
        if (isCatalogInstallSource(cur)) {
          // Users upgraded via the store: shallow merge, assets override fields with the same name, sandbox-only fields are kept
          // (installSource / catalogAppId / catalogAppIdDebug / appKitBundleId and other sandbox-only fields are kept automatically)
          final merged = <String, dynamic>{...cur, ...assetConfigJson};
          await _writeSandboxBundledAppJson(appId, merged);
          return;
        }
      } catch (e) {
        if (!followPackage) {
          _logger.warning('Failed to read sandbox app.json, skipping assets override: $appId ($e)');
          return;
        }
        _logger.warning('Failed to read sandbox app.json, rewriting from assets: $appId ($e)');
      }
    }
    await _writeSandboxBundledAppJson(appId, assetConfigJson);
  }

  /// Write `assets/bin/bundled_apps/{appId}/icon.png` into the sandbox (not overwritten when it is a store catalog app that already has an icon)
  Future<void> _syncManifestBundledIconFromAssets(String appId) async {
    if (_bundledAppsDir == null) return;
    final appRoot = path.join(_bundledAppsDir!, appId);
    final iconFile = File(path.join(appRoot, 'icon.png'));
    final marker = File(path.join(appRoot, 'app.json'));
    if (await marker.exists()) {
      try {
        final cur = jsonDecode(await marker.readAsString()) as Map<String, dynamic>;
        if (isCatalogInstallSource(cur) && await iconFile.exists()) return;
      } catch (_) {
        // If it is corrupt, continue trying to write the icon
      }
    }
    await Directory(appRoot).create(recursive: true);
    try {
      final iconAssetPath = 'assets/bin/bundled_apps/$appId/icon.png';
      final iconData = await rootBundle.load(iconAssetPath);
      await iconFile.writeAsBytes(iconData.buffer.asUint8List());
    } catch (e) {
      _logger.fine('rootBundle icon load failed: $appId ($e), trying the file system');
      final devIconPath = _findDevAssetPath('assets/bin/bundled_apps/$appId/icon.png');
      if (devIconPath != null && await File(devIconPath).exists()) {
        await File(devIconPath).copy(iconFile.path);
      }
    }
  }

  Future<Map<String, dynamic>?> _readSandboxBundledAppJson(String appId) async {
    if (_bundledAppsDir == null) return null;
    final f = File(path.join(_bundledAppsDir!, appId, 'app.json'));
    if (!await f.exists()) return null;
    try {
      return jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readSandboxBundledAppVersion(String appId) async {
    final j = await _readSandboxBundledAppJson(appId);
    return j?['version']?.toString().trim();
  }

  Future<void> _writeSandboxBundledAppJson(String appId, Map<String, dynamic> configJson) async {
    if (_bundledAppsDir == null) return;
    final appRoot = path.join(_bundledAppsDir!, appId);
    await Directory(appRoot).create(recursive: true);
    await File(path.join(appRoot, 'app.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert(configJson),
    );
  }

  Future<void> _deleteLegacyBundledVersionTxt(String appId) async {
    if (_bundledAppsDir == null) return;
    final vf = File(path.join(_bundledAppsDir!, appId, 'version.txt'));
    if (await vf.exists()) {
      try {
        await vf.delete();
      } catch (_) {}
    }
  }

  Future<void> _pruneBundledLegacyVersionTxt() async {
    if (_bundledAppsDir == null) return;
    final root = Directory(_bundledAppsDir!);
    if (!await root.exists()) return;
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = path.basename(entity.path);
      if (name == 'icons') continue;
      await _deleteLegacyBundledVersionTxt(name);
    }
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
      } else if (entity is Link) {
        final target = await entity.target();
        await Link(newPath).create(target);
      }
    }
  }

  /// Load a JSON file from assets
  Future<Map<String, dynamic>?> _loadAssetJson(String assetPath) async {
    try {
      final jsonString = await rootBundle.loadString(assetPath);
      return jsonDecode(jsonString) as Map<String, dynamic>;
    } catch (e) {
      _logger.fine('rootBundle load failed: $assetPath ($e), trying the file system');
      final devPath = _findDevAssetPath(assetPath);
      if (devPath != null) {
        final file = File(devPath);
        if (await file.exists()) {
          final content = await file.readAsString();
          _logger.fine('Loaded from the file system: $devPath');
          return jsonDecode(content) as Map<String, dynamic>;
        }
        _logger.warning('File system path exists but the file does not: $devPath');
      }
      _logger.warning('Cannot load JSON: $assetPath');
      return null;
    }
  }

  /// Find the asset path (supports the development environment and the Release packaged environment)
  String? _findDevAssetPath(String assetPath) {
    final executableDir = path.dirname(Platform.resolvedExecutable);

    if (assetPath.startsWith('assets/bin/')) {
      final relativePath = assetPath.substring('assets/'.length); // "bin/bundled_apps/xxx"

      // macOS Release: .app/Contents/Resources/bin/
      if (Platform.isMacOS) {
        final bundlePath = path.normalize(
          path.join(executableDir, '..', 'Resources', relativePath),
        );
        if (File(bundlePath).existsSync() || Directory(bundlePath).existsSync()) {
          return bundlePath;
        }
      }

      // Windows/Linux Release: data/bin/ in the directory containing the exe
      if (Platform.isWindows || Platform.isLinux) {
        final dataBinPath = path.normalize(
          path.join(executableDir, 'data', relativePath),
        );
        if (File(dataBinPath).existsSync() || Directory(dataBinPath).existsSync()) {
          return dataBinPath;
        }
      }
    }

    // Development environment: locate the project root through pubspec.yaml
    final startDirs = [
      Directory.current.path,
      executableDir,
      path.normalize(path.join(executableDir, '..', '..', '..', '..', '..', '..', '..')),
    ];

    for (final startDir in startDirs) {
      final projectRoot = _findProjectRoot(startDir);
      if (projectRoot != null) {
        final fullPath = path.join(projectRoot, assetPath);
        if (File(fullPath).existsSync()) {
          return fullPath;
        }
        if (Directory(fullPath).existsSync()) {
          return fullPath;
        }
      }
    }

    // Fallback: join directly from cwd and its parent directories (covering the multi-project workspace scenario)
    final cwdPath = Directory.current.path;
    final fallbackPaths = [
      path.join(cwdPath, assetPath),
      path.join(cwdPath, '..', assetPath),
      path.join(cwdPath, '..', '..', assetPath),
    ];

    // Multi-project workspace: cwd may be the parent directory, so its subdirectories need to be searched
    try {
      final cwdDir = Directory(cwdPath);
      if (cwdDir.existsSync()) {
        for (final entity in cwdDir.listSync().whereType<Directory>()) {
          final pubspec = File(path.join(entity.path, 'pubspec.yaml'));
          if (pubspec.existsSync()) {
            fallbackPaths.add(path.join(entity.path, assetPath));
          }
        }
      }
    } catch (_) {}

    // Also scan subdirectories of executableDir (covering the scenario where the exe is in a non-standard location)
    fallbackPaths.add(path.join(executableDir, assetPath));
    fallbackPaths.add(path.join(executableDir, '..', assetPath));

    for (final p in fallbackPaths) {
      final normalized = path.normalize(p);
      if (File(normalized).existsSync() || Directory(normalized).existsSync()) {
        return normalized;
      }
    }

    _logger.warning('_findDevAssetPath not found: $assetPath (cwd=$cwdPath, exe=$executableDir)');
    return null;
  }

  /// Find the project root directory
  String? _findProjectRoot(String startDir) {
    var current = Directory(startDir);

    for (int i = 0; i < 10; i++) {
      final pubspec = File(path.join(current.path, 'pubspec.yaml'));
      if (pubspec.existsSync()) {
        return current.path;
      }

      final parent = current.parent;
      if (parent.path == current.path) {
        break;
      }
      current = parent;
    }

    return null;
  }

  /// Get the platform information
  String? _getPlatformInfo() {
    String os;
    String arch;

    if (Platform.isMacOS) {
      os = 'darwin';
    } else if (Platform.isLinux) {
      os = 'linux';
    } else if (Platform.isWindows) {
      os = 'windows';
    } else {
      _logger.warning('Unsupported operating system: ${Platform.operatingSystem}');
      return null;
    }

    final version = Platform.version;
    if (version.contains('arm64') || version.contains('aarch64')) {
      arch = 'arm64';
    } else if (version.contains('arm')) {
      arch = 'arm';
    } else if (version.contains('x64') || version.contains('x86_64')) {
      arch = 'x64';
    } else {
      _logger.warning('Cannot determine CPU architecture, defaulting to x64');
      arch = 'x64';
    }

    return '$os-$arch';
  }

  /// Parse the color string
  Color _parseColor(dynamic colorValue) {
    if (colorValue is int) {
      return Color(colorValue);
    }
    if (colorValue is String) {
      String hex = colorValue.replaceAll('#', '');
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

  Future<void> _adhocDeepResignMacAppBundle(String appBundlePath) async {
    if (!Platform.isMacOS || !appBundlePath.endsWith('.app')) return;
    final r = await Process.run('codesign', [
      '--sign', '-',
      '--force',
      '--deep',
      appBundlePath,
    ]);
    if (r.exitCode != 0) {
      _logger.warning('Directory app ad hoc re-sign failed: ${r.stderr}');
      return;
    }
    _logger.fine('Directory app ad hoc re-sign completed: $appBundlePath');
  }

  bool isManifestBundledId(String appId) => _manifestAppIds.contains(appId);

  /// Order of the built-in app ids declared in manifest.json (consistent with [isManifestBundledId])
  List<String> get manifestBundledAppIdsOrder => List.unmodifiable(_manifestAppIdsOrdered);

  /// Arrange [_bundledApps] as: manifest built-ins (in manifest order) first, the other directory-type built-ins after
  void _reorderBundledAppsManifestFirst() {
    if (_bundledApps.isEmpty) return;
    final manifestApps = <AppInfo>[];
    for (final id in _manifestAppIdsOrdered) {
      for (final a in _bundledApps) {
        if (a.id == id) {
          manifestApps.add(a);
          break;
        }
      }
    }
    final nonManifest = _bundledApps.where((a) => !_manifestAppIds.contains(a.id)).toList();
    _bundledApps
      ..clear()
      ..addAll(manifestApps)
      ..addAll(nonManifest);
  }

  Future<bool> hasCatalogBundledLayout(String appId) async {
    if (_bundledAppsDir == null) return false;
    if (_manifestAppIds.contains(appId)) return false;
    return File(path.join(_bundledAppsDir!, appId, 'app.json')).exists();
  }

  /// Root path of the bundled directory layout after a store update (containing `app.json`).
  Future<String?> resolveLayoutRoot(String appId) async {
    if (_bundledAppsDir == null) {
      await initialize();
    }
    if (_bundledAppsDir == null) return null;
    final root = path.join(_bundledAppsDir!, appId);
    if (await File(path.join(root, 'app.json')).exists()) return root;
    return null;
  }

  /// Manifest built-in app icon: sandbox `icon.png`, falling back to the bundled `assets/bin/bundled_apps/{id}/icon.png`.
  Future<String?> resolveManifestIconPath(String appId) async {
    final id = appId.trim();
    if (id.isEmpty) return null;
    if (_bundledAppsDir == null) {
      await initialize();
    }
    if (_bundledAppsDir != null) {
      final sandboxIcon = File(path.join(_bundledAppsDir!, id, 'icon.png'));
      if (await sandboxIcon.exists()) return sandboxIcon.path;
    }
    if (!_manifestAppIds.contains(id)) return null;
    return _findDevAssetPath('assets/bin/bundled_apps/$id/icon.png');
  }

  /// Install from the app catalog into `bundled_apps/{appId}/` (only **manifest built-in** apps are updated through the store; the full `app.json`)
  ///
  /// Non-manifest store apps are installed into `installed_apps/` by [InstalledAppService.installFromApplicationCatalog].
  ///
  /// [onProgress] is the overall `0..1`; [waitWhilePaused] is called between download chunks and before key steps, and can block until resumed.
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
    if (_bundledAppsDir == null) {
      await initialize();
    }

    try {
      final result = await downloadAndInstallCatalogLayout(
        logger: _logger,
        installParentDir: _bundledAppsDir!,
        apiBaseUrl: baseUrl,
        appId: appId,
        catalogStorageFolder: catalogStorageFolder,
        localInstallId: localInstallId,
        installSource: 'catalog',
        onProgress: onProgress,
        waitWhilePaused: waitWhilePaused,
        overwriteExisting: overwriteExisting,
        catalogTransactionsDataDir: catalogTransactionsDataDir,
        installParentKind: CatalogInstallParentKind.bundledApps,
        previousAppInfoForRollback: previousAppInfoForRollback,
        onBeforeDirectorySwap: onBeforeDirectorySwap,
      );
      if (result == null) return null;

      await refreshCatalogBundledEntry(
        result.resolvedId,
        orderHintAppId: localInstallId,
      );
      for (final a in _bundledApps) {
        if (a.id == result.resolvedId) {
          return a;
        }
      }
      final reloaded = await _loadCatalogBundledFromDisk(result.resolvedId);
      if (reloaded != null) {
        await refreshCatalogBundledEntry(
          result.resolvedId,
          orderHintAppId: localInstallId,
        );
        for (final a in _bundledApps) {
          if (a.id == result.resolvedId) return a;
        }
        return reloaded;
      }
      return null;
    } catch (e, st) {
      _logger.severe('App directory install failed', e, st);
      return null;
    }
  }

  Future<bool> uninstallCatalogBundled(String appId) async {
    if (_bundledAppsDir == null) return false;
    if (_manifestAppIds.contains(appId)) return false;
    final marker = File(path.join(_bundledAppsDir!, appId, 'app.json'));
    if (!await marker.exists()) return false;

    _bundledApps.removeWhere((a) => a.id == appId && a.isCatalogBundled);
    try {
      final root = Directory(path.join(_bundledAppsDir!, appId));
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    } catch (e) {
      _logger.warning('Failed to uninstall directory app: $e');
      return false;
    }
    _publishApps();
    return true;
  }

  Future<bool> updateCatalogBundledDescription(String appId, String description) async {
    if (_bundledAppsDir == null) return false;
    final file = File(path.join(_bundledAppsDir!, appId, 'app.json'));
    if (!await file.exists()) return false;
    try {
      final map = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      map['description'] = description;
      await file.writeAsString(const JsonEncoder.withIndent('  ').convert(map));
      await refreshCatalogBundledEntry(appId);
      return true;
    } catch (e) {
      _logger.warning('Failed to update directory app description: $e');
      return false;
    }
  }

  Future<void> refreshCatalogBundledEntry(
    String appId, {
    bool metadataOnly = false,
    String? orderHintAppId,
  }) async {
    var insertIndex = _bundledApps.indexWhere((a) => a.id == appId);
    _bundledApps.removeWhere((a) => a.id == appId);
    final info = await _loadCatalogBundledFromDisk(appId, metadataOnly: metadataOnly);
    if (info != null) {
      if (insertIndex < 0) {
        var hint = _reinstallOrderHints.remove(appId);
        if (hint == null && orderHintAppId != null) {
          hint = _reinstallOrderHints.remove(orderHintAppId);
        }
        if (hint != null) insertIndex = hint;
      }
      if (insertIndex >= 0) {
        _bundledApps.insert(insertIndex.clamp(0, _bundledApps.length), info);
      } else {
        _bundledApps.add(info);
      }
      _reorderBundledAppsManifestFirst();
    }
    _publishApps();
  }

  Future<AppInfo?> _loadCatalogBundledFromDisk(String appId, {bool metadataOnly = false}) async {
    if (_bundledAppsDir == null) return null;
    final root = path.join(_bundledAppsDir!, appId);
    final configFile = File(path.join(root, 'app.json'));
    if (!await configFile.exists()) return null;

    try {
      final configJson = jsonDecode(await configFile.readAsString()) as Map<String, dynamic>;
      final platformInfo = _getPlatformInfo();
      if (platformInfo == null) return null;

      if (_usesDebugAssetLayout(appId) && !isCatalogInstallSource(configJson)) {
        final assetConfig = await _loadAssetJson('assets/bin/bundled_apps/$appId/app.json');
        if (assetConfig == null) return null;
        return _buildManifestBundledAppInfoFromAssets(
          appId,
          assetConfig,
          platformInfo,
          sandboxCatalogJson: configJson,
        );
      }

      final platforms = configJson['platforms'] as Map<String, dynamic>?;
      if (platforms == null || !platforms.containsKey(platformInfo)) {
        _logger.warning('Directory app $appId does not support the current platform');
        return null;
      }

      final relativeBinaryPath = platforms[platformInfo] as String;
      final version = configJson['version']?.toString() ?? '1.0.0';
      final installedPath = path.join(root, relativeBinaryPath);
      final exists = await File(installedPath).exists() || await Directory(installedPath).exists();
      if (!exists) {
        _logger.warning('Directory app $appId is missing its binary: $installedPath');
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
            _logger.fine('Directory app signature verification failed, trying ad hoc re-sign: $installedPath');
            await _adhocDeepResignMacAppBundle(installedPath);
          }
        }
      }

      String? iconPath;
      final diskIcon = File(path.join(root, 'icon.png'));
      if (await diskIcon.exists()) {
        iconPath = diskIcon.path;
      }

      Color iconColor = Colors.white;
      Color iconBackground = const Color(0xFF667eea);
      if (configJson['iconColor'] != null) {
        iconColor = _parseColor(configJson['iconColor']);
      }
      if (configJson['iconBackground'] != null) {
        iconBackground = _parseColor(configJson['iconBackground']);
      }

      return AppInfo(
        id: configJson['id'] as String? ?? appId,
        name: configJson['name'] as String? ?? appId,
        iconColor: iconColor,
        iconBackground: iconBackground,
        imagePath: iconPath,
        isExternal: true,
        externalPath: installedPath,
        isBuiltIn: _manifestAppIds.contains(appId),
        isCatalogBundled: true,
        version: version,
        description: configJson['description'] as String?,
        chineseDescription: _optionalTrimmedString(configJson['chineseDescription']),
        englishDescription: _optionalTrimmedString(configJson['englishDescription']),
        chineseAlias: _optionalTrimmedString(configJson['chineseAlias']),
        appKitBundleId: _optionalTrimmedString(configJson['appKitBundleId']),
        catalogAppId:
            configJson[AppsCatalogLegacyIdBindings.kCatalogAppIdKey] as String?,
        catalogAppIdDebug: configJson[AppsCatalogLegacyIdBindings
            .kCatalogAppIdDebugKey] as String?,
        installerDeliveryKind: _optionalTrimmedString(
          configJson['installerDeliveryKind'],
        ),
        defaultSize: Size(
          (configJson['defaultWidth'] as num?)?.toDouble() ?? 800,
          (configJson['defaultHeight'] as num?)?.toDouble() ?? 600,
        ),
        minSize: Size(
          (configJson['minWidth'] as num?)?.toDouble() ?? 400,
          (configJson['minHeight'] as num?)?.toDouble() ?? 300,
        ),
      );
    } catch (e, st) {
      _logger.warning('Failed to parse directory app $appId', e, st);
      return null;
    }
  }

  /// Whether [absolutePath] is under the `bundled_apps/` sandbox root directory managed by this service (Release install layout).
  bool isPathUnderBundledAppsRoot(String absolutePath) {
    final root = _bundledAppsDir;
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

  /// Whether [launchBundledApp] should be used to launch (sandbox `bundled_apps/` or the project/package `bin/bundled_apps/`).
  bool shouldLaunchViaBundledLauncher(String absolutePath) {
    if (isPathUnderBundledAppsRoot(absolutePath)) return true;
    final parts = path.split(path.normalize(absolutePath));
    for (var i = 0; i < parts.length - 1; i++) {
      if (parts[i] == 'bin' && parts[i + 1] == 'bundled_apps') return true;
    }
    return false;
  }

  /// Launch a built-in app
  Future<bool> launchBundledApp(String appPath) async {
    try {
      if (Platform.isMacOS) {
        if (appPath.endsWith('.app')) {
          final result = await Process.run('open', [appPath]);
          return result.exitCode == 0;
        } else {
          await Process.start(appPath, [], mode: ProcessStartMode.detached);
          return true;
        }
      } else if (Platform.isWindows) {
        await Process.start(appPath, [], mode: ProcessStartMode.detached);
        return true;
      } else if (Platform.isLinux) {
        await Process.start(appPath, [], mode: ProcessStartMode.detached);
        return true;
      }
      return false;
    } catch (e) {
      _logger.severe('Failed to launch app', e);
      return false;
    }
  }

  /// Release resources
  void dispose() {
    _appsController.close();
  }
}

/// Whether to overwrite the installed built-in app in the sandbox with the bundled assets at startup.
///
/// - sandbox version >= assets version: do not overwrite
/// - sandbox version < assets version: overwrite install
bool bundledAssetInstallNeeded({
  required bool targetExists,
  required String? installedVersion,
  required String assetVersion,
}) {
  if (!targetExists) return true;

  final installed = installedVersion?.trim();
  if (installed == null || installed.isEmpty) return true;

  return compareBundledAppVersions(installed, assetVersion) < 0;
}

/// Whether the sandbox copy of a system built-in app (manifest `systemApps`) must be replaced by the copy shipped in the
/// running Desktop package. Other built-in apps do not use it: they only follow [bundledAssetInstallNeeded].
///
/// Every installation (or upgrade) of Desktop gets a new [currentStamp]; the stamp recorded next to the sandbox copy
/// is [installedStamp]. When they differ (or nothing was recorded) the package copy is applied once, even if the app
/// version did not change. Re-opening the same installation keeps both equal, so nothing is copied again.
bool bundledPackageStampChanged(String? installedStamp, String currentStamp) {
  final installed = installedStamp?.trim();
  if (installed == null || installed.isEmpty) return true;
  return installed != currentStamp.trim();
}

/// Compare two app version numbers; [a] > [b] returns a positive number.
int compareBundledAppVersions(String a, String b) {
  List<int> parts(String s) => RegExp(r'\d+')
      .allMatches(s)
      .map((m) => int.parse(m.group(0)!))
      .toList();

  final pa = parts(a);
  final pb = parts(b);
  final maxLen = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < maxLen; i++) {
    final va = i < pa.length ? pa[i] : 0;
    final vb = i < pb.length ? pb[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

bool isCatalogInstallSource(Map<String, dynamic>? appJson) =>
    appJson != null && appJson['installSource'] == 'catalog';

