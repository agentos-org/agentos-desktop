import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../services/system/system_prefs_service.dart';

/// Global theme controller
///
/// Responsible for managing ThemeMode (light / dark / follow system)
/// and syncing with the local system preferences
class ThemeController extends GetxController {
  static const _channel = MethodChannel('dev.agentos.desktop/appearance');

  final Rx<ThemeMode> themeMode;

  ThemeController(ThemeMode initialMode) : themeMode = initialMode.obs;

  Future<void> setLight() async {
    themeMode.value = ThemeMode.light;
    await _syncAppearanceToNative('light');
    final prefs = await SystemPrefsService.instance.loadThemePrefs();
    await SystemPrefsService.instance.saveThemePrefs(
      prefs.copyWithMode(ThemeModePreference.light),
    );
  }

  Future<void> setDark() async {
    themeMode.value = ThemeMode.dark;
    await _syncAppearanceToNative('dark');
    final prefs = await SystemPrefsService.instance.loadThemePrefs();
    await SystemPrefsService.instance.saveThemePrefs(
      prefs.copyWithMode(ThemeModePreference.dark),
    );
  }

  Future<void> setSystem() async {
    themeMode.value = ThemeMode.system;
    await _syncAppearanceToNative('system');
    final prefs = await SystemPrefsService.instance.loadThemePrefs();
    await SystemPrefsService.instance.saveThemePrefs(
      prefs.copyWithMode(ThemeModePreference.system),
    );
  }

  /// Sync the theme to the native layer so that native windows such as system dialogs follow the app theme
  Future<void> _syncAppearanceToNative(String mode) async {
    if (!Platform.isMacOS) return;
    try {
      await _channel.invokeMethod('setAppearance', {'mode': mode});
    } catch (_) {}
  }

  /// Sync the current theme to the native layer at initialization
  Future<void> syncAppearance() async {
    final mode = switch (themeMode.value) {
      ThemeMode.dark => 'dark',
      ThemeMode.light => 'light',
      ThemeMode.system => 'system',
    };
    await _syncAppearanceToNative(mode);
  }
}

