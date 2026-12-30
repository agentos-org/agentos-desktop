import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../system/system_prefs_service.dart';

/// User preferences for native system notifications.
///
/// Stored in [SystemPrefsService] (Hive systemPrefsBox):
/// - master switch: on by default
/// - hide content: off by default (notification content is shown by default)
/// - mute by source: nothing muted by default
/// - sources that have appeared: used by the settings page to list sources that can be muted
class NotificationPreferences extends ChangeNotifier {
  NotificationPreferences._();

  static final NotificationPreferences instance = NotificationPreferences._();

  static const String _keyEnabled = 'notification.native.enabled';
  static const String _keyHideContent = 'notification.native.hide_content';
  static const String _keyMutedSources = 'notification.native.muted_sources';
  static const String _keyKnownSources = 'notification.native.known_sources';

  /// Upper limit on the number of recorded sources, to prevent abnormal Apps from growing the preference store without bound.
  static const int _maxKnownSources = 64;

  SystemPrefsService get _prefs => SystemPrefsService.instance;

  /// Whether to use native system notifications (when the window is not in the foreground).
  bool get nativeEnabled => _prefs.getBool(_keyEnabled) ?? true;

  /// Whether to hide the title / body / avatar in native notifications, showing only the source.
  bool get hideContent => _prefs.getBool(_keyHideContent) ?? false;

  Set<String> get mutedSources => _readList(_keyMutedSources).toSet();

  /// Notification sources that have appeared (in order of most recent appearance, newest first).
  List<String> get knownSources => _readList(_keyKnownSources);

  bool isMuted(String source) => mutedSources.contains(source);

  Future<void> setNativeEnabled(bool value) async {
    await _prefs.setBool(_keyEnabled, value);
    notifyListeners();
  }

  Future<void> setHideContent(bool value) async {
    await _prefs.setBool(_keyHideContent, value);
    notifyListeners();
  }

  Future<void> setMuted(String source, bool muted) async {
    final next = mutedSources;
    final changed = muted ? next.add(source) : next.remove(source);
    if (!changed) return;
    await _prefs.setString(_keyMutedSources, jsonEncode(next.toList()));
    notifyListeners();
  }

  /// Record a notification source (the settings page lists the mutable Apps based on this).
  Future<void> recordSource(String source) async {
    final trimmed = source.trim();
    if (trimmed.isEmpty) return;
    final current = knownSources;
    if (current.isNotEmpty && current.first == trimmed) return;
    final next = <String>[trimmed, ...current.where((s) => s != trimmed)];
    if (next.length > _maxKnownSources) {
      next.removeRange(_maxKnownSources, next.length);
    }
    final wasKnown = current.contains(trimmed);
    await _prefs.setString(_keyKnownSources, jsonEncode(next));
    if (!wasKnown) notifyListeners();
  }

  List<String> _readList(String key) {
    final raw = _prefs.getString(key);
    if (raw == null || raw.isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toList();
      }
    } catch (_) {}
    return const <String>[];
  }
}
