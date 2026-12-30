import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../shared/logging/app_logger.dart';

/// Save images such as remote avatars as local temp files for native notifications to reference.
///
/// The system notification center only accepts local files (macOS `UNNotificationAttachment` moves the file away,
/// so the native layer copies it once more; Windows toast `<image src>` needs a file path).
class NotificationIconCache {
  NotificationIconCache._();

  static final NotificationIconCache instance = NotificationIconCache._();

  static final Logger _logger = AppLogger.getLogger('NotificationIconCache');

  /// Upper limit of the avatar size, to prevent an abnormal device from stuffing a huge file into the notification pipeline.
  static const int _maxBytes = 512 * 1024;
  static const Duration _timeout = Duration(milliseconds: 1500);
  static const Duration _maxAge = Duration(days: 1);

  final Map<String, String> _resolved = <String, String>{};
  Directory? _dir;

  Directory get _cacheDir =>
      _dir ??= Directory(p.join(Directory.systemTemp.path, 'agentos_notifications'));

  /// Download [url] to the temp directory and return the file path; returns null on failure / timeout (the notification is shown as usual, only without an avatar).
  ///
  /// Used only for avatars of peer devices in the LAN: peers use self-signed certificates, so certificate validation is relaxed;
  /// the size is also limited and the image magic number checked, to avoid handing non-image content to the system.
  Future<String?> fetch(String url) async {
    final cached = _resolved[url];
    if (cached != null && File(cached).existsSync()) return cached;

    final client = HttpClient();
    client.badCertificateCallback = (_, __, ___) => true;
    client.connectionTimeout = _timeout;
    try {
      final path = await _download(client, url).timeout(_timeout);
      if (path != null) _resolved[url] = path;
      return path;
    } catch (e) {
      _logger.fine('Failed to fetch notification avatar: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> _download(HttpClient client, String url) async {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    if (response.statusCode != 200) return null;

    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBytes) return null;
    }
    final ext = _imageExtension(bytes);
    if (ext == null) return null;

    final dir = _cacheDir;
    await dir.create(recursive: true);
    final name = sha1.convert(url.codeUnits).toString();
    final file = File(p.join(dir.path, '$name$ext'));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// Clean up expired temp avatars (called once at startup).
  Future<void> pruneOld() async {
    try {
      final dir = _cacheDir;
      if (!await dir.exists()) return;
      final now = DateTime.now();
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final modified = await entity.lastModified();
        if (now.difference(modified) > _maxAge) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      _logger.fine('Failed to clear notification avatar cache: $e');
    }
  }

  /// Determine the image type by magic number; returns null when it is not PNG / JPEG.
  static String? _imageExtension(List<int> b) {
    if (b.length >= 8 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47) {
      return '.png';
    }
    if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
      return '.jpg';
    }
    return null;
  }
}
