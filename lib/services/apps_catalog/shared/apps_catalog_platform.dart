import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;

import '../../../shared/logging/app_logger.dart';

/// App catalog install: platform key and extraction path resolution.
abstract final class AppsCatalogPlatform {
  AppsCatalogPlatform._();

  static final Logger _logger = AppLogger.appStore;

  /// Consistent with [BundledAppService]: `darwin-arm64` / `windows-x64` / `linux-x64`
  static String? currentPlatformKey() {
    String os;
    if (Platform.isMacOS) {
      os = 'darwin';
    } else if (Platform.isLinux) {
      os = 'linux';
    } else if (Platform.isWindows) {
      os = 'windows';
    } else {
      return null;
    }

    final ver = Platform.version;
    String arch;
    if (ver.contains('arm64') || ver.contains('aarch64')) {
      arch = 'arm64';
    } else if (ver.contains('arm')) {
      arch = 'arm';
    } else if (ver.contains('x64') || ver.contains('x86_64')) {
      arch = 'x64';
    } else {
      arch = 'x64';
    }
    return '$os-$arch';
  }

  /// Platform keys (camelCase) in the API [assetKeys] field
  static String? currentAssetPlatformKey() {
    switch (currentPlatformKey()) {
      case 'darwin-arm64':
        return 'darwinArm64';
      case 'darwin-x64':
        return 'darwinX64';
      case 'windows-x64':
        return 'windowsX64';
      case 'windows-arm64':
        return 'windowsArm64';
      case 'linux-x64':
        return 'linuxX64';
      case 'linux-arm64':
        return 'linuxArm64';
      default:
        return null;
    }
  }

  static String? findExtractedCatalogBinary(
    String extractRoot, {
    required String catalogStorageFolder,
    required String platformBinaryRelative,
  }) {
    final normRoot = path.normalize(extractRoot);
    final tries = <String>[
      path.join(normRoot, platformBinaryRelative),
      if (catalogStorageFolder.isNotEmpty)
        path.join(normRoot, catalogStorageFolder, platformBinaryRelative),
    ];
    try {
      final rootDir = Directory(normRoot);
      if (rootDir.existsSync()) {
        final topDirs = rootDir
            .listSync(followLinks: false)
            .whereType<Directory>()
            .where((d) => !path.basename(d.path).startsWith('.'))
            .toList();
        if (topDirs.length == 1) {
          final only = topDirs.first.path;
          tries.add(path.join(only, platformBinaryRelative));
          if (catalogStorageFolder.isNotEmpty) {
            tries.add(path.join(only, catalogStorageFolder, platformBinaryRelative));
          }
        }
      }
    } catch (e) {
      _logger.fine('Failed to list extraction root directory: $e');
    }
    for (final t in tries) {
      final n = path.normalize(t);
      if (FileSystemEntity.typeSync(n) != FileSystemEntityType.notFound) {
        return n;
      }
    }
    return null;
  }

  static Directory resolvedPlatformDirectoryForCatalogExtract(
    String extractRootAbs,
    String platformKey,
    String resolvedBinaryAbs,
  ) {
    final extractRoot = path.normalize(extractRootAbs);
    final binaryPath = path.normalize(resolvedBinaryAbs);
    var rel = path.relative(binaryPath, from: extractRoot);
    if (rel.startsWith('..')) {
      return Directory(path.join(extractRoot, platformKey));
    }
    rel = path.normalize(rel);
    final parts = path.split(rel);
    final idx = parts.indexOf(platformKey);
    if (idx >= 0) {
      var dir = extractRoot;
      for (var j = 0; j <= idx; j++) {
        dir = path.join(dir, parts[j]);
      }
      return Directory(dir);
    }
    return Directory(path.join(extractRoot, platformKey));
  }

  static Future<String?> discoverPlatformBinaryRelative(String extractRoot, String platformKey) async {
    final normRoot = path.normalize(extractRoot);
    final platformDir = Directory(path.join(normRoot, platformKey));
    if (await platformDir.exists()) {
      final found = await _searchBinaryUnder(platformDir, normRoot);
      if (found != null) return found;
    }
    return _searchBinaryUnder(Directory(normRoot), normRoot);
  }

  /// Find the platform executable under [dir], returning the path relative to [extractRoot].
  ///
  /// Prefer candidates with shallower paths (a main program at the same level takes priority over helper .exe files in subdirectories such as `binaries/`).
  /// At equal depth prefer entries whose file name matches the parent directory name (such as `Code Switch/Code Switch.exe`).
  static Future<String?> _searchBinaryUnder(Directory dir, String extractRoot) async {
    final candidates = <String>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      final name = path.basename(entity.path).toLowerCase();
      if (Platform.isMacOS && name.endsWith('.app') && entity is Directory) {
        candidates.add(path.normalize(path.relative(entity.path, from: extractRoot)));
        continue;
      }
      if (entity is! File) continue;
      if (Platform.isWindows && name.endsWith('.exe')) {
        candidates.add(path.normalize(path.relative(entity.path, from: extractRoot)));
        continue;
      }
      if (Platform.isLinux && !name.contains('.')) {
        try {
          final mode = await entity.stat();
          if (mode.modeString().contains('x')) {
            candidates.add(path.normalize(path.relative(entity.path, from: extractRoot)));
          }
        } catch (_) {}
      }
    }
    if (candidates.isEmpty) return null;
    candidates.sort(_compareBinaryCandidates);
    return candidates.first;
  }

  /// Ascending depth; at equal depth the one whose parent directory name matches the main file name comes first, then by path lexicographic order.
  static int _compareBinaryCandidates(String a, String b) {
    final depthA = path.split(a).length;
    final depthB = path.split(b).length;
    if (depthA != depthB) return depthA.compareTo(depthB);

    final scoreA = _parentNameMatchScore(a);
    final scoreB = _parentNameMatchScore(b);
    if (scoreA != scoreB) return scoreB.compareTo(scoreA);

    return a.toLowerCase().compareTo(b.toLowerCase());
  }

  static int _parentNameMatchScore(String relativePath) {
    final parts = path.split(relativePath);
    if (parts.length < 2) return 0;
    final parent = parts[parts.length - 2].toLowerCase();
    var base = parts.last.toLowerCase();
    if (base.endsWith('.exe')) {
      base = base.substring(0, base.length - 4);
    } else if (base.endsWith('.app')) {
      base = base.substring(0, base.length - 4);
    }
    return parent == base ? 1 : 0;
  }
}
