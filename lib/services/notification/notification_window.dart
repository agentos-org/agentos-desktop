import 'package:logging/logging.dart';
import 'package:window_manager/window_manager.dart';

import '../../shared/logging/app_logger.dart';

/// Small utility for judging whether the main window is in the foreground/background and bringing it to the front.
class NotificationWindow {
  const NotificationWindow._();

  static final Logger _logger = AppLogger.getLogger('NotificationWindow');

  /// Whether the main window is really in the user's view: visible && not minimized && focused.
  ///
  /// The window close button only hides it (resident in the tray), so "hidden" is likewise treated as not in the foreground.
  static Future<bool> isForeground() async {
    try {
      if (!await windowManager.isVisible()) return false;
      if (await windowManager.isMinimized()) return false;
      return await windowManager.isFocused();
    } catch (e) {
      _logger.fine('Failed to read window state, treating as not in foreground: $e');
      return false;
    }
  }

  /// Bring the main window to the foreground (restoring it first when hidden / minimized).
  static Future<void> bringToFront() async {
    try {
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
      await windowManager.show();
      await windowManager.focus();
    } catch (e) {
      _logger.fine('Failed to bring window to front: $e');
    }
  }
}
