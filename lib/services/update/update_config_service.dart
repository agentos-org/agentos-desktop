import 'package:logging/logging.dart';

import 'package:agentos_runtime/agentos_runtime.dart' hide AppLogger;

import '../../shared/logging/app_logger.dart';

/// Update server configuration persistence service
///
/// Manages the auto-update server address. The hard-coded address in [UpdateConfig] is used by default,
/// and users can override it on the version debug page.
/// Data is stored in [HiveStorage.updateServerConfigBox]; versions before 0.4.0 will, during the
/// MigrationRunner phase, write the old `<appSupportDir>/update_server_config.json`
/// into this Box automatically.
class UpdateConfigService {
  UpdateConfigService._internal();

  static final UpdateConfigService instance = UpdateConfigService._internal();

  static final Logger _logger = AppLogger.getLogger('UpdateConfigService');

  static const String _keyUseCustomServer = 'useCustomServer';
  static const String _keyCustomServerAddress = 'customServerAddress';

  bool _useCustomServer = false;
  String _customServerAddress = '';

  bool get useCustomServer => _useCustomServer;

  String get customServerAddress => _customServerAddress;

  /// Initialize: load the configuration from Hive
  Future<void> initialize() async {
    try {
      final box = HiveStorage.updateServerConfigBox;
      final useCustom = box.get(_keyUseCustomServer);
      if (useCustom is bool) _useCustomServer = useCustom;
      final address = box.get(_keyCustomServerAddress);
      if (address is String) _customServerAddress = address;
    } catch (e) {
      _logger.warning('Failed to load update server config from Hive: $e');
    }
    _logger.info(
      'Update server config loaded, useCustom=$_useCustomServer, '
      'customAddress=$_customServerAddress',
    );
  }

  /// Set whether to use a custom update server, and persist it
  Future<void> setUseCustomServer(bool value) async {
    _useCustomServer = value;
    try {
      await HiveStorage.updateServerConfigBox.put(_keyUseCustomServer, value);
    } catch (e) {
      _logger.warning('Failed to write to Hive (useCustomServer): $e');
    }
    _logger.info('Custom update server toggled: $value');
  }

  /// Set the custom update server address, and persist it
  Future<void> setCustomServerAddress(String address) async {
    _customServerAddress = address;
    try {
      await HiveStorage.updateServerConfigBox
          .put(_keyCustomServerAddress, address);
    } catch (e) {
      _logger.warning('Failed to write to Hive (customServerAddress): $e');
    }
    _logger.info('Custom update server address updated: $address');
  }
}
