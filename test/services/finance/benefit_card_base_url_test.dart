import 'package:agentos_desktop/services/finance/benefit_card_base_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const server = 'https://www.agent-os.net';

  group('resolveBenefitCardBaseUrl', () {
    test('keeps a complete address from the server', () {
      expect(
        resolveBenefitCardBaseUrl('https://api.example.com/agentos-server', server),
        'https://api.example.com/agentos-server',
      );
      expect(
        resolveBenefitCardBaseUrl('  http://10.0.0.5:8080/agentos-server  ', null),
        'http://10.0.0.5:8080/agentos-server',
      );
    });

    test('a relative path is resolved against the logged-in server', () {
      expect(
        resolveBenefitCardBaseUrl('/agentos-server', server),
        'https://www.agent-os.net/agentos-server',
      );
    });

    test('trailing slashes of the server address do not leak into the result', () {
      expect(
        resolveBenefitCardBaseUrl('/agentos-server', 'https://www.agent-os.net//'),
        'https://www.agent-os.net/agentos-server',
      );
    });

    test('a relative path without a server address has no usable value', () {
      expect(resolveBenefitCardBaseUrl('/agentos-server', null), isNull);
      expect(resolveBenefitCardBaseUrl('/agentos-server', '  '), isNull);
    });

    test('nothing from the server means nothing to show', () {
      expect(resolveBenefitCardBaseUrl(null, server), isNull);
      expect(resolveBenefitCardBaseUrl('', server), isNull);
      expect(resolveBenefitCardBaseUrl('   ', server), isNull);
    });

    test('values that are not http addresses are treated as relative', () {
      expect(
        resolveBenefitCardBaseUrl('ftp://example.com/x', server),
        'https://www.agent-os.net/agentos-server',
      );
      expect(
        resolveBenefitCardBaseUrl('agentos-server', server),
        'https://www.agent-os.net/agentos-server',
      );
    });
  });
}
