import 'package:flutter/material.dart';

/// BuildContext extensions

extension ContextExtensions on BuildContext {
  /// Get the screen size
  Size get screenSize => MediaQuery.of(this).size;

  /// Get the screen width
  double get screenWidth => screenSize.width;

  /// Get the screen height
  double get screenHeight => screenSize.height;

  /// Get the theme
  ThemeData get theme => Theme.of(this);

  /// Get the color scheme
  ColorScheme get colorScheme => theme.colorScheme;

  /// Get the text theme
  TextTheme get textTheme => theme.textTheme;

  /// Whether it is dark mode
  bool get isDarkMode => theme.brightness == Brightness.dark;
}
