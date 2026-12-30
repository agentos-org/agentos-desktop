import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:agentos_runtime/agentos_runtime.dart'
    show Migration053, SupportLayout;

/// Logging configuration class
///
/// Responsible for initializing and configuring the global logging system
/// All logs are written uniformly to the `logs/` subdirectory under the slim cache root (same name as the data root):
///   macOS:   `~/Library/Caches/com.litevar.agentos/logs/`
///   Windows: `%LOCALAPPDATA%/com.litevar.agentos/logs/`
///   Linux:   `~/.cache/com.litevar.agentos/logs/`
class LoggerConfig {
  static bool _initialized = false;
  static bool _disposed = false;
  static IOSink? _fileSink;
  static String? _currentLogDate;
  static String? _logDirPath;
  static Future<void> _writeChain = Future.value();
  static const int _retentionDays = 30;

  /// Set of module names disabled in the console (their logs are still written to files but not shown in the console)
  static final Set<String> _consoleDisabledModules = {};

  /// Global minimum console log level (logs below this level are not output to the console but still written to files)
  static Level _globalConsoleLevel = Level.ALL;

  /// Child process output patterns to filter out of the console (written to files only)
  static final List<RegExp> _quietPatterns = [
    RegExp(r'getVersion'),
    RegExp(r'logRequest.*version', caseSensitive: false),
    RegExp(r'Request getVersion'),
    RegExp(r'Response getVersion'),
    RegExp(r'GET /health'),
    RegExp(r'log_server_r.*request.*GET /health', caseSensitive: false),
  ];

  /// Log root directory (logs/ under the cache directory), for other services to get child process log paths
  static String? get logRootPath => _logDirPath;

  /// Current global console log level
  static Level get globalConsoleLevel => _globalConsoleLevel;

  /// Get the set of console-disabled modules (a read-only copy)
  static Set<String> get consoleDisabledModules =>
      Set.unmodifiable(_consoleDisabledModules);

  /// Set the global minimum console log level (effective only in debug mode)
  static void setGlobalConsoleLevel(Level level) {
    if (!kDebugMode) return;
    _globalConsoleLevel = level;
    _saveSettings();
  }

  /// Check whether a module is enabled in the console
  static bool isConsoleEnabled(String moduleName) {
    return !_consoleDisabledModules.contains(moduleName);
  }

  /// Set the console output switch of a module (effective only in debug mode)
  static void setConsoleEnabled(String moduleName, bool enabled) {
    if (!kDebugMode) return;
    if (enabled) {
      _consoleDisabledModules.remove(moduleName);
    } else {
      _consoleDisabledModules.add(moduleName);
    }
    _saveSettings();
  }

  /// Set the console output switch of all modules in batch (effective only in debug mode)
  static void setAllConsoleEnabled(List<String> moduleNames, bool enabled) {
    if (!kDebugMode) return;
    if (enabled) {
      _consoleDisabledModules.removeAll(moduleNames);
    } else {
      _consoleDisabledModules.addAll(moduleNames);
    }
    _saveSettings();
  }

  /// Get the log directory of the given sub-service, creating it automatically when it does not exist
  static String? getServiceLogDir(String serviceName) {
    if (_logDirPath == null) return null;
    final dir = path.join(_logDirPath!, serviceName);
    Directory(dir).createSync(recursive: true);
    return dir;
  }

  /// Initialize the logging system
  ///
  /// Should be called once at app startup (in the main function)
  static Future<void> initialize({
    Level level = Level.ALL,
    bool includeTimestamp = true,
    bool includeLevel = true,
    bool includeLoggerName = true,
  }) async {
    if (_initialized) return;
    _disposed = false;

    // Set the root log level
    Logger.root.level = kDebugMode ? Level.ALL : Level.INFO;

    await _initLogDir();

    // Configure the log output handler
    Logger.root.onRecord.listen((record) {
      final buffer = StringBuffer();

      if (includeTimestamp) {
        final time = record.time;
        final timeStr =
            '${time.hour.toString().padLeft(2, '0')}:'
            '${time.minute.toString().padLeft(2, '0')}:'
            '${time.second.toString().padLeft(2, '0')}.'
            '${time.millisecond.toString().padLeft(3, '0')}';
        buffer.write('[$timeStr] ');
      }

      if (includeLevel) {
        buffer.write('[${_formatLevel(record.level)}] ');
      }

      if (includeLoggerName && record.loggerName.isNotEmpty) {
        buffer.write('[${record.loggerName}] ');
      }

      buffer.write(record.message);

      if (record.error != null) {
        buffer.write(' Error: ${record.error}');
      }

      if (record.stackTrace != null) {
        buffer.write('\n${record.stackTrace}');
      }

      final logLine = buffer.toString();

      if (kDebugMode) {
        final shouldPrintToConsole = !_isQuietLog(logLine) &&
            !_consoleDisabledModules.contains(record.loggerName) &&
            record.level >= _globalConsoleLevel;
        if (shouldPrintToConsole) {
          // ignore: avoid_print
          print(logLine);
        }
      }

      _writeToFile(logLine);
    });

    _initialized = true;
  }

  /// Initialize the log directory
  static Future<void> _initLogDir() async {
    try {
      final legacyCache = await getApplicationCacheDirectory();
      final cacheDir =
          SupportLayout.canonicalCacheDirFromLegacy(legacyCache.path);
      await Migration053.importLegacyCacheIfNeeded(
        cacheDir: cacheDir,
        legacyCacheDirs: [
          legacyCache.path,
          ...SupportLayout.knownLegacyCacheDirs(),
        ],
      );
      _logDirPath = SupportLayout.logsDir(cacheDir);
      Directory(_logDirPath!).createSync(recursive: true);
      _scheduleFileTask(_rotateSinkIfNeeded);
      _loadSettings();
      _cleanOldLogs();
    } catch (_) {}
  }

  static String get _settingsFilePath =>
      path.join(_logDirPath!, 'log_settings.json');

  /// Load the log console filter settings from a JSON file (effective only in debug mode)
  static void _loadSettings() {
    if (!kDebugMode || _logDirPath == null) return;
    try {
      final file = File(_settingsFilePath);
      if (file.existsSync()) {
        final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        final disabled = json['consoleDisabledModules'] as List<dynamic>?;
        if (disabled != null) {
          _consoleDisabledModules
            ..clear()
            ..addAll(disabled.cast<String>());
        }
        final levelName = json['globalConsoleLevel'] as String?;
        if (levelName != null) {
          _globalConsoleLevel = _levelFromName(levelName);
        }
      }
    } catch (_) {}
  }

  /// Save the log console filter settings to a JSON file (effective only in debug mode)
  static void _saveSettings() {
    if (!kDebugMode || _logDirPath == null) return;
    try {
      final json = {
        'consoleDisabledModules': _consoleDisabledModules.toList(),
        'globalConsoleLevel': _globalConsoleLevel.name,
      };
      File(_settingsFilePath).writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(json),
      );
    } catch (_) {}
  }

  static Level _levelFromName(String name) {
    for (final level in Level.LEVELS) {
      if (level.name == name) return level;
    }
    return Level.ALL;
  }

  /// Decide whether it is a high-frequency status query log that needs to be silenced (not printed to the console)
  static bool _isQuietLog(String logLine) {
    if (!kDebugMode) return false;
    for (final pattern in _quietPatterns) {
      if (pattern.hasMatch(logLine)) return true;
    }
    return false;
  }

  /// Write the log to a file
  static void _writeToFile(String logLine) {
    if (_logDirPath == null || _disposed) return;
    _scheduleFileTask(() async {
      await _rotateSinkIfNeeded();
      _fileSink?.writeln(logLine);
    });
  }

  /// Rotate log files by date
  static Future<void> _rotateSinkIfNeeded() async {
    if (_logDirPath == null) return;
    final today = DateTime.now();
    final dateStr =
        '${today.year}-'
        '${today.month.toString().padLeft(2, '0')}-'
        '${today.day.toString().padLeft(2, '0')}';
    if (dateStr != _currentLogDate) {
      final oldSink = _fileSink;
      final agentosLogDir = path.join(_logDirPath!, 'agentos');
      Directory(agentosLogDir).createSync(recursive: true);
      final file = File(path.join(agentosLogDir, 'agentos_$dateStr.log'));
      _fileSink = file.openWrite(mode: FileMode.append);
      _currentLogDate = dateStr;
      if (oldSink != null) {
        await oldSink.flush();
        await oldSink.close();
      }
    }
  }

  static void _scheduleFileTask(Future<void> Function() task) {
    if (_disposed) return;
    _writeChain = _writeChain.then((_) => task()).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      if (kDebugMode) {
        // ignore: avoid_print
        print('[LoggerConfig] File logging failed: $error\n$stackTrace');
      }
    });
  }

  /// Clear old log files beyond the retention days
  static void _cleanOldLogs() {
    if (_logDirPath == null) return;
    try {
      final agentosLogDir = path.join(_logDirPath!, 'agentos');
      final dir = Directory(agentosLogDir);
      if (!dir.existsSync()) return;
      final cutoff = DateTime.now().subtract(Duration(days: _retentionDays));
      final logFilePattern = RegExp(r'agentos_(\d{4}-\d{2}-\d{2})\.log$');
      for (final entity in dir.listSync()) {
        if (entity is! File) continue;
        final match = logFilePattern.firstMatch(entity.path);
        if (match == null) continue;
        final dateStr = match.group(1)!;
        final fileDate = DateTime.tryParse(dateStr);
        if (fileDate != null && fileDate.isBefore(cutoff)) {
          entity.deleteSync();
        }
      }
    } catch (_) {}
  }

  /// Flush and close the log file output
  static Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    await _writeChain;

    final sink = _fileSink;
    _fileSink = null;
    _currentLogDate = null;

    if (sink != null) {
      await sink.flush();
      await sink.close();
    }
  }

  /// Format the log level name
  static String _formatLevel(Level level) {
    if (level == Level.FINEST) return 'TRACE';
    if (level == Level.FINER) return 'DEBUG';
    if (level == Level.FINE) return 'DEBUG';
    if (level == Level.CONFIG) return 'CONFIG';
    if (level == Level.INFO) return 'INFO';
    if (level == Level.WARNING) return 'WARN';
    if (level == Level.SEVERE) return 'ERROR';
    if (level == Level.SHOUT) return 'FATAL';
    return level.name;
  }

  /// Set the log level of a specific module
  static void setModuleLevel(String moduleName, Level level) {
    Logger(moduleName).level = level;
  }

  /// Disable the logs of a specific module
  static void disableModule(String moduleName) {
    Logger(moduleName).level = Level.OFF;
  }

  /// Enable the logs of a specific module
  static void enableModule(String moduleName, {Level level = Level.ALL}) {
    Logger(moduleName).level = level;
  }
}
