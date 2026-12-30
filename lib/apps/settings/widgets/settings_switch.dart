import 'package:flutter/material.dart';

/// Switch used uniformly across the settings pages.
///
/// The size takes the switch on the "About" page as the standard: the outer box is fixed at 44 x 28,
/// and the native [Switch] is scaled internally through [FittedBox].
/// Only the size is unified; the active color is passed in by the caller as needed.
class SettingsSwitch extends StatelessWidget {
  /// Switch width (consistent with the "About" page).
  static const double width = 44;

  /// Switch height (consistent with the "About" page).
  static const double height = 28;

  final bool value;

  /// When null the switch is disabled.
  final ValueChanged<bool>? onChanged;

  /// Track color in the active state.
  final Color? activeTrackColor;

  /// Thumb color in the active state (corresponds to [Switch.activeThumbColor]).
  final Color? activeThumbColor;

  const SettingsSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeTrackColor,
    this.activeThumbColor,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: FittedBox(
        fit: BoxFit.contain,
        child: Switch(
          value: value,
          onChanged: onChanged,
          activeTrackColor: activeTrackColor,
          activeThumbColor: activeThumbColor,
        ),
      ),
    );
  }
}
