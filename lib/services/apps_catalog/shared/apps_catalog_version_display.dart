/// Agent Store version number display formatting.
abstract final class AppsCatalogVersionDisplay {
  AppsCatalogVersionDisplay._();

  /// Remove the leading `v` / `V` of the version number (if any), for UI display.
  static String stripLeadingV(String version) {
    final v = version.trim();
    if (v.isEmpty) return v;
    return v.replaceFirst(RegExp(r'^[vV]'), '');
  }
}
