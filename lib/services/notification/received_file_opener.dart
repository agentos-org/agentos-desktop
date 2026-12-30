import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

/// Locate received files in the system file manager.
///
/// The in-app transfer card and the "Open containing folder" on native notifications share the same logic.
class ReceivedFileOpener {
  const ReceivedFileOpener._();

  /// Select the received content in the file manager; falls back to the save directory when the specific file cannot be found.
  static Future<void> reveal(String saveDir, List<String>? fileNames) async {
    var targetPath = saveDir;
    if (fileNames != null && fileNames.isNotEmpty) {
      final topLevel = extractTopLevelName(fileNames);
      if (topLevel != null) {
        targetPath = p.join(saveDir, topLevel);
      }
    }

    final type = await FileSystemEntity.type(targetPath);
    if (type == FileSystemEntityType.notFound) {
      if (!await Directory(saveDir).exists()) return;
      targetPath = saveDir;
    }

    try {
      if (Platform.isMacOS) {
        await Process.run('open', ['-R', targetPath]);
      } else if (Platform.isWindows) {
        await Process.run('explorer', ['/select,', targetPath]);
      } else {
        await launchUrl(
          Uri.directory(
            await FileSystemEntity.isDirectory(targetPath)
                ? targetPath
                : p.dirname(targetPath),
          ),
        );
      }
    } catch (_) {}
  }

  /// Extract the top-level path name from a list of file names.
  ///
  /// If all file names share the same top-level directory (such as `folder/a.txt`, `folder/b.txt`),
  /// return that directory name (`folder`); a single file name without a path separator returns that file name directly;
  /// several unrelated top-level items return null (the caller falls back to the save directory).
  static String? extractTopLevelName(List<String> fileNames) {
    if (fileNames.isEmpty) return null;
    String topOf(String name) {
      final sep = name.contains('/') ? '/' : (name.contains('\\') ? '\\' : null);
      return sep != null ? name.split(sep).first : name;
    }

    if (fileNames.length == 1) return topOf(fileNames.first);
    final topLevels = <String>{for (final name in fileNames) topOf(name)};
    return topLevels.length == 1 ? topLevels.first : null;
  }
}
