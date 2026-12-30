import 'dart:io';

import 'package:logging/logging.dart';

import '../../../services/system/bundled_app_service.dart';
import '../../../services/system/installed_app_service.dart';

final Logger _appAuthUtilsLogger = Logger('AppAuthUtils');

/// Resolve a user-friendly display name for the given [bundleId].
///
/// Priority: [persistedAppName] > local app registry match > [bundleId].
String resolveAppDisplayName(String bundleId, {String? persistedAppName}) {
  if (persistedAppName != null && persistedAppName.isNotEmpty) {
    return persistedAppName;
  }
  for (final app in BundledAppService.instance.bundledApps) {
    if (app.id == bundleId) return app.name;
  }
  for (final app in InstalledAppService.instance.installedApps) {
    if (app.id == bundleId) return app.name;
  }
  return bundleId;
}

/// Resolve a local icon file path for the given [bundleId].
String? resolveAppIconPath(String bundleId) {
  for (final app in BundledAppService.instance.bundledApps) {
    if (app.id == bundleId && app.imagePath != null) return app.imagePath;
  }
  for (final app in InstalledAppService.instance.installedApps) {
    if (app.id == bundleId && app.imagePath != null) return app.imagePath;
  }
  return null;
}

/// Try to bring an app back to foreground by its [bundleId].
Future<void> activateAppByBundleId(String bundleId) async {
  try {
    if (Platform.isMacOS) {
      await Process.run('open', ['-b', bundleId]);
    } else if (Platform.isWindows) {
      final processHint = bundleId.split('.').last;
      await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        '''
\$p = Get-Process | Where-Object { \$_.MainWindowHandle -ne 0 -and \$_.ProcessName -match '$processHint' } | Select-Object -First 1;
if (\$p) {
  Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public class W { [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c); }';
  [W]::ShowWindow(\$p.MainWindowHandle, 9);
  [W]::SetForegroundWindow(\$p.MainWindowHandle)
}
''',
      ]);
    } else if (Platform.isLinux) {
      final processHint = bundleId.split('.').last;
      final wmctrlResult = await Process.run('which', ['wmctrl']);
      if (wmctrlResult.exitCode == 0) {
        await Process.run('wmctrl', ['-a', processHint]);
      } else {
        final xdotoolResult = await Process.run('which', ['xdotool']);
        if (xdotoolResult.exitCode == 0) {
          await Process.run('bash', [
            '-c',
            'xdotool search --name "$processHint" windowactivate',
          ]);
        }
      }
    }
  } catch (e) {
    _appAuthUtilsLogger.fine('Failed to activate app $bundleId: $e');
  }
}
