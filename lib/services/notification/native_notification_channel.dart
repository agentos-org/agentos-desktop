import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import '../../shared/logging/app_logger.dart';
import 'native_notification_models.dart';

/// [MethodChannel] wrapper for the macOS / Windows native notification bridge.
///
/// Protocol (`dev.agentos.desktop/notification`):
/// - Dart -> native: `initialize`, `show`, `update`, `remove`, `ready`
/// - native -> Dart: `onEvent` (`activated` / `action` / `dismissed`)
///
/// The native layer caches user action events until Dart calls `ready`, guaranteeing no clicks are lost during a cold start.
class NativeNotificationChannel {
  NativeNotificationChannel._();

  static final NativeNotificationChannel instance =
      NativeNotificationChannel._();

  static const MethodChannel _channel = MethodChannel(
    'dev.agentos.desktop/notification',
  );
  static final Logger _logger = AppLogger.getLogger('NativeNotification');

  final StreamController<NativeNotificationEvent> _events =
      StreamController<NativeNotificationEvent>.broadcast();

  bool _handlerInstalled = false;
  NativeNotificationCapabilities _capabilities =
      const NativeNotificationCapabilities.unsupported();

  /// Whether the current platform may support native notifications (macOS / Windows only).
  bool get platformSupported => Platform.isMacOS || Platform.isWindows;

  NativeNotificationCapabilities get capabilities => _capabilities;

  /// User actions on native notifications.
  Stream<NativeNotificationEvent> get events => _events.stream;

  /// Initialize the native bridge and read the capabilities. A failure is treated as unsupported, and the caller falls back to in-app display.
  Future<NativeNotificationCapabilities> initialize() async {
    if (!platformSupported) {
      _capabilities = const NativeNotificationCapabilities.unsupported();
      return _capabilities;
    }
    _installHandler();
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('initialize');
      _capabilities = NativeNotificationCapabilities(
        supported: raw?['supported'] == true,
        supportsProgressUpdate: raw?['supportsProgressUpdate'] == true,
        supportsActions: raw?['supportsActions'] == true,
      );
    } on MissingPluginException {
      _logger.info('Native notification bridge not registered, using in-app notifications');
      _capabilities = const NativeNotificationCapabilities.unsupported();
    } catch (e) {
      _logger.warning('Native notification bridge initialization failed: $e');
      _capabilities = const NativeNotificationCapabilities.unsupported();
    }
    return _capabilities;
  }

  /// Tell the native layer that the Dart-side listener is ready and user action events (including those cached during a cold start) can be delivered.
  Future<void> ready() async {
    if (!_capabilities.supported) return;
    try {
      await _channel.invokeMethod<void>('ready');
    } catch (e) {
      _logger.fine('ready call failed: $e');
    }
  }

  Future<NativeDeliveryStatus> show(Map<String, Object?> request) async {
    if (!_capabilities.supported) return NativeDeliveryStatus.unavailable;
    try {
      final status = await _channel.invokeMethod<String>('show', request);
      return switch (status) {
        'delivered' => NativeDeliveryStatus.delivered,
        'denied' => NativeDeliveryStatus.denied,
        'unavailable' => NativeDeliveryStatus.unavailable,
        _ => _failed(status, request['id']),
      };
    } on MissingPluginException {
      return NativeDeliveryStatus.unavailable;
    } catch (e) {
      _logger.warning('Failed to show native notification: $e');
      return NativeDeliveryStatus.failed;
    }
  }

  /// Native layer convention: on failure it returns `failed: <reason>` (the reason is written to the log as is, for easier troubleshooting).
  ///
  /// For example, when a macOS debug build has no code signature, the authorization request reports `UNErrorDomain code=1`.
  NativeDeliveryStatus _failed(String? status, Object? id) {
    _logger.warning(
      'Native notification delivery failed${id is String ? ' [$id]' : ''}: ${failureReason(status)}',
    );
    return NativeDeliveryStatus.failed;
  }

  /// Extract the failure reason from the native layer's `show` return value.
  @visibleForTesting
  static String failureReason(String? status) {
    final raw = status?.trim() ?? '';
    if (raw.isEmpty) return 'no result from native bridge';
    if (!raw.startsWith('failed')) return 'unexpected result "$raw"';
    final reason = raw
        .substring('failed'.length)
        .replaceFirst(RegExp(r'^\s*:\s*'), '')
        .trim();
    return reason.isEmpty ? 'unknown reason' : reason;
  }

  /// Update progress / text in place (only [NativeNotificationCapabilities.supportsProgressUpdate]).
  Future<void> update(
    String id, {
    double? progress,
    String? statusText,
  }) async {
    if (!_capabilities.supportsProgressUpdate) return;
    try {
      await _channel.invokeMethod<void>('update', <String, Object?>{
        'id': id,
        'progress': ?progress,
        'statusText': ?statusText,
      });
    } catch (e) {
      _logger.fine('Failed to update native notification: $e');
    }
  }

  Future<void> remove(String id) => removeAll(<String>[id]);

  Future<void> removeAll(List<String> ids) async {
    if (!_capabilities.supported || ids.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('remove', <String, Object?>{
        'ids': ids,
      });
    } catch (e) {
      _logger.fine('Failed to withdraw native notification: $e');
    }
  }

  void _installHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onEvent') return null;
      final event = NativeNotificationEvent.fromMap(call.arguments);
      if (event != null && !_events.isClosed) {
        _events.add(event);
      }
      return null;
    });
  }
}
