import 'package:agentos_runtime/agentos_runtime.dart';

/// Theme mode preference
enum ThemeModePreference {
  system,
  light,
  dark,
}

/// System preferences (theme + wallpaper)
class ThemePrefs {
  final ThemeModePreference mode;

  /// Wallpaper source type: builtIn / local
  final String wallpaperType;

  /// Path of the currently selected local wallpaper (only valid when [wallpaperType] is local)
  final String? currentWallpaperPath;

  /// List of absolute paths of all saved local wallpapers
  final List<String> localWallpapers;

  const ThemePrefs({
    required this.mode,
    this.wallpaperType = 'builtIn',
    this.currentWallpaperPath,
    this.localWallpapers = const [],
  });

  factory ThemePrefs.defaultValue() =>
      const ThemePrefs(mode: ThemeModePreference.system);

  /// Only update the theme mode, keeping the wallpaper configuration unchanged
  ThemePrefs copyWithMode(ThemeModePreference mode) {
    return ThemePrefs(
      mode: mode,
      wallpaperType: wallpaperType,
      currentWallpaperPath: currentWallpaperPath,
      localWallpapers: localWallpapers,
    );
  }

  /// Only update the wallpaper-related fields, keeping the theme mode unchanged
  ThemePrefs copyWithWallpaper({
    String? wallpaperType,
    String? currentWallpaperPath,
    List<String>? localWallpapers,
  }) {
    return ThemePrefs(
      mode: mode,
      wallpaperType: wallpaperType ?? this.wallpaperType,
      currentWallpaperPath: currentWallpaperPath ?? this.currentWallpaperPath,
      localWallpapers: localWallpapers ?? this.localWallpapers,
    );
  }
}

/// System preferences service
///
/// Responsible for persisting system preferences (theme/wallpaper/language and arbitrary boolean switches).
/// Data is stored in [HiveStorage.systemPrefsBox]; versions before 0.4.0 automatically write the old `<appSupportDir>/system_prefs.json`
/// into this Box during the MigrationRunner phase.
class SystemPrefsService {
  SystemPrefsService._internal();

  static final SystemPrefsService instance = SystemPrefsService._internal();

  // Key names used in Hive (flat names equivalent to the nested keys in the old JSON)
  static const String _keyThemeMode = 'theme.mode';
  static const String _keyWallpaperType = 'wallpaper.type';
  static const String _keyWallpaperCurrent = 'wallpaper.current';
  static const String _keyWallpaperLocals = 'wallpaper.locals';
  static const String _keyLocale = 'locale';

  /// Load the theme preference
  Future<ThemePrefs> loadThemePrefs() async {
    try {
      final box = HiveStorage.systemPrefsBox;
      final modeStr = box.get(_keyThemeMode);
      final mode = switch (modeStr) {
        'light' => ThemeModePreference.light,
        'dark' => ThemeModePreference.dark,
        _ => ThemeModePreference.system,
      };

      final wallpaperType =
          (box.get(_keyWallpaperType) as String?) ?? 'builtIn';
      final currentPath = box.get(_keyWallpaperCurrent) as String?;
      final localsRaw = box.get(_keyWallpaperLocals);
      final locals = localsRaw is List
          ? localsRaw.whereType<String>().toList()
          : const <String>[];

      return ThemePrefs(
        mode: mode,
        wallpaperType: wallpaperType,
        currentWallpaperPath: currentPath,
        localWallpapers: locals,
      );
    } catch (_) {
      return ThemePrefs.defaultValue();
    }
  }

  /// Save the theme preference
  Future<void> saveThemePrefs(ThemePrefs prefs) async {
    try {
      final box = HiveStorage.systemPrefsBox;
      final modeStr = switch (prefs.mode) {
        ThemeModePreference.light => 'light',
        ThemeModePreference.dark => 'dark',
        ThemeModePreference.system => 'system',
      };
      await box.putAll(<String, dynamic>{
        _keyThemeMode: modeStr,
        _keyWallpaperType: prefs.wallpaperType,
        _keyWallpaperCurrent: prefs.currentWallpaperPath,
        _keyWallpaperLocals: prefs.localWallpapers,
      });
    } catch (_) {}
  }

  /// Load the language preference
  Future<String> loadLocale() async {
    try {
      final box = HiveStorage.systemPrefsBox;
      final locale = box.get(_keyLocale);
      if (locale is String) return locale;
      return 'system';
    } catch (_) {
      return 'system';
    }
  }

  /// Save the language preference
  Future<void> saveLocale(String locale) async {
    try {
      await HiveStorage.systemPrefsBox.put(_keyLocale, locale);
    } catch (_) {}
  }

  /// Read a boolean preference
  bool? getBool(String key) {
    try {
      final value = HiveStorage.systemPrefsBox.get(key);
      return value is bool ? value : null;
    } catch (_) {
      return null;
    }
  }

  /// Save a boolean preference
  Future<void> setBool(String key, bool value) async {
    try {
      await HiveStorage.systemPrefsBox.put(key, value);
    } catch (_) {}
  }

  /// Read a string preference
  String? getString(String key) {
    try {
      final value = HiveStorage.systemPrefsBox.get(key);
      return value is String ? value : null;
    } catch (_) {
      return null;
    }
  }

  /// Save a string preference
  Future<void> setString(String key, String value) async {
    try {
      await HiveStorage.systemPrefsBox.put(key, value);
    } catch (_) {}
  }

  /// Placeholder method compatible with the old API
  ///
  /// The Hive Box is already loaded into memory at [HiveStorage.init], so no extra operation is needed here;
  /// the method signature is kept so callers need no adjustment.
  Future<void> loadCache() async {}
}
