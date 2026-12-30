import 'package:agentos_desktop/services/remote/web_console_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('buildFinanceWebUrl', () {
    test('points at the finance section of the web settings', () {
      expect(
        buildFinanceWebUrl('https://www.agent-os.net'),
        'https://www.agent-os.net/agentos-web/user?app=settings&section=finance',
      );
    });

    test('upgrade opens the change plan dialog', () {
      expect(
        buildFinanceWebUrl(
          'https://www.agent-os.net',
          action: FinanceWebAction.upgrade,
        ),
        'https://www.agent-os.net/agentos-web/user'
        '?app=settings&section=finance&action=upgrade',
      );
    });

    test('recharge asks for the top up dialog', () {
      expect(
        buildFinanceWebUrl(
          'https://www.agent-os.net',
          action: FinanceWebAction.recharge,
        ),
        'https://www.agent-os.net/agentos-web/user'
        '?app=settings&section=finance&action=recharge',
      );
    });

    test('usageDetails asks for the spending details dialog', () {
      expect(
        buildFinanceWebUrl(
          'https://www.agent-os.net',
          action: FinanceWebAction.usageDetails,
        ),
        'https://www.agent-os.net/agentos-web/user'
        '?app=settings&section=finance&action=usage-details',
      );
    });

    test('no action adds no action parameter', () {
      expect(
        buildFinanceWebUrl(
          'https://www.agent-os.net',
          action: FinanceWebAction.none,
        ),
        isNot(contains('action=')),
      );
    });

    test(
      'trailing slashes and whitespace in the server address are ignored',
      () {
        expect(
          buildFinanceWebUrl('  https://example.com:8443// '),
          'https://example.com:8443/agentos-web/user?app=settings&section=finance',
        );
      },
    );

    test('returns null without a server address', () {
      expect(buildFinanceWebUrl(null), isNull);
      expect(buildFinanceWebUrl('   '), isNull);
    });
  });

  group('buildAccountWebUrl', () {
    test('points at the account section of the web settings', () {
      expect(
        buildAccountWebUrl('https://www.agent-os.net'),
        'https://www.agent-os.net/agentos-web/user?app=settings&section=account',
      );
    });

    test('asks for no dialog by default', () {
      expect(
        buildAccountWebUrl('https://www.agent-os.net'),
        isNot(contains('action=')),
      );
      expect(
        buildAccountWebUrl(
          'https://www.agent-os.net',
          action: AccountWebAction.none,
        ),
        isNot(contains('action=')),
      );
    });

    test('savingsDetails asks for the savings details dialog', () {
      expect(
        buildAccountWebUrl(
          'https://www.agent-os.net',
          action: AccountWebAction.savingsDetails,
        ),
        'https://www.agent-os.net/agentos-web/user'
        '?app=settings&section=account&action=savings-details',
      );
    });

    test(
      'trailing slashes and whitespace in the server address are ignored',
      () {
        expect(
          buildAccountWebUrl('  https://example.com:8443// '),
          'https://example.com:8443/agentos-web/user?app=settings&section=account',
        );
      },
    );

    test('returns null without a server address', () {
      expect(buildAccountWebUrl(null), isNull);
      expect(buildAccountWebUrl('   '), isNull);
    });
  });

  group('buildWebConsoleUrl', () {
    test('normalizes the path and omits an empty query', () {
      expect(
        buildWebConsoleUrl('https://a.b', path: 'subscribe'),
        'https://a.b/agentos-web/subscribe',
      );
    });

    test('encodes query values', () {
      expect(
        buildWebConsoleUrl('https://a.b', query: {'q': 'a b&c'}),
        'https://a.b/agentos-web/user?q=a+b%26c',
      );
    });
  });
}
