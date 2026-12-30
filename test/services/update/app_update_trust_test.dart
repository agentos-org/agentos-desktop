import 'dart:io';

import 'package:agentos_desktop/services/update/app_update_trust.dart';
import 'package:flutter_test/flutter_test.dart';

/// Guard case: the public key constant must stay consistent with the key file committed with the project,
/// to prevent accidental edits from making old and new clients online unable to verify each other's signatures.
void main() {
  test('Ed25519 公钥常量与 Info.plist 的 SUPublicEDKey 一致', () {
    final plist = File('macos/Runner/Info.plist').readAsStringSync();
    final match = RegExp(
      r'<key>SUPublicEDKey</key>\s*<string>([^<]+)</string>',
    ).firstMatch(plist);
    expect(match, isNotNull, reason: 'Info.plist 必须保留 SUPublicEDKey');
    expect(AppUpdateTrust.edPublicKey, match!.group(1)!.trim());
  });

  test('DSA 公钥常量与 windows/dsa_pub.pem 一致', () {
    final pem = File('windows/dsa_pub.pem').readAsStringSync();
    expect(AppUpdateTrust.dsaPublicKeyPem.trim(), pem.trim());
  });

  test('受信公钥集合同时包含两类公钥', () {
    expect(AppUpdateTrust.trust.edPublicKeys, isNotEmpty);
    expect(AppUpdateTrust.trust.dsaPublicKeysPem, isNotEmpty);
    expect(AppUpdateTrust.trust.hasKeys, isTrue);
  });
}
