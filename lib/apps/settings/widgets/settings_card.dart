import 'package:flutter/material.dart';

/// Colors shared by the settings cards, resolved for the current brightness.
class SettingsPalette {
  final bool isDark;

  const SettingsPalette._(this.isDark);

  factory SettingsPalette.of(BuildContext context) =>
      SettingsPalette._(Theme.of(context).brightness == Brightness.dark);

  static const Color blue = Color(0xFF007AFF);
  static const Color green = Color(0xFF34C759);
  static const Color orange = Color(0xFFFF9500);
  static const Color red = Color(0xFFFF3B30);

  Color get card => isDark ? const Color(0xFF2C2C2E) : Colors.white;

  Color get primaryText => isDark ? Colors.white : const Color(0xFF1D1D1F);

  Color get secondaryText => isDark ? Colors.white70 : const Color(0xFF6E6E73);

  Color get tertiaryText => isDark ? Colors.white54 : const Color(0xFF9A9AA0);

  Color get divider => isDark ? Colors.white12 : const Color(0xFFF0F0F2);

  /// Subtle fill for chips, tiles and progress tracks.
  Color get subtleFill =>
      isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFF2F2F7);

  /// Surface of a cell nested in a [subtleFill] tile (e.g. an API key in a benefit card tile): one
  /// step lighter than the tile itself instead of the flat [card] color, which would be pure white
  /// in the light theme and darker than the tile in the dark theme.
  Color get insetCard =>
      isDark ? const Color(0xFF48484A) : const Color(0xFFFBFBFD);

  /// Fill of a progress bar that is shown but currently unusable (muted gray instead of a status color).
  Color get disabledFill =>
      isDark ? Colors.white.withValues(alpha: 0.24) : const Color(0xFFC7C7CC);
}

/// Card surface used by the settings pages (same look as the other settings panels).
BoxDecoration settingsCardDecoration(BuildContext context) {
  final palette = SettingsPalette.of(context);
  return BoxDecoration(
    color: palette.card,
    borderRadius: BorderRadius.circular(14),
    boxShadow: [
      BoxShadow(
        color: palette.isDark
            ? Colors.black.withValues(alpha: 0.3)
            : Colors.black.withValues(alpha: 0.04),
        blurRadius: 12,
        offset: const Offset(0, 4),
      ),
    ],
  );
}

/// A rounded card with the standard settings padding.
class SettingsCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const SettingsCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: settingsCardDecoration(context),
      child: child,
    );
  }
}

/// Thin separator between sections inside a card.
class SettingsCardDivider extends StatelessWidget {
  const SettingsCardDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Divider(
        height: 1,
        thickness: 1,
        color: SettingsPalette.of(context).divider,
      ),
    );
  }
}
