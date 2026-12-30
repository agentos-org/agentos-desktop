import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart'
    show MethodChannel, PlatformException, MissingPluginException;

import '../system/bundled_app_service.dart';
import '../system/installed_app_service.dart';
import 'app_open_tool_models.dart';

/// Look up the declared bundle identifier in Launch Services or the Desktop registry.
Future<Uint8List?> loadAppOpenToolIcon(AppOpenToolRecord record) async {
  if (Platform.isMacOS) {
    try {
      final bundlePath = await const MethodChannel(
        'dev.agentos.desktop/app_lookup',
      ).invokeMethod<String>('bundlePath', record.bundleId);
      if (bundlePath != null) {
        final icon = await InstalledAppService.instance.readMacOSAppIcon(
          bundlePath,
        );
        if (icon != null) return icon;
      }
    } on PlatformException {
      // Fall back to the Desktop app registry.
    } on MissingPluginException {
      // The host may not expose Launch Services.
    }
  }

  final apps = [
    ...BundledAppService.instance.bundledApps,
    ...InstalledAppService.instance.installedApps,
  ];
  for (final app in apps) {
    if (app.id != record.bundleId && app.appKitBundleId != record.bundleId) {
      continue;
    }
    final iconPath = app.imagePath;
    if (iconPath == null || iconPath.isEmpty) continue;
    try {
      return await File(iconPath).readAsBytes();
    } on FileSystemException {
      // A stale registry icon should not hide another matching app's icon.
    }
  }
  return null;
}
