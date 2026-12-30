/// Agent Store `platforms[].installerDeliveryKind`.
abstract final class CatalogInstallerDeliveryKind {
  CatalogInstallerDeliveryKind._();

  static const String package = 'PACKAGE';
  static const String nativeInstaller = 'NATIVE_INSTALLER';

  /// A missing or unknown value is treated as a zip package (PACKAGE).
  static String normalize(String? raw) {
    final v = raw?.trim().toUpperCase() ?? '';
    if (v == nativeInstaller) return nativeInstaller;
    return package;
  }

  static bool isNativeInstaller(String? raw) =>
      normalize(raw) == nativeInstaller;
}
