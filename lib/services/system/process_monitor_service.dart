import 'dart:async';
import 'dart:io';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import '../../shared/logging/app_logger.dart';

/// Process monitor service
/// Responsible for detecting across platforms whether external app processes are still running
class ProcessMonitorService {
  static ProcessMonitorService? _instance;
  static ProcessMonitorService get instance =>
      _instance ??= ProcessMonitorService._();

  ProcessMonitorService._();

  static final Logger _logger = AppLogger.processMonitor;

  /// `pgrep -f` uses regex; characters such as `.` in the path must be escaped, otherwise many unrelated processes are matched.
  static String _pgrepLiteralPattern(String literal) => RegExp.escape(literal.trim());

  Timer? _monitorTimer;
  
  /// Monitoring interval (seconds)
  static const int monitorIntervalSeconds = 30;

  /// Start monitoring
  /// [onCheck] callback function, triggered periodically for detection
  void startMonitoring(Future<void> Function() onCheck) {
    // Avoid starting repeatedly
    stopMonitoring();
    
    // Create a timer that runs a check every 30 seconds
    _monitorTimer = Timer.periodic(
      const Duration(seconds: monitorIntervalSeconds),
      (_) async {
        await onCheck();
      },
    );
    
    _logger.info('Process monitor started, interval: ${monitorIntervalSeconds}s');
  }

  /// Stop monitoring
  void stopMonitoring() {
    _monitorTimer?.cancel();
    _monitorTimer = null;
  }

  /// Check whether the process is running
  /// [appPath] app path
  /// Returns true if the process is running
  Future<bool> checkProcessRunning(String appPath) async {
    try {
      if (Platform.isMacOS) {
        return await _checkMacOS(appPath);
      } else if (Platform.isWindows) {
        return await _checkWindows(appPath);
      } else if (Platform.isLinux) {
        return await _checkLinux(appPath);
      }
      return false;
    } catch (e) {
      _logger.severe('Failed to detect processes', e);
      return false;
    }
  }

  /// macOS process detection
  /// Detect with the pgrep and ps commands, avoiding osascript, which requires permissions
  Future<bool> _checkMacOS(String appPath) async {
    if (_isNativeInstallerArtifactPath(appPath)) {
      try {
        final pgrepPath = await Process.run('pgrep', ['-f', _pgrepLiteralPattern(appPath)]);
        if (pgrepPath.exitCode == 0 &&
            pgrepPath.stdout.toString().trim().isNotEmpty) {
          return true;
        }
      } catch (_) {}
    }

    // For a .app package, extract the app name
    String appName;
    if (appPath.endsWith('.app')) {
      appName = path.basenameWithoutExtension(appPath);
    } else {
      appName = path.basename(appPath);
    }
    
    // Method 1: detect the process name with pgrep (exact match)
    try {
      final pgrepResult = await Process.run('pgrep', ['-x', appName]);
      if (pgrepResult.exitCode == 0 && 
          pgrepResult.stdout.toString().trim().isNotEmpty) {
        return true;
      }
    } catch (_) {
      // The exact pgrep match failed, try other methods
    }
    
    // Method 2: use pgrep fuzzy matching (some process names may be truncated)
    try {
      final pgrepFResult = await Process.run('pgrep', ['-f', appName]);
      if (pgrepFResult.exitCode == 0 && 
          pgrepFResult.stdout.toString().trim().isNotEmpty) {
        return true;
      }
    } catch (_) {
      // pgrep -f failed
    }
    
    // Method 3: detect with the ps command together with grep
    // This method requires no special permissions
    try {
      final psResult = await Process.run('sh', [
        '-c',
        'ps -Ac -o comm | grep -i "^$appName\$"',
      ]);
      if (psResult.exitCode == 0 && 
          psResult.stdout.toString().trim().isNotEmpty) {
        return true;
      }
    } catch (_) {
      // The exact ps match failed
    }
    
    // Method 4: use ps aux fuzzy matching on the app path or name
    try {
      final psAuxResult = await Process.run('sh', [
        '-c',
        'ps aux | grep -i "$appName" | grep -v grep | grep -v "process_monitor"',
      ]);
      if (psAuxResult.exitCode == 0 && 
          psAuxResult.stdout.toString().trim().isNotEmpty) {
        return true;
      }
    } catch (_) {
      // ps aux failed
    }
    
    return false;
  }

  /// Windows process detection
  /// Detect with the tasklist command
  Future<bool> _checkWindows(String appPath) async {
    // Get the executable file name
    String exeName;
    if (appPath.endsWith('.exe')) {
      exeName = path.basename(appPath);
    } else {
      // If it is a directory, try to find the .exe file
      final dir = Directory(appPath);
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          if (entity is File && entity.path.endsWith('.exe')) {
            exeName = path.basename(entity.path);
            break;
          }
        }
      }
      // If not found, use the directory name
      exeName = '${path.basename(appPath)}.exe';
    }
    
    // Detect with tasklist
    try {
      final result = await Process.run('tasklist', [
        '/FI',
        'IMAGENAME eq $exeName',
        '/NH',
      ]);
      final output = result.stdout.toString();
      // A line containing the process name in the tasklist output means the process is running
      // If not found, it returns "INFO: No tasks are running..."
      if (result.exitCode == 0 && 
          output.toLowerCase().contains(exeName.toLowerCase()) &&
          !output.toLowerCase().contains('no tasks')) {
        return true;
      }
    } catch (_) {
      // tasklist failed
    }
    
    // Fallback method: use wmic
    try {
      final wmicResult = await Process.run('wmic', [
        'process',
        'where',
        'name="$exeName"',
        'get',
        'processid',
      ]);
      final output = wmicResult.stdout.toString().trim();
      // If a process ID is returned (not just the header line), the process is running
      final lines = output.split('\n').where((l) => l.trim().isNotEmpty).toList();
      if (lines.length > 1) {
        return true;
      }
    } catch (_) {
      // wmic failed
    }
    
    return false;
  }

  /// Linux process detection
  /// Detect with the pgrep command
  Future<bool> _checkLinux(String appPath) async {
    final appName = path.basename(appPath);
    
    // Method 1: use pgrep exact matching
    try {
      final pgrepResult = await Process.run('pgrep', ['-x', appName]);
      if (pgrepResult.exitCode == 0 && 
          pgrepResult.stdout.toString().trim().isNotEmpty) {
        return true;
      }
    } catch (_) {
      // pgrep failed
    }
    
    // Method 2: use pgrep fuzzy matching on the path
    try {
      final pgrepFResult = await Process.run('pgrep', ['-f', _pgrepLiteralPattern(appPath)]);
      if (pgrepFResult.exitCode == 0 && 
          pgrepFResult.stdout.toString().trim().isNotEmpty) {
        return true;
      }
    } catch (_) {
      // pgrep -f failed
    }
    
    // Method 3: use pidof
    try {
      final pidofResult = await Process.run('pidof', [appName]);
      if (pidofResult.exitCode == 0 && 
          pidofResult.stdout.toString().trim().isNotEmpty) {
        return true;
      }
    } catch (_) {
      // pidof failed
    }
    
    // Method 4: check the /proc file system
    try {
      final procDir = Directory('/proc');
      if (await procDir.exists()) {
        await for (final entity in procDir.list()) {
          if (entity is Directory) {
            final dirName = path.basename(entity.path);
            // Check whether it is numeric (PID)
            if (int.tryParse(dirName) != null) {
              final cmdlineFile = File('${entity.path}/cmdline');
              if (await cmdlineFile.exists()) {
                final cmdline = await cmdlineFile.readAsString();
                if (cmdline.contains(appName) || cmdline.contains(appPath)) {
                  return true;
                }
              }
            }
          }
        }
      }
    } catch (_) {
      // The /proc check failed
    }
    
    return false;
  }

  /// Activate the window of an already running app (Windows)
  /// Find the main window through the process name and bring it to the front
  Future<bool> activateWindowByPath(String appPath) async {
    if (!Platform.isWindows) return false;

    String exeName;
    if (appPath.endsWith('.exe')) {
      exeName = path.basename(appPath);
    } else {
      exeName = '${path.basename(appPath)}.exe';
    }

    try {
      final result = await Process.run('powershell', [
        '-NoProfile', '-NonInteractive', '-Command',
        '\$p = Get-Process -Name "${path.basenameWithoutExtension(exeName)}" -ErrorAction SilentlyContinue | '
        'Where-Object { \$_.MainWindowHandle -ne 0 } | Select-Object -First 1; '
        'if (\$p) { '
        'Add-Type -TypeDefinition \''
        'using System; using System.Runtime.InteropServices; '
        'public class WinActivate { '
        '[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd); '
        '[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow); '
        '[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd); '
        '}\'; '
        'if ([WinActivate]::IsIconic(\$p.MainWindowHandle)) { '
        '[WinActivate]::ShowWindow(\$p.MainWindowHandle, 9) | Out-Null '
        '}; '
        '[WinActivate]::SetForegroundWindow(\$p.MainWindowHandle) | Out-Null; '
        'Write-Output "OK" '
        '} else { Write-Output "NOTFOUND" }',
      ]);
      final output = result.stdout.toString().trim();
      if (output.contains('OK')) {
        _logger.info('Window activated: $exeName');
        return true;
      }
    } catch (e) {
      _logger.fine('Failed to activate window: $e');
    }
    return false;
  }

  /// Release resources
  void dispose() {
    stopMonitoring();
  }

  /// Before a catalog overwrite: stop processes using the executable or install root and wait until directories can be swapped.
  ///
  /// Returns true when no process on [executablePath] would block the swap.
  ///
  /// Child cleanup may kill processes under [installRootPath], but success is judged only on
  /// [executablePath] (e.g. `.app` bundle path) to avoid whole-tree `pgrep` false positives.
  Future<bool> ensureStoppedForCatalogOverwrite(
    String executablePath, {
    String? installRootPath,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final exe = executablePath.trim();
    if (exe.isEmpty) return true;

    if (Platform.isMacOS) {
      await _gracefulQuitMacOSBundle(exe);
    }

    await terminateProcess(exe);
    if (installRootPath != null && installRootPath.trim().isNotEmpty) {
      await _killProcessesMatchingPath(installRootPath.trim(), force: false);
    }
    await _killProcessesMatchingPath(exe, force: false);
    await Future<void>.delayed(const Duration(milliseconds: 500));

    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (!await _isExecutableBlockingOverwrite(exe)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }

    await terminateProcess(exe);
    if (installRootPath != null && installRootPath.trim().isNotEmpty) {
      await _killProcessesMatchingPath(installRootPath.trim(), force: true);
    }
    await _killProcessesMatchingPath(exe, force: true);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    return !await _isExecutableBlockingOverwrite(exe);
  }

  /// Before committing overwrite: whether a process still blocks, using executable/bundle path only (no display-name fuzzy match).
  Future<bool> _isExecutableBlockingOverwrite(String executablePath) async {
    final exe = executablePath.trim();
    if (exe.isEmpty) return false;
    if (Platform.isMacOS && exe.endsWith('.app')) {
      return _anyProcessMatchingPath(exe);
    }
    return checkProcessRunning(exe);
  }

  Future<void> _gracefulQuitMacOSBundle(String appPath) async {
    if (!appPath.endsWith('.app')) return;
    final displayName = path.basenameWithoutExtension(appPath);
    try {
      await Process.run('osascript', [
        '-e',
        'tell application "$displayName" to quit',
      ]);
    } catch (_) {}
    try {
      await Process.run('killall', [displayName]);
    } catch (_) {}
  }

  Future<bool> _anyProcessMatchingPath(String pathPattern) async {
    final pattern = pathPattern.trim();
    if (pattern.isEmpty) return false;
    if (Platform.isWindows) {
      return checkProcessRunning(pattern);
    }
    try {
      final self = pid;
      final pgrep = await Process.run('pgrep', ['-f', _pgrepLiteralPattern(pattern)]);
      if (pgrep.exitCode != 0) return false;
      final pids = pgrep.stdout
          .toString()
          .trim()
          .split(RegExp(r'\s+'))
          .where((p) => p.isNotEmpty && p != '$self');
      return pids.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> _killProcessesMatchingPath(
    String pathPattern, {
    required bool force,
  }) async {
    if (Platform.isWindows) {
      await terminateProcess(pathPattern);
      return;
    }
    try {
      final pgrep = await Process.run('pgrep', ['-f', _pgrepLiteralPattern(pathPattern)]);
      if (pgrep.exitCode != 0) return;
      final signal = force ? '-9' : '-TERM';
      final self = pid;
      for (final proc in pgrep.stdout.toString().trim().split(RegExp(r'\s+'))) {
        if (proc.isEmpty || proc == '$self') continue;
        await Process.run('kill', [signal, proc]);
      }
    } catch (e) {
      _logger.fine('Failed to kill process by path: $pathPattern $e');
    }
  }

  /// Terminate the app process
  /// [appPath] app path
  /// Returns true on successful termination
  Future<bool> terminateProcess(String appPath) async {
    try {
      if (Platform.isMacOS) {
        return await _terminateMacOS(appPath);
      } else if (Platform.isWindows) {
        return await _terminateWindows(appPath);
      } else if (Platform.isLinux) {
        return await _terminateLinux(appPath);
      }
      return false;
    } catch (e) {
      _logger.severe('Failed to terminate process', e);
      return false;
    }
  }

  /// macOS terminate process
  Future<bool> _terminateMacOS(String appPath) async {
    // For a .app package, extract the app name
    String appName;
    if (appPath.endsWith('.app')) {
      appName = path.basenameWithoutExtension(appPath);
    } else {
      appName = path.basename(appPath);
    }
    
    // Terminate the process with pkill
    try {
      final result = await Process.run('pkill', ['-x', appName]);
      if (result.exitCode == 0) {
        _logger.info('Process terminated: $appName');
        return true;
      }
    } catch (_) {
      // The exact pkill match failed
    }
    
    // Fallback method: use killall
    try {
      final result = await Process.run('killall', [appName]);
      if (result.exitCode == 0) {
        _logger.info('Process terminated via killall: $appName');
        return true;
      }
    } catch (_) {
      // killall failed
    }

    // Command lines / child processes may still reference the absolute .app path (e.g. MLX Launcher + Python runtime)
    try {
      final pgrep = await Process.run('pgrep', ['-f', _pgrepLiteralPattern(appPath)]);
      if (pgrep.exitCode == 0 && pgrep.stdout.toString().trim().isNotEmpty) {
        await _killProcessesMatchingPath(appPath, force: false);
        _logger.info('Process killed by path: $appPath');
        return true;
      }
    } catch (_) {}

    if (_isNativeInstallerArtifactPath(appPath)) {
      try {
        final pgrep = await Process.run('pgrep', ['-f', _pgrepLiteralPattern(appPath)]);
        if (pgrep.exitCode == 0) {
          final pids = pgrep.stdout.toString().trim().split(RegExp(r'\s+'));
          for (final pid in pids) {
            if (pid.isEmpty) continue;
            await Process.run('kill', ['-TERM', pid]);
          }
          return true;
        }
      } catch (_) {}
    }
    
    return false;
  }

  static bool _isNativeInstallerArtifactPath(String appPath) {
    final lower = appPath.toLowerCase();
    return lower.endsWith('.dmg') ||
        lower.endsWith('.pkg') ||
        lower.endsWith('.msi') ||
        lower.endsWith('.exe');
  }

  /// Before catalog overwrite: detach disk images and stop processes still using the installer artifact path.
  Future<void> stopNativeInstallerDelivery(String installerPath) async {
    final trimmed = installerPath.trim();
    if (trimmed.isEmpty) return;

    try {
      if (Platform.isMacOS) {
        await _detachMacOSDiskImagesForImagePath(trimmed);
      }
      if (await checkProcessRunning(trimmed)) {
        await terminateProcess(trimmed);
      }
    } catch (e, st) {
      _logger.warning('Failed to kill installer delivery process: $trimmed', e, st);
    }
  }

  Future<void> _detachMacOSDiskImagesForImagePath(String imagePath) async {
    final result = await Process.run('hdiutil', ['info']);
    if (result.exitCode != 0) return;

    final target = path.normalize(imagePath);
    final blocks = result.stdout.toString().split(RegExp(r'^={5,}', multiLine: true));
    for (final block in blocks) {
      String? blockImage;
      final devNodes = <String>[];
      for (final line in block.split('\n')) {
        final t = line.trim();
        if (t.startsWith('image-path')) {
          final raw = t.substring(t.indexOf(':') + 1).trim();
          if (raw.isNotEmpty) {
            blockImage = path.normalize(raw);
          }
        }
        final devMatch = RegExp(r'^(/dev/disk\d+)').firstMatch(t);
        if (devMatch != null) {
          devNodes.add(devMatch.group(1)!);
        }
      }
      if (blockImage != target || devNodes.isEmpty) continue;

      final disk = devNodes.first.replaceAll(RegExp(r's\d+$'), '');
      final detach = await Process.run('hdiutil', ['detach', disk, '-force']);
      if (detach.exitCode == 0) {
        _logger.info('Disk image detached: $disk ($target)');
      } else {
        _logger.fine('hdiutil detach failed: $disk ${detach.stderr}');
      }
    }
  }

  /// Windows terminate process
  Future<bool> _terminateWindows(String appPath) async {
    // Get the executable file name
    String exeName;
    if (appPath.endsWith('.exe')) {
      exeName = path.basename(appPath);
    } else {
      exeName = '${path.basename(appPath)}.exe';
    }
    
    // Terminate the process with taskkill
    try {
      final result = await Process.run('taskkill', ['/IM', exeName, '/F']);
      if (result.exitCode == 0) {
        _logger.info('Process terminated: $exeName');
        return true;
      }
    } catch (_) {
      // taskkill failed
    }
    
    return false;
  }

  /// Linux terminate process
  Future<bool> _terminateLinux(String appPath) async {
    final appName = path.basename(appPath);
    
    // Terminate the process with pkill
    try {
      final result = await Process.run('pkill', ['-x', appName]);
      if (result.exitCode == 0) {
        _logger.info('Process terminated: $appName');
        return true;
      }
    } catch (_) {
      // pkill failed
    }
    
    // Fallback method: use killall
    try {
      final result = await Process.run('killall', [appName]);
      if (result.exitCode == 0) {
        _logger.info('Process terminated via killall: $appName');
        return true;
      }
    } catch (_) {
      // killall failed
    }
    
    return false;
  }
}
