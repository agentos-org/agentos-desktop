import 'dart:io';

import '../../apps/_framework/app_info.dart';
import '../../shared/logging/app_logger.dart';
import 'bundled_app_service.dart';
import 'process_monitor_service.dart';

/// AgentOS tray actions for the separately packaged Harness desktop app.
class HarnessTrayHelper {
  HarnessTrayHelper._();

  static final HarnessTrayHelper instance = HarnessTrayHelper._();
  static final _logger = AppLogger.trayService;

  AppInfo? get _app => BundledAppService.instance.bundledApps
      .where((app) => app.id == 'harness' && app.externalPath != null)
      .firstOrNull;

  Future<bool> get isRunning async {
    final app = _app;
    if (app?.externalPath == null) return false;
    return ProcessMonitorService.instance.checkProcessRunning(app!.externalPath!);
  }

  Future<void> open() async {
    final appPath = _app?.externalPath;
    if (appPath == null) {
      _logger.warning('Harness is not installed, cannot launch it from the AgentOS tray');
      return;
    }

    try {
      if (Platform.isMacOS && appPath.endsWith('.app')) {
        final result = await Process.run('open', [appPath]);
        if (result.exitCode != 0) {
          _logger.warning('Failed to open Harness from the AgentOS tray: ${result.stderr}');
        }
      } else {
        await Process.start(appPath, [], mode: ProcessStartMode.detached);
      }
    } catch (error, stackTrace) {
      _logger.severe('Failed to open Harness from the AgentOS tray', error, stackTrace);
    }
  }

  Future<void> quit() async {
    final appPath = _app?.externalPath;
    if (appPath == null) return;
    final stopped = await ProcessMonitorService.instance.terminateProcess(appPath);
    if (!stopped) _logger.warning('Failed to quit Harness from the AgentOS tray');
  }
}
