import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/notification/notification_preferences.dart';
import '../../../services/notification/notification_target_resolver.dart';
import '../widgets/settings_switch.dart';

/// System notification settings (macOS Notification Center / Windows Action Center).
///
/// Divided into two groups:
/// 1. master switch + hide notification content
/// 2. control by source
class NotificationPanel extends StatelessWidget {
  final Color color;

  /// Active color of the switches, consistent with the "About" page.
  static const Color _switchActiveColor = Color(0xFF34C759);

  const NotificationPanel({super.key, required this.color});

  /// Name of the actual current platform (this page is shown only on macOS / Windows).
  static String get _platformName => Platform.isMacOS ? 'macOS' : 'Windows';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final prefs = NotificationPreferences.instance;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.notifications,
                color: Colors.white,
                size: 22,
              ),
            ),
            const SizedBox(width: 16),
            Text(
              'notifNativeTitle'.tr,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 32),
        Expanded(
          child: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: prefs,
              builder: (context, _) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildMainCard(prefs, isDark, titleColor, subtitleColor),
                    const SizedBox(height: 16),
                    _buildSourcesCard(prefs, isDark, titleColor, subtitleColor),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  /// First group: master switch + hide notification content.
  Widget _buildMainCard(
    NotificationPreferences prefs,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
  ) {
    final nativeEnabled = prefs.nativeEnabled;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: _panelDecoration(isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSwitchRow(
            title: 'notifNativeEnabled'.tr,
            subtitle: 'notifNativeDesc'.trParams({'platform': _platformName}),
            value: nativeEnabled,
            onChanged: (v) => prefs.setNativeEnabled(v),
            titleColor: titleColor,
            subtitleColor: subtitleColor,
          ),
          _buildDivider(isDark),
          _buildSwitchRow(
            title: 'notifHideContent'.tr,
            subtitle: 'notifHideContentDesc'.tr,
            value: prefs.hideContent,
            enabled: nativeEnabled,
            onChanged: (v) => prefs.setHideContent(v),
            titleColor: titleColor,
            subtitleColor: subtitleColor,
          ),
        ],
      ),
    );
  }

  /// Second group: control by source.
  Widget _buildSourcesCard(
    NotificationPreferences prefs,
    bool isDark,
    Color titleColor,
    Color subtitleColor,
  ) {
    const resolver = NotificationTargetResolver();
    final nativeEnabled = prefs.nativeEnabled;
    final sources = prefs.knownSources;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: _panelDecoration(isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFF5856D6),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(Icons.tune, color: Colors.white, size: 16),
              ),
              const SizedBox(width: 10),
              Text(
                'notifMutedSources'.tr,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: titleColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'notifMutedSourcesDesc'.tr,
            style: TextStyle(fontSize: 13, color: subtitleColor),
          ),
          const SizedBox(height: 8),
          if (sources.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'notifNoSources'.tr,
                style: TextStyle(fontSize: 13, color: subtitleColor),
              ),
            )
          else
            for (var i = 0; i < sources.length; i++) ...[
              if (i > 0) _buildDivider(isDark),
              _buildSwitchRow(
                title: resolver
                    .resolve(
                      sources[i],
                      // System sources have no dots (such as nearby_transfer), while App sources are bundleIds
                      sourceType: sources[i].contains('.') ? 'app' : 'system',
                    )
                    .displayName,
                subtitle: sources[i],
                value: !prefs.isMuted(sources[i]),
                enabled: nativeEnabled,
                onChanged: (v) => prefs.setMuted(sources[i], !v),
                titleColor: titleColor,
                subtitleColor: subtitleColor,
              ),
            ],
        ],
      ),
    );
  }

  Widget _buildSwitchRow({
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    required Color titleColor,
    required Color subtitleColor,
    bool enabled = true,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: titleColor,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: subtitleColor),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SettingsSwitch(
            value: value,
            onChanged: enabled ? onChanged : null,
            activeTrackColor: _switchActiveColor,
          ),
        ],
      ),
    );
  }

  Widget _buildDivider(bool isDark) {
    return Divider(
      height: 1,
      color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06),
    );
  }

  BoxDecoration _panelDecoration(bool isDark) {
    return BoxDecoration(
      color: isDark ? const Color(0xFF2C2C2E) : Colors.white,
      borderRadius: BorderRadius.circular(14),
      boxShadow: [
        BoxShadow(
          color: isDark
              ? Colors.black.withValues(alpha: 0.3)
              : Colors.black.withValues(alpha: 0.04),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }
}
