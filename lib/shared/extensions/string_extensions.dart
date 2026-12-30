/// String extensions

extension StringExtensions on String {
  /// Capitalize the first letter
  String get capitalize {
    if (isEmpty) return this;
    return '${this[0].toUpperCase()}${substring(1)}';
  }

  /// Whether it is empty or blank
  bool get isBlank => trim().isEmpty;

  /// Whether it is neither empty nor blank
  bool get isNotBlank => !isBlank;

  /// Truncate the string
  String truncate(int maxLength, {String suffix = '...'}) {
    if (length <= maxLength) return this;
    return '${substring(0, maxLength - suffix.length)}$suffix';
  }
}
