import 'dart:io';

import 'package:get/get.dart';

import '../../services/system/system_prefs_service.dart';

enum WallpaperSourceType {
  builtInDefault,
  localFile,
}

class WallpaperConfig {
  final WallpaperSourceType type;
  final String? filePath;

  const WallpaperConfig._(this.type, this.filePath);

  const WallpaperConfig.builtIn()
      : this._(WallpaperSourceType.builtInDefault, null);

  const WallpaperConfig.local(String path)
      : this._(WallpaperSourceType.localFile, path);

  bool get isBuiltIn => type == WallpaperSourceType.builtInDefault;

  bool get isLocal => type == WallpaperSourceType.localFile;
}

class WallpaperController extends GetxController {
  final Rx<WallpaperConfig> current;
  final RxList<String> localWallpapers;

  WallpaperController({
    required WallpaperConfig initialConfig,
    required List<String> initialLocalWallpapers,
  })  : current = initialConfig.obs,
        localWallpapers = initialLocalWallpapers.obs;

  static WallpaperController fromPrefs(ThemePrefs prefs) {
    final result = _configFromPrefs(prefs);
    return WallpaperController(
      initialConfig: result.$1,
      initialLocalWallpapers: result.$2,
    );
  }

  Future<void> setBuiltIn() async {
    current.value = const WallpaperConfig.builtIn();
    await _saveToPrefs();
  }

  Future<bool> addLocal(String rawPath) async {
    final file = File(rawPath);
    if (!await file.exists()) {
      return false;
    }

    final absPath = file.absolute.path;

    if (!localWallpapers.contains(absPath)) {
      localWallpapers.add(absPath);
    }

    current.value = WallpaperConfig.local(absPath);
    await _saveToPrefs();
    return true;
  }

  Future<void> selectLocal(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      await removeLocal(path);
      return;
    }

    final absPath = file.absolute.path;
    current.value = WallpaperConfig.local(absPath);

    if (!localWallpapers.contains(absPath)) {
      localWallpapers.add(absPath);
    }

    await _saveToPrefs();
  }

  Future<void> removeLocal(String path) async {
    localWallpapers.remove(path);

    if (current.value.isLocal && current.value.filePath == path) {
      current.value = const WallpaperConfig.builtIn();
    }

    await _saveToPrefs();
  }

  Future<void> cleanupInvalidPaths() async {
    final existing = <String>[];
    for (final p in localWallpapers) {
      if (await File(p).exists()) {
        existing.add(p);
      }
    }
    localWallpapers.assignAll(existing);

    if (current.value.isLocal) {
      final fp = current.value.filePath!;
      if (!await File(fp).exists()) {
        current.value = const WallpaperConfig.builtIn();
      }
    }

    await _saveToPrefs();
  }

  static (WallpaperConfig, List<String>) _configFromPrefs(ThemePrefs prefs) {
    final locals = <String>[];
    for (final raw in prefs.localWallpapers) {
      final file = File(raw);
      if (file.existsSync()) {
        locals.add(file.absolute.path);
      }
    }

    if (prefs.wallpaperType == 'local' &&
        prefs.currentWallpaperPath != null) {
      final file = File(prefs.currentWallpaperPath!);
      if (file.existsSync()) {
        final abs = file.absolute.path;
        if (!locals.contains(abs)) {
          locals.add(abs);
        }
        return (WallpaperConfig.local(abs), locals);
      }
    }

    return (const WallpaperConfig.builtIn(), locals);
  }

  Future<void> _saveToPrefs() async {
    final old = await SystemPrefsService.instance.loadThemePrefs();

    final typeStr = current.value.isLocal ? 'local' : 'builtIn';
    final currentPath =
        current.value.isLocal ? current.value.filePath : null;

    final newPrefs = old.copyWithWallpaper(
      wallpaperType: typeStr,
      currentWallpaperPath: currentPath,
      localWallpapers: localWallpapers.toList(),
    );

    await SystemPrefsService.instance.saveThemePrefs(newPrefs);
  }
}

