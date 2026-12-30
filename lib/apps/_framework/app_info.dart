import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../services/apps_catalog/shared/catalog_installer_delivery_kind.dart';

/// App information model
/// Defines the basic information of apps that can run on the desktop
class AppInfo {
  final String id;
  final String name;

  /// Display name in the desktop app list / dock.
  /// Built-in system apps go through i18n; other apps use [name] (English) and [chineseAlias] (Chinese) by locale,
  /// and fall back to the other language when the current one is missing.
  String get localizedName {
    switch (id) {
      case 'settings': return 'settings'.tr;
      case 'model_manager': return 'modelManager'.tr;
      case 'app_installer': return 'appManager'.tr;
      case 'terminal': return 'terminal'.tr;
      case 'opentool': return 'OpenTool';
      case 'nearby_transfer': return 'nearbyTransfer'.tr;
      default: return nameForLocale();
    }
  }
  final IconData? icon;
  final Widget Function(double size)? iconWidgetBuilder;
  final Color iconColor;
  final Color iconBackground;
  final Widget Function()? builder;
  final Size defaultSize;
  final Size minSize;
  
  /// Flutter asset full-bleed icon path (such as `assets/images/agent_store.png`), with no base color overlay
  final String? assetIconPath;

  // External app support
  final String? imagePath;      // Image icon path (for external apps)
  final bool isExternal;        // Whether it is an externally installed app
  final String? externalPath;   // Executable path of an external app
  /// Whether it is a preset app declared in `manifest.json` and synced by [BundledAppService] into `bundled_apps/`.
  /// Independent of [isCatalogBundled]: may be true at the same time after an Agent Store update.
  final bool isBuiltIn;
  /// Whether it is a system built-in app (listed under `systemApps` in `manifest.json`): it is installed and synced like any
  /// manifest app, but has no Dock / Launchpad icon and is not listed in the Agent Store; Desktop controls it itself
  /// (for example the desktop pet is driven from the tray menu).
  final bool isSystemBuiltIn;
  /// Whether it was installed through the Agent Store catalog flow (`installSource: catalog` in `app.json`).
  /// May be located in `installed_apps/` (non-manifest) or `bundled_apps/` (manifest apps updated through the store).
  final bool isCatalogBundled;
  final String? version;        // App version number
  final String? description;    // App description (compatible with the legacy field / user-defined)
  /// Chinese description from `app.json`
  final String? chineseDescription;
  /// English description from `app.json`
  final String? englishDescription;
  /// Chinese alias from `app.json` (forms the bilingual app name together with [name])
  final String? chineseAlias;
  /// Agent Store numeric id of the release environment (`catalogAppId` in `app.json`)
  final String? catalogAppId;
  /// Agent Store numeric id of the debug environment (`catalogAppId_debug` in `app.json`)
  final String? catalogAppIdDebug;
  /// bundleId this app uses when registering with AppKit (`appKitBundleId` in `app.json`).
  /// Used to map NotifyKit notifications (source = AppKit bundleId) back to desktop apps;
  /// when absent, NotificationTargetResolver infers it by naming convention.
  final String? appKitBundleId;
  /// `installerDeliveryKind` in `app.json` (`PACKAGE` / `NATIVE_INSTALLER`).
  final String? installerDeliveryKind;

  const AppInfo({
    required this.id,
    required this.name,
    this.icon,
    this.iconWidgetBuilder,
    this.iconColor = Colors.white,
    this.iconBackground = Colors.grey,
    this.builder,
    this.defaultSize = const Size(800, 600),
    this.minSize = const Size(400, 300),
    this.assetIconPath,
    this.imagePath,
    this.isExternal = false,
    this.externalPath,
    this.isBuiltIn = false,
    this.isSystemBuiltIn = false,
    this.isCatalogBundled = false,
    this.version,
    this.description,
    this.chineseDescription,
    this.englishDescription,
    this.chineseAlias,
    this.catalogAppId,
    this.catalogAppIdDebug,
    this.appKitBundleId,
    this.installerDeliveryKind,
  });

  /// Whether the store delivers it as an "installer" (`installerDeliveryKind` in `app.json`).
  /// Defaults to `PACKAGE` (install package) when missing or unset; only `NATIVE_INSTALLER` means installer.
  bool get isNativeInstallerCatalogDelivery =>
      CatalogInstallerDeliveryKind.isNativeInstaller(installerDeliveryKind);

  /// Pick the app name by locale: the current language first, falling back to the other language when missing.
  String nameForLocale([String? localeCode]) {
    final locale = localeCode ?? Get.locale?.toLanguageTag() ?? 'zh';
    final primary = name.trim();
    final cn = chineseAlias?.trim();
    final zh = locale.startsWith('zh');
    if (zh) {
      if (cn != null && cn.isNotEmpty) return cn;
      return primary;
    }
    if (primary.isNotEmpty) return primary;
    if (cn != null && cn.isNotEmpty) return cn;
    return '';
  }

  /// Pick the description by locale: the current language first, falling back to the other language, then to [description].
  String descriptionForLocale([String? localeCode]) {
    final locale = localeCode ?? Get.locale?.toLanguageTag() ?? 'zh';
    final cn = chineseDescription?.trim();
    final en = englishDescription?.trim();
    final zh = locale.startsWith('zh');
    if (zh) {
      if (cn != null && cn.isNotEmpty) return cn;
      if (en != null && en.isNotEmpty) return en;
    } else {
      if (en != null && en.isNotEmpty) return en;
      if (cn != null && cn.isNotEmpty) return cn;
    }
    final legacy = description?.trim();
    return (legacy != null && legacy.isNotEmpty) ? legacy : '';
  }
  
  /// Create from JSON (for persisted external apps)
  factory AppInfo.fromJson(Map<String, dynamic> json) {
    return AppInfo(
      id: json['id'] as String,
      name: json['name'] as String,
      iconColor: Color(json['iconColor'] as int? ?? 0xFFFFFFFF),
      iconBackground: Color(json['iconBackground'] as int? ?? 0xFF808080),
      imagePath: json['imagePath'] as String?,
      isExternal: json['isExternal'] as bool? ?? true,
      externalPath: json['externalPath'] as String?,
      isBuiltIn: json['isBuiltIn'] as bool? ?? false,
      isSystemBuiltIn: json['isSystemBuiltIn'] as bool? ?? false,
      isCatalogBundled: json['isCatalogBundled'] as bool? ?? false,
      version: json['version'] as String?,
      description: json['description'] as String?,
      chineseDescription: json['chineseDescription'] as String?,
      englishDescription: json['englishDescription'] as String?,
      chineseAlias: json['chineseAlias'] as String?,
      appKitBundleId: json['appKitBundleId'] as String?,
      defaultSize: Size(
        (json['defaultWidth'] as num?)?.toDouble() ?? 800,
        (json['defaultHeight'] as num?)?.toDouble() ?? 600,
      ),
      minSize: Size(
        (json['minWidth'] as num?)?.toDouble() ?? 400,
        (json['minHeight'] as num?)?.toDouble() ?? 300,
      ),
    );
  }
  
  /// Convert to JSON (for persistence)
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'iconColor': iconColor.toARGB32(),
      'iconBackground': iconBackground.toARGB32(),
      'imagePath': imagePath,
      'isExternal': isExternal,
      'externalPath': externalPath,
      'isBuiltIn': isBuiltIn,
      'isSystemBuiltIn': isSystemBuiltIn,
      'isCatalogBundled': isCatalogBundled,
      'version': version,
      'description': description,
      'chineseDescription': chineseDescription,
      'englishDescription': englishDescription,
      'chineseAlias': chineseAlias,
      'appKitBundleId': appKitBundleId,
      'defaultWidth': defaultSize.width,
      'defaultHeight': defaultSize.height,
      'minWidth': minSize.width,
      'minHeight': minSize.height,
    };
  }
}
