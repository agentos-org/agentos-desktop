import 'package:agentos_updater/agentos_updater.dart';

/// Trusted public keys used for update package signature verification
///
/// These two public keys are exactly the same as the ones embedded in the already published Sparkle / WinSparkle clients,
/// and the key pairs must not be replaced, otherwise old online clients could not verify new packages and new clients could not verify historical packages.
///
/// - Ed25519 (macOS): consistent with `SUPublicEDKey` of `macos/Runner/Info.plist`
/// - DSA (Windows): consistent with `windows/dsa_pub.pem`
///
/// `test/services/update/app_update_trust_test.dart` verifies that the constants are consistent with the files above.
class AppUpdateTrust {
  AppUpdateTrust._();

  /// macOS Ed25519 public key (base64)
  static const String edPublicKey =
      'pqEpcKMiDQLiVdQc21JSoevqZdGlpAyulel09S33Mf0=';

  /// Windows DSA public key (PEM)
  static const String dsaPublicKeyPem = '''
-----BEGIN PUBLIC KEY-----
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
e1NHcy/4kl1ufb/aYFhOg3B1zx9cYnM=
-----END PUBLIC KEY-----
''';

  /// Set of trusted public keys used by the updater
  static const UpdateTrust trust = UpdateTrust(
    edPublicKeys: [edPublicKey],
    dsaPublicKeysPem: [dsaPublicKeyPem],
  );
}
