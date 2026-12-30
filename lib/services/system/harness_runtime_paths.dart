import 'dart:io';

import 'package:path/path.dart' as p;

/// Locates the platform bundle produced by the Desktop Harness build adapters.
class HarnessRuntimePaths {
  HarnessRuntimePaths._();

  static String? get platformId {
    if (Platform.isMacOS) {
      final architecture = Platform.version.toLowerCase();
      return architecture.contains('arm64') || architecture.contains('aarch64')
          ? 'darwin-arm64'
          : 'darwin-x64';
    }
    if (Platform.isWindows) return 'windows-x64';
    return null;
  }

  static Future<String?> findBundleRoot() async {
    final platform = platformId;
    if (platform == null) return null;

    final executableDir = p.dirname(Platform.resolvedExecutable);
    final roots = <String>[
      executableDir,
      p.join(executableDir, 'data'),
      p.join(executableDir, '..', 'Resources'),
      if (_findProjectRoot(Directory.current.path) case final projectRoot?)
        p.join(projectRoot, 'assets', 'bin'),
      if (Platform.environment['HOME'] case final home? when home.isNotEmpty)
        p.join(home, '.agentos', 'bin'),
      if (Platform.environment['USERPROFILE'] case final userProfile?
          when userProfile.isNotEmpty)
        p.join(userProfile, '.agentos', 'bin'),
    ];

    final binaryName = Platform.isWindows ? 'server.exe' : 'server';
    for (final root in roots) {
      for (final relative in [
        p.join('harness_server', platform, 'bundle'),
        p.join('bin', 'harness_server', platform, 'bundle'),
      ]) {
        final bundle = p.normalize(p.join(root, relative));
        if (await File(p.join(bundle, 'bin', binaryName)).exists() &&
            await Directory(p.join(bundle, 'lib')).exists()) {
          return bundle;
        }
      }
    }
    return null;
  }

  static Future<String?> findNodeBinary() async {
    final bundle = await findBundleRoot();
    if (bundle == null) return null;
    final node = p.join(bundle, Platform.isWindows ? 'node.exe' : 'node');
    return await File(node).exists() ? node : null;
  }

  static String? _findProjectRoot(String startPath) {
    var current = Directory(startPath);
    for (var i = 0; i < 10; i++) {
      if (File(p.join(current.path, 'pubspec.yaml')).existsSync()) {
        return current.path;
      }
      final parent = current.parent;
      if (parent.path == current.path) break;
      current = parent;
    }
    return null;
  }
}
