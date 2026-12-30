import 'dart:async';

import 'package:agentos_desktop/apps/settings/panels/account_panel.dart';
import 'package:agentos_desktop/apps/settings/panels/account_plan_card.dart';
import 'package:agentos_desktop/apps/settings/widgets/account_card_parts.dart';
import 'package:agentos_desktop/apps/settings/widgets/settings_card.dart';
import 'package:agentos_desktop/services/finance/finance_models.dart';
import 'package:agentos_desktop/services/finance/finance_repository.dart';
import 'package:agentos_desktop/services/remote/model/account.dart';
import 'package:agentos_desktop/services/remote/remote_api_exception.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'fake_finance_repository.dart';

const _server = 'https://www.agent-os.net';

Widget _app({
  required FakeFinanceRepository repository,
  List<Uri>? opened,
  bool openSucceeds = true,
  Account? account,
  VoidCallback? onLogout,
  VoidCallback? onReloadAccount,
  VoidCallback? onBillingReady,
  Locale locale = const Locale('en', 'US'),
  Brightness? brightness,
}) {
  return GetMaterialApp(
    theme: brightness == null ? null : ThemeData(brightness: brightness),
    translations: AppTranslations(),
    locale: locale,
    fallbackLocale: const Locale('en', 'US'),
    home: Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: AccountPanel(
          account:
              account ??
              Account(
                name: 'Alice',
                email: 'alice@example.com',
                mobile: '13800000000',
              ),
          isLoadingAccount: false,
          serverAddress: _server,
          accessToken: null,
          onLogout: onLogout ?? () {},
          onReloadAccount: onReloadAccount ?? () {},
          onBillingReady: onBillingReady,
          repository: repository,
          openUrl: (uri) async {
            opened?.add(uri);
            return openSucceeds;
          },
        ),
      ),
    ),
  );
}

void _useLargeSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// The switch of the settings row with the given title (rows are located by name because the
/// order of the cards on the page is a layout decision, not behaviour under test).
Finder _switchOf(String title) => find.descendant(
  of: find.ancestor(
    of: find.text(title),
    matching: find.byType(FeatureToggleRow),
  ),
  matching: find.byType(Switch),
);

/// The icon-only link to the web version in the identity card.
Finder _webLink() => find.byTooltip('Open in web version');

/// Filled share and color of the quota bar of one cycle (`wireName` is `5h` or `7d`).
({double fraction, Color? color}) _quotaBar(WidgetTester tester, String wireName) {
  final bar = find.byKey(ValueKey('acctQuotaBar_$wireName'));
  final fill = find.descendant(of: bar, matching: find.byType(FractionallySizedBox));
  final container = tester.widget<Container>(
    find.descendant(of: fill, matching: find.byType(Container)),
  );
  return (
    fraction: tester.widget<FractionallySizedBox>(fill).widthFactor!,
    color: (container.decoration as BoxDecoration).color,
  );
}

/// Quota of a paid plan with the given cycles, as the server would return it.
List<PlanUsage> _planUsage(UsageWindow fiveHours, UsageWindow sevenDays) => [
  PlanUsage(
    planId: 'pro',
    nameZh: '专业版',
    nameEn: 'Pro Monthly',
    windows: [fiveHours, sevenDays],
  ),
];

/// Opens the web version through the icon and comes back to the app, which makes the panel
/// reload its billing data.
Future<void> _openWebAndReturn(WidgetTester tester) async {
  await tester.tap(_webLink());
  await tester.pump();
  const codec = StringCodec();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/lifecycle',
    codec.encodeMessage('AppLifecycleState.resumed'),
    (_) {},
  );
  await tester.pumpAndSettle();
}

/// Lets the toast shown by [NotificationService] expire so no timer stays pending.
Future<void> _drainToasts(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows a compact identity card with contact and log out', (
    tester,
  ) async {
    _useLargeSurface(tester);
    var loggedOut = false;
    await tester.pumpWidget(
      _app(
        repository: FakeFinanceRepository(),
        onLogout: () => loggedOut = true,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('alice@example.com'), findsOneWidget);
    expect(find.text('13800000000'), findsOneWidget);

    await tester.tap(find.text('Logout'));
    expect(loggedOut, isTrue);
  });

  testWidgets(
    'groups plan, quota and auto-renew in one card and money in another',
    (tester) async {
      _useLargeSurface(tester);
      await tester.pumpWidget(_app(repository: FakeFinanceRepository()));
      await tester.pumpAndSettle();

      // Plan card.
      expect(find.text('Pro Monthly'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Monthly · ¥10'), findsOneWidget);
      expect(find.text('Plan quota'), findsOneWidget);
      expect(find.text('22.78% left'), findsOneWidget);
      expect(find.text('0% · Used up'), findsOneWidget);
      expect(find.text('Auto-renew subscription'), findsOneWidget);
      expect(find.text('Change plan'), findsOneWidget);

      // Balance card.
      expect(find.text('¥13.10'), findsOneWidget);
      expect(find.text('Incl. ¥4.85 gift'), findsOneWidget);
      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Pay as you go'), findsOneWidget);
      expect(find.text('Top up'), findsOneWidget);
    },
  );

  testWidgets(
    'an untouched 5-hour cycle is muted and explained while the 7-day quota is used up',
    (tester) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..planUsages = _planUsage(
          const UsageWindow(
            kind: UsageWindowKind.fiveHours,
            remainingPercentage: 100,
            resetAt: null,
          ),
          UsageWindow(
            kind: UsageWindowKind.sevenDays,
            remainingPercentage: 0,
            resetAt: DateTime(2026, 11, 24, 16, 34),
          ),
        );
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      // The 5-hour row keeps its own number, but is gray and says why it cannot be used.
      expect(find.text('100% left'), findsOneWidget);
      expect(
        find.text('Unavailable while the 7-day quota is used up'),
        findsOneWidget,
      );
      final palette = SettingsPalette.of(tester.element(find.byType(AccountPanel)));
      final five = _quotaBar(tester, '5h');
      expect(five.fraction, 1.0);
      expect(five.color, palette.disabledFill);
      expect(five.color, isNot(SettingsPalette.green));

      // The used-up badge and the reset time stay on the 7-day row only.
      expect(find.text('0% · Used up'), findsOneWidget);
      expect(find.text('Resets at 2026/11/24 16:34'), findsOneWidget);
      expect(_quotaBar(tester, '7d').fraction, 0.0);
    },
  );

  testWidgets(
    'the 5-hour cycle keeps its status color and has no hint while the 7-day quota remains',
    (tester) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..planUsages = _planUsage(
          const UsageWindow(
            kind: UsageWindowKind.fiveHours,
            remainingPercentage: 100,
            resetAt: null,
          ),
          UsageWindow(
            kind: UsageWindowKind.sevenDays,
            remainingPercentage: 60,
            resetAt: DateTime(2026, 11, 24, 16, 34),
          ),
        );
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      expect(find.text('100% left'), findsOneWidget);
      expect(find.text('60% left'), findsOneWidget);
      expect(find.text('Unavailable while the 7-day quota is used up'), findsNothing);
      expect(_quotaBar(tester, '5h').color, SettingsPalette.green);
      expect(_quotaBar(tester, '7d').color, SettingsPalette.green);
    },
  );

  testWidgets(
    'a 5-hour cycle that is already used up is also marked as blocked by the 7-day quota',
    (tester) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..planUsages = _planUsage(
          const UsageWindow(
            kind: UsageWindowKind.fiveHours,
            remainingPercentage: 0,
            resetAt: null,
          ),
          const UsageWindow(
            kind: UsageWindowKind.sevenDays,
            remainingPercentage: 0,
            resetAt: null,
          ),
        );
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      expect(find.text('0% left'), findsOneWidget);
      expect(find.text('0% · Used up'), findsOneWidget);
      expect(
        find.text('Unavailable while the 7-day quota is used up'),
        findsOneWidget,
      );
    },
  );

  testWidgets('the blocked 5-hour hint is translated under the Chinese locale', (
    tester,
  ) async {
    _useLargeSurface(tester);
    // Default fake quota: 5 hours 22.78% left, 7 days used up.
    await tester.pumpWidget(
      _app(
        repository: FakeFinanceRepository(),
        locale: const Locale('zh', 'CN'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('剩余 22.78%'), findsOneWidget);
    expect(find.text('受 7 天额度限制，暂不可用'), findsOneWidget);
  });

  testWidgets(
    'the spending overview shows two decimals and keeps the exact amount in the tooltip',
    (tester) async {
      _useLargeSurface(tester);
      await tester.pumpWidget(_app(repository: FakeFinanceRepository()));
      await tester.pumpAndSettle();

      // Today 0.514772 fen and pending 0.84387225 fen both round to one cent.
      expect(find.text('¥0.01'), findsNWidgets(2));
      expect(find.text('¥5.08'), findsOneWidget);
      for (final precise in ['¥0.00514772', '¥5.078502348', '¥0.0084387225']) {
        expect(find.text(precise), findsNothing, reason: 'not on the overview');
        expect(
          find.byTooltip(precise),
          findsOneWidget,
          reason: 'exact value on hover',
        );
      }

      // Money that already has two decimals keeps its plain form and needs no tooltip.
      expect(find.text('¥13.10'), findsOneWidget);
      expect(find.byTooltip('¥13.10'), findsNothing);
    },
  );

  testWidgets('has no section title and shows the balance above the plan', (
    tester,
  ) async {
    _useLargeSurface(tester);
    await tester.pumpWidget(_app(repository: FakeFinanceRepository()));
    await tester.pumpAndSettle();

    expect(find.text('Subscription & usage'), findsNothing);

    final balanceTop = tester.getTopLeft(find.text('Balance')).dy;
    final planTop = tester.getTopLeft(find.text('Current plan')).dy;
    expect(balanceTop, lessThan(planTop));
    // Everything money related stays above the plan card, nothing of it below.
    expect(tester.getTopLeft(find.text('Pay as you go')).dy, lessThan(planTop));
    expect(
      tester.getTopLeft(find.text('Auto-renew subscription')).dy,
      greaterThan(planTop),
    );
  });

  for (final locale in [const Locale('en', 'US'), const Locale('zh', 'CN')]) {
    testWidgets(
      'fits the narrowest settings window without overflow (${locale.languageCode})',
      (tester) async {
        _useLargeSurface(tester);
        final repository = FakeFinanceRepository()
          ..subscription = CurrentSubscription(
            planId: 'pro',
            nameZh: '专业版年度订阅尊享套餐',
            nameEn: 'Professional yearly subscription deluxe plan',
            planType: SubscriptionPlanType.paid,
            billingCycle: BillingCycle.yearly,
            priceFen: 99900,
            endTime: DateTime(2027, 11, 17, 8, 5),
          )
          ..summary = const UsageSummary(
            todayFen: '123456789.1234567',
            recent7DaysFen: '987654321.7654321',
          )
          ..planUsages = [
            const PlanUsage(
              planId: 'pro',
              nameZh: '专业版',
              nameEn: 'Pro',
              windows: [
                UsageWindow(
                  kind: UsageWindowKind.fiveHours,
                  remainingPercentage: 0,
                  resetAt: null,
                ),
                UsageWindow(
                  kind: UsageWindowKind.sevenDays,
                  remainingPercentage: 0,
                  resetAt: null,
                ),
              ],
            ),
            const PlanUsage(
              planId: 'free',
              nameZh: '免费套餐（备用额度）',
              nameEn: 'Free fallback plan with a long name',
              windows: [
                UsageWindow(
                  kind: UsageWindowKind.fiveHours,
                  remainingPercentage: 33.33,
                  resetAt: null,
                ),
              ],
            ),
          ]
          ..payAsYouGo = const PayAsYouGoPolicy(
            strategy: PayAsYouGoStrategy.persistent,
            active: false,
            available: true,
          );

        await tester.pumpWidget(
          GetMaterialApp(
            translations: AppTranslations(),
            locale: locale,
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(24),
                child: SizedBox(
                  width: 552,
                  child: AccountPanel(
                    account: Account(
                      name: 'A very long account display name that keeps going',
                      email: 'a.very.long.email.address.for.testing@example-domain.com',
                      mobile: '13800000000',
                    ),
                    isLoadingAccount: false,
                    serverAddress: _server,
                    accessToken: null,
                    onLogout: () {},
                    onReloadAccount: () {},
                    repository: repository,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(AccountPanel), findsOneWidget);
      },
    );
  }

  testWidgets(
    'Chinese plan name and labels are used under the Chinese locale',
    (tester) async {
      _useLargeSurface(tester);
      await tester.pumpWidget(
        _app(
          repository: FakeFinanceRepository(),
          locale: const Locale('zh', 'CN'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('专业版'), findsOneWidget);
      expect(find.text('生效中'), findsOneWidget);
      expect(find.text('更换套餐'), findsOneWidget);
      expect(find.text('充值'), findsOneWidget);
      expect(find.text('剩余 22.78%'), findsOneWidget);
    },
  );

  testWidgets('a free account shows no auto-renew row and the free plan hint', (
    tester,
  ) async {
    _useLargeSurface(tester);
    final repository = FakeFinanceRepository()..subscription = null;
    await tester.pumpWidget(_app(repository: repository));
    await tester.pumpAndSettle();

    expect(find.text('Free plan'), findsOneWidget);
    expect(find.text('Basic features included'), findsOneWidget);
    expect(find.text('Auto-renew subscription'), findsNothing);
  });

  testWidgets('change plan and top up open the web console in the browser', (
    tester,
  ) async {
    _useLargeSurface(tester);
    final opened = <Uri>[];
    await tester.pumpWidget(
      _app(repository: FakeFinanceRepository(), opened: opened),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Change plan'));
    await tester.pump();
    await tester.tap(find.text('Top up'));
    await tester.pump();

    expect(opened.map((e) => e.toString()), [
      '$_server/agentos-web/user?app=settings&section=finance&action=upgrade',
      '$_server/agentos-web/user?app=settings&section=finance&action=recharge',
    ]);
  });

  testWidgets('the icon in the identity card opens the finance page of the web version', (
    tester,
  ) async {
    _useLargeSurface(tester);
    final opened = <Uri>[];
    await tester.pumpWidget(
      _app(repository: FakeFinanceRepository(), opened: opened),
    );
    await tester.pumpAndSettle();

    await tester.tap(_webLink());
    await tester.pump();

    // No `action`: it only shows the finance section, no dialog is requested.
    expect(opened.map((e) => e.toString()), [
      '$_server/agentos-web/user?app=settings&section=finance',
    ]);
  });

  testWidgets('the identity card shows a single icon, the one of top up and change plan', (
    tester,
  ) async {
    _useLargeSurface(tester);
    await tester.pumpWidget(_app(repository: FakeFinanceRepository()));
    await tester.pumpAndSettle();

    final header = find.ancestor(
      of: find.text('Logout'),
      matching: find.byType(SettingsCard),
    );
    final icons = find.descendant(of: header, matching: find.byType(IconButton));
    expect(icons, findsOneWidget);

    // The very same icon as the "Top up" and "Change plan" buttons.
    final headerIcon = tester.widget<Icon>(
      find.descendant(of: icons, matching: find.byType(Icon)),
    );
    expect(headerIcon.icon, webLinkIcon);
    for (final label in ['Top up', 'Change plan']) {
      final buttonIcon = tester.widget<Icon>(
        find.descendant(
          of: find.ancestor(of: find.text(label), matching: find.byType(OutlinedButton)),
          matching: find.byType(Icon),
        ),
      );
      expect(buttonIcon.icon, headerIcon.icon, reason: label);
    }

    // The refresh icon is gone.
    expect(find.byIcon(Icons.refresh), findsNothing);
    expect(find.byTooltip('Refresh'), findsNothing);
  });

  testWidgets('top up and change plan share the same outlined button style', (
    tester,
  ) async {
    _useLargeSurface(tester);
    await tester.pumpWidget(_app(repository: FakeFinanceRepository()));
    await tester.pumpAndSettle();

    Finder buttonOf<T extends Widget>(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is T),
    );

    for (final label in ['Top up', 'Change plan']) {
      expect(buttonOf<OutlinedButton>(label), findsOneWidget, reason: label);
      expect(buttonOf<FilledButton>(label), findsNothing, reason: label);
    }

    final topUp = tester.widget<OutlinedButton>(
      buttonOf<OutlinedButton>('Top up'),
    );
    final changePlan = tester.widget<OutlinedButton>(
      buttonOf<OutlinedButton>('Change plan'),
    );
    final topUpStyle = topUp.style!;
    final changePlanStyle = changePlan.style!;
    expect(
      topUpStyle.foregroundColor?.resolve({}),
      changePlanStyle.foregroundColor?.resolve({}),
    );
    expect(topUpStyle.side?.resolve({}), changePlanStyle.side?.resolve({}));
    expect(
      topUpStyle.padding?.resolve({}),
      changePlanStyle.padding?.resolve({}),
    );
  });

  testWidgets('shows an error toast when the browser cannot be opened', (
    tester,
  ) async {
    _useLargeSurface(tester);
    final opened = <Uri>[];
    await tester.pumpWidget(
      _app(
        repository: FakeFinanceRepository(),
        opened: opened,
        openSucceeds: false,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Top up'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(opened, hasLength(1));
    expect(find.text('Unable to open the web page'), findsOneWidget);
    await _drainToasts(tester);
  });

  testWidgets('hides the billing section on servers without billing', (
    tester,
  ) async {
    _useLargeSurface(tester);
    final repository = FakeFinanceRepository()
      ..subscriptionError = const FinanceUnsupportedException();
    await tester.pumpWidget(_app(repository: repository));
    await tester.pumpAndSettle();

    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Top up'), findsNothing);
    expect(find.text('Change plan'), findsNothing);
    expect(find.text('Subscription & usage'), findsNothing);
  });

  testWidgets('a load failure offers a retry that reloads', (tester) async {
    _useLargeSurface(tester);
    final repository = FakeFinanceRepository()
      ..balanceError = Exception('offline');
    await tester.pumpWidget(_app(repository: repository));
    await tester.pumpAndSettle();

    expect(
      find.text('Failed to load subscription and balance'),
      findsOneWidget,
    );
    expect(find.text('offline'), findsOneWidget);

    repository.balanceError = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('Failed to load subscription and balance'), findsNothing);
    expect(find.text('¥13.10'), findsOneWidget);
  });

  testWidgets('losing the login on reload removes the balance and plan cards', (
    tester,
  ) async {
    _useLargeSurface(tester);
    final repository = FakeFinanceRepository();
    await tester.pumpWidget(_app(repository: repository));
    await tester.pumpAndSettle();
    expect(find.text('¥13.10'), findsOneWidget);
    expect(find.text('Top up'), findsOneWidget);
    expect(find.text('Change plan'), findsOneWidget);

    repository.balanceError = const RemoteAuthException(
      RemoteAuthFailure.notAuthenticated,
      'Not logged in or the server is unavailable',
    );
    await _openWebAndReturn(tester);

    // Nothing of the account's billing may stay on screen next to the error.
    expect(find.text('¥13.10'), findsNothing);
    expect(find.text('Top up'), findsNothing);
    expect(find.text('Change plan'), findsNothing);
    expect(
      find.text('Failed to load subscription and balance'),
      findsOneWidget,
    );
    expect(
      find.text('Not logged in or the server is unavailable'),
      findsOneWidget,
    );
    expect(_webLink(), findsNothing);

    // Once signed in again, the retry brings the cards back.
    repository.balanceError = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('¥13.10'), findsOneWidget);
  });

  testWidgets('a network failure on reload keeps the cards and shows a notice', (
    tester,
  ) async {
    _useLargeSurface(tester);
    final repository = FakeFinanceRepository();
    await tester.pumpWidget(_app(repository: repository));
    await tester.pumpAndSettle();

    repository.balanceError = Exception('offline');
    await _openWebAndReturn(tester);

    expect(find.text('¥13.10'), findsOneWidget);
    expect(find.text('offline'), findsOneWidget);
    expect(find.text('Failed to load subscription and balance'), findsNothing);
  });

  testWidgets('coming back from the web version reloads the billing data', (
    tester,
  ) async {
    _useLargeSurface(tester);
    final repository = FakeFinanceRepository();
    await tester.pumpWidget(_app(repository: repository));
    await tester.pumpAndSettle();
    expect(repository.balanceCalls, 1);

    await _openWebAndReturn(tester);

    expect(repository.balanceCalls, 2);
  });

  testWidgets('the web icon sits next to log out', (tester) async {
    _useLargeSurface(tester);
    await tester.pumpWidget(_app(repository: FakeFinanceRepository()));
    await tester.pumpAndSettle();

    final webLink = _webLink();
    final logout = find.text('Logout');
    expect(webLink, findsOneWidget);
    expect(tester.getCenter(webLink).dx, lessThan(tester.getCenter(logout).dx));
    expect(
      (tester.getCenter(webLink).dy - tester.getCenter(logout).dy).abs(),
      lessThan(8),
    );
  });

  testWidgets('there is no web icon on servers without billing', (
    tester,
  ) async {
    _useLargeSurface(tester);
    final repository = FakeFinanceRepository()
      ..subscriptionError = const FinanceUnsupportedException();
    await tester.pumpWidget(_app(repository: repository));
    await tester.pumpAndSettle();

    expect(_webLink(), findsNothing);
  });

  testWidgets('a spinner replaces the web icon while the data reloads', (
    tester,
  ) async {
    _useLargeSurface(tester);
    final repository = FakeFinanceRepository();
    await tester.pumpWidget(_app(repository: repository));
    await tester.pumpAndSettle();

    final gate = Completer<void>();
    repository.balanceGate = () => gate.future;
    await tester.tap(_webLink());
    await tester.pump();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/lifecycle',
      const StringCodec().encodeMessage('AppLifecycleState.resumed'),
      (_) {},
    );
    await tester.pump();

    // Still a single element in that spot: the spinner, not the icon next to it.
    expect(_webLink(), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(_webLink(), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  group('window fitting hook', () {
    testWidgets(
      'is called once when the billing cards appear, not on reload',
      (tester) async {
        _useLargeSurface(tester);
        var ready = 0;
        final gate = Completer<void>();
        final repository = FakeFinanceRepository()
          ..balanceGate = () => gate.future;
        await tester.pumpWidget(
          _app(repository: repository, onBillingReady: () => ready++),
        );
        await tester.pump();
        expect(ready, 0, reason: 'nothing is shown while loading');

        gate.complete();
        await tester.pumpAndSettle();
        expect(ready, 1);

        repository.balanceGate = null;
        await _openWebAndReturn(tester);
        expect(repository.balanceCalls, 2);
        expect(ready, 1);
      },
    );

    testWidgets('is not called on servers without billing', (tester) async {
      _useLargeSurface(tester);
      var ready = 0;
      final repository = FakeFinanceRepository()
        ..subscriptionError = const FinanceUnsupportedException();
      await tester.pumpWidget(
        _app(repository: repository, onBillingReady: () => ready++),
      );
      await tester.pumpAndSettle();

      expect(ready, 0);
    });

    testWidgets('waits for a successful retry after a load failure', (
      tester,
    ) async {
      _useLargeSurface(tester);
      var ready = 0;
      final repository = FakeFinanceRepository()
        ..balanceError = Exception('offline');
      await tester.pumpWidget(
        _app(repository: repository, onBillingReady: () => ready++),
      );
      await tester.pumpAndSettle();
      expect(ready, 0);

      repository.balanceError = null;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(ready, 1);
    });
  });

  testWidgets('the account profile failure still allows log out and retry', (
    tester,
  ) async {
    _useLargeSurface(tester);
    var reloaded = false;
    var loggedOut = false;
    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('en', 'US'),
        home: Scaffold(
          body: AccountPanel(
            account: null,
            isLoadingAccount: false,
            serverAddress: _server,
            accessToken: null,
            onLogout: () => loggedOut = true,
            onReloadAccount: () => reloaded = true,
            repository: FakeFinanceRepository(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Failed to load user info'), findsOneWidget);
    await tester.tap(find.text('Retry').first);
    await tester.tap(find.text('Logout'));

    expect(reloaded, isTrue);
    expect(loggedOut, isTrue);
  });

  group('auto-renew', () {
    testWidgets('asks for confirmation before enabling', (tester) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository();
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      await tester.tap(_switchOf('Auto-renew subscription'));
      await tester.pumpAndSettle();
      expect(find.text('Enable subscription auto-renew?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repository.autoRenewRequests, isEmpty);

      await tester.tap(_switchOf('Auto-renew subscription'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable'));
      await tester.pump();
      await tester.pump();

      expect(repository.autoRenewRequests, [true]);
      await _drainToasts(tester);
      expect(
        tester.widget<Switch>(_switchOf('Auto-renew subscription')).value,
        isTrue,
      );
    });

    testWidgets('is disabled for admin assigned plans', (tester) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..subscription = const CurrentSubscription(
          planId: 'assigned',
          nameZh: '',
          nameEn: 'Assigned',
          planType: SubscriptionPlanType.paid,
          isPublic: false,
        );
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      expect(
        find.text('This plan was assigned to you and cannot auto-renew'),
        findsOneWidget,
      );
      expect(
        tester.widget<Switch>(_switchOf('Auto-renew subscription')).onChanged,
        isNull,
      );
    });
  });

  group('pay as you go', () {
    testWidgets('turning it on lets the user choose a strategy', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository();
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      await tester.tap(_switchOf('Pay as you go'));
      await tester.pumpAndSettle();

      expect(find.text('Pay-as-you-go settings'), findsOneWidget);
      await tester.tap(find.text('Metered first'));
      await tester.pump();
      await tester.tap(find.text('Enable'));
      await tester.pumpAndSettle();

      expect(repository.payAsYouGoRequests, [PayAsYouGoStrategy.priority]);
      await _drainToasts(tester);
      expect(
        find.text('Metered first'),
        findsOneWidget,
        reason: 'strategy pill',
      );
      expect(tester.widget<Switch>(_switchOf('Pay as you go')).value, isTrue);
    });

    testWidgets('offers the four strategies and can pick plan first', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository();
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      await tester.tap(_switchOf('Pay as you go'));
      await tester.pumpAndSettle();

      expect(find.text('This cycle only'), findsOneWidget);
      expect(find.text('While plan is active'), findsOneWidget);
      expect(find.text('Metered first'), findsOneWidget);
      expect(
        find.text('Plan first, pay as you go for other models'),
        findsOneWidget,
      );

      await tester.tap(find.text('Plan first, pay as you go for other models'));
      await tester.pump();
      await tester.tap(find.text('Enable'));
      await tester.pumpAndSettle();

      expect(repository.payAsYouGoRequests, [PayAsYouGoStrategy.mixed]);
      await _drainToasts(tester);
      expect(
        find.text('Plan first, pay as you go for other models'),
        findsOneWidget,
        reason: 'strategy pill',
      );
      expect(tester.widget<Switch>(_switchOf('Pay as you go')).value, isTrue);
    });

    testWidgets('a plan-first policy from the server shows as enabled', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..payAsYouGo = const PayAsYouGoPolicy(
          strategy: PayAsYouGoStrategy.mixed,
          active: true,
          available: true,
        );
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      expect(tester.widget<Switch>(_switchOf('Pay as you go')).value, isTrue);
      expect(
        find.text('Plan first, pay as you go for other models'),
        findsOneWidget,
        reason: 'strategy pill',
      );
    });

    testWidgets('turning it off asks for confirmation', (tester) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..payAsYouGo = const PayAsYouGoPolicy(
          strategy: PayAsYouGoStrategy.persistent,
          active: true,
          available: true,
        );
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      await tester.tap(_switchOf('Pay as you go'));
      await tester.pumpAndSettle();
      expect(find.text('Turn off pay-as-you-go'), findsOneWidget);

      await tester.tap(find.text('Turn off'));
      await tester.pumpAndSettle();

      expect(repository.payAsYouGoRequests, [PayAsYouGoStrategy.off]);
      await _drainToasts(tester);
      expect(tester.widget<Switch>(_switchOf('Pay as you go')).value, isFalse);
    });

    testWidgets('stays disabled while the platform has no model for it', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..payAsYouGo = const PayAsYouGoPolicy(
          strategy: PayAsYouGoStrategy.off,
          active: false,
          available: false,
        );
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'No pay-as-you-go model is configured on this platform yet, '
          'so it cannot be enabled',
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<Switch>(_switchOf('Pay as you go')).onChanged,
        isNull,
      );
    });

    testWidgets('a server refusal keeps the dialog open with the message', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..setPayAsYouGoError = Exception('insufficient balance');
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      await tester.tap(_switchOf('Pay as you go'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable'));
      await tester.pumpAndSettle();

      expect(find.text('insufficient balance'), findsOneWidget);
      expect(find.text('Pay-as-you-go settings'), findsOneWidget);
    });
  });

  group('spending details', () {
    Finder usageDetails() => find.byKey(const Key('balanceUsageDetails'));

    testWidgets('open the spending details of the web version, not a native dialog', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final opened = <Uri>[];
      final repository = FakeFinanceRepository();
      await tester.pumpWidget(_app(repository: repository, opened: opened));
      await tester.pumpAndSettle();

      await tester.tap(usageDetails());
      await tester.pump();

      // The `usage-details` action takes the web version straight to the spending details dialog.
      expect(opened.map((e) => e.toString()), [
        '$_server/agentos-web/user?app=settings&section=finance&action=usage-details',
      ]);
      expect(find.byType(Dialog), findsNothing);
      expect(repository.recordRequests, isEmpty, reason: 'the list is not loaded natively');
    });

    testWidgets('look like top up: an outlined button with the open-in-browser icon', (
      tester,
    ) async {
      _useLargeSurface(tester);
      await tester.pumpWidget(_app(repository: FakeFinanceRepository()));
      await tester.pumpAndSettle();

      expect(find.text('Details'), findsOneWidget);
      expect(usageDetails(), findsOneWidget);
      expect(tester.widget(usageDetails()), isA<WebLinkButton>());
      final button = find.descendant(
        of: usageDetails(),
        matching: find.byType(OutlinedButton),
      );
      expect(button, findsOneWidget);
      expect(
        tester.widget<Icon>(find.descendant(of: button, matching: find.byType(Icon))).icon,
        webLinkIcon,
      );
      expect(find.byTooltip('Opens in your browser'), findsWidgets);
      // The old chevron link is gone.
      expect(find.byIcon(Icons.chevron_right), findsNothing);
    });

    testWidgets('are reloaded after coming back from the web version', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository();
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();
      expect(repository.balanceCalls, 1);

      await tester.tap(usageDetails());
      await tester.pump();
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/lifecycle',
        const StringCodec().encodeMessage('AppLifecycleState.resumed'),
        (_) {},
      );
      await tester.pumpAndSettle();

      expect(repository.balanceCalls, 2);
    });

    testWidgets('show an error toast when the browser cannot be opened', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final opened = <Uri>[];
      await tester.pumpWidget(
        _app(
          repository: FakeFinanceRepository(),
          opened: opened,
          openSucceeds: false,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(usageDetails());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(opened, hasLength(1));
      expect(find.text('Unable to open the web page'), findsOneWidget);
      await _drainToasts(tester);
    });

    testWidgets('use the Chinese label under the Chinese locale', (tester) async {
      _useLargeSurface(tester);
      await tester.pumpWidget(
        _app(
          repository: FakeFinanceRepository(),
          locale: const Locale('zh', 'CN'),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: usageDetails(), matching: find.text('明细')),
        findsOneWidget,
      );
    });
  });

  group('benefit cards', () {
    const serverBaseUrl = 'https://www.agent-os.net/agentos-server';
    const proCard = UserBenefitCard(
      cardId: 'c1',
      cardName: 'Pro card',
      enabled: true,
      baseUrl: serverBaseUrl,
    );
    const teamCard = UserBenefitCard(
      cardId: 'c2',
      cardName: 'Team card',
      enabled: true,
      // A relative path is resolved against the server the user is logged in to.
      baseUrl: '/agentos-server',
    );
    const gptModel = BenefitCardModel(
      modelId: 'bc_1',
      modelName: 'gpt-5',
      provider: 'OpenAI',
    );

    FakeFinanceRepository withCards() => FakeFinanceRepository()
      ..benefitCards = const [proCard, teamCard]
      ..benefitCardModels = {
        'c1': const [gptModel],
      }
      ..savingsSummary = const SavingsSummary(
        todayFen: '1200',
        weekFen: '1.5',
        monthFen: '300025',
      );

    /// Chevron of the section toggle (models, API keys) with the given key: right while the
    /// section is collapsed, down while it is open.
    IconData chevronOf(WidgetTester tester, String toggleKey) => tester
        .widget<Icon>(
          find.descendant(of: find.byKey(Key(toggleKey)), matching: find.byType(Icon)),
        )
        .icon!;

    /// Records what is copied to the clipboard.
    List<String> mockClipboard(WidgetTester tester) {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      return copied;
    }

    Finder inDialog(Finder finder) =>
        find.descendant(of: find.byType(Dialog), matching: finder);

    testWidgets('stay hidden for an account without cards and savings', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository();
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      expect(repository.benefitCardsCalls, 1);
      expect(find.text('Benefit cards'), findsNothing);
      expect(find.text('Current plan'), findsOneWidget);
    });

    testWidgets('a server without the benefit card API leaves the page as it was', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..benefitCardsError = const FinanceUnsupportedException()
        ..savingsSummaryError = const FinanceUnsupportedException();
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      expect(find.text('Benefit cards'), findsNothing);
      expect(find.text('Failed to load benefit cards'), findsNothing);
      expect(find.text('Balance'), findsOneWidget);
    });

    testWidgets('sit below the plan card and show the three savings figures', (
      tester,
    ) async {
      _useLargeSurface(tester);
      await tester.pumpWidget(_app(repository: withCards()));
      await tester.pumpAndSettle();

      final planTop = tester.getTopLeft(find.text('Current plan')).dy;
      final autoRenewTop = tester
          .getTopLeft(find.text('Auto-renew subscription'))
          .dy;
      final benefitTop = tester.getTopLeft(find.text('Benefit cards')).dy;
      expect(benefitTop, greaterThan(planTop));
      expect(benefitTop, greaterThan(autoRenewTop), reason: 'below the whole plan card');

      expect(find.text('Saved today'), findsOneWidget);
      expect(find.text('¥12.00'), findsOneWidget);
      expect(find.text('Saved this week'), findsOneWidget);
      expect(find.text('Saved this month'), findsOneWidget);
      expect(find.text('¥3000.25'), findsOneWidget);
      // Two decimals on the overview, the exact amount on hover.
      expect(find.text('¥0.02'), findsOneWidget);
      expect(find.byTooltip('¥0.015'), findsOneWidget);

      expect(find.text('Pro card'), findsOneWidget);
      expect(find.text('Team card'), findsOneWidget);
    });

    testWidgets('savings without any card are still shown', (tester) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..savingsSummary = const SavingsSummary(
          todayFen: '1200',
          weekFen: '1200',
          monthFen: '1200',
        );
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      expect(find.text('Benefit cards'), findsOneWidget);
      expect(find.text('No benefit cards available'), findsOneWidget);
    });

    testWidgets('use the Chinese labels under the Chinese locale', (
      tester,
    ) async {
      _useLargeSurface(tester);
      await tester.pumpWidget(
        _app(repository: withCards(), locale: const Locale('zh', 'CN')),
      );
      await tester.pumpAndSettle();

      expect(find.text('权益卡'), findsOneWidget);
      expect(find.text('今日节省'), findsOneWidget);
      // "省钱明细" is just "明细" now, like the spending entry in the balance card.
      expect(find.text('省钱明细'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('benefitSavingsDetails')),
          matching: find.text('明细'),
        ),
        findsOneWidget,
      );
      expect(find.text('明细'), findsNWidgets(2), reason: 'spending and savings');
      expect(find.text('模型'), findsNWidgets(2));
    });

    testWidgets('load the models of a card when it is opened', (tester) async {
      _useLargeSurface(tester);
      final repository = withCards();
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();
      expect(repository.benefitCardModelRequests, isEmpty);
      expect(find.text('OpenAI · gpt-5'), findsNothing);

      await tester.tap(find.byKey(const Key('benefitModels-c1')));
      await tester.pumpAndSettle();

      expect(repository.benefitCardModelRequests, ['c1']);
      expect(find.text('OpenAI · gpt-5'), findsOneWidget);
      // The title stays, only the chevron tells whether the models are shown.
      expect(find.text('Models'), findsNWidgets(2));
      expect(chevronOf(tester, 'benefitModels-c1'), Icons.expand_more);
      expect(chevronOf(tester, 'benefitModels-c2'), Icons.chevron_right);

      await tester.tap(find.byKey(const Key('benefitModels-c1')));
      await tester.pumpAndSettle();
      expect(find.text('OpenAI · gpt-5'), findsNothing);
      expect(find.text('Models'), findsNWidgets(2));
      expect(chevronOf(tester, 'benefitModels-c1'), Icons.chevron_right);
    });

    testWidgets('toggle the models like the API keys: same header, same left edge, under the BaseUrl', (
      tester,
    ) async {
      _useLargeSurface(tester);
      await tester.pumpWidget(_app(repository: withCards()));
      await tester.pumpAndSettle();

      final models = find.byKey(const Key('benefitModels-c1'));
      final keys = find.byKey(const Key('benefitKeysToggle-c1'));

      // One shared header widget, not a lookalike, and no blue link button any more.
      expect(tester.widget(models), isA<CardSectionToggle>());
      expect(tester.widget(keys), isA<CardSectionToggle>());
      expect(find.descendant(of: models, matching: find.byType(TextButton)), findsNothing);
      expect(find.text('View models'), findsNothing);
      expect(find.text('Hide models'), findsNothing);

      final modelsTitle = tester.widget<Text>(
        find.descendant(of: models, matching: find.text('Models')),
      );
      final keysTitle = tester.widget<Text>(
        find.descendant(of: keys, matching: find.text('API Keys')),
      );
      expect(modelsTitle.style, keysTitle.style);
      expect(chevronOf(tester, 'benefitModels-c1'), Icons.chevron_right);
      expect(chevronOf(tester, 'benefitKeysToggle-c1'), Icons.expand_more);

      final tile = find.byKey(const ValueKey('benefitCard-c1'));
      final name = tester.getRect(find.descendant(of: tile, matching: find.text('Pro card')));
      final baseUrl = tester.getRect(
        find.descendant(of: tile, matching: find.text(serverBaseUrl)),
      );
      final modelsRect = tester.getRect(models);
      final keysRect = tester.getRect(keys);
      expect(modelsRect.left, closeTo(keysRect.left, 0.01), reason: 'one left edge');
      expect(modelsRect.height, closeTo(keysRect.height, 0.01), reason: 'same height');
      expect(name.bottom, lessThanOrEqualTo(baseUrl.top));
      expect(baseUrl.bottom, lessThanOrEqualTo(modelsRect.top), reason: 'under the BaseUrl');
      expect(modelsRect.bottom, lessThanOrEqualTo(keysRect.top), reason: 'above the API keys');
    });

    testWidgets('say so when a card has no models', (tester) async {
      _useLargeSurface(tester);
      await tester.pumpWidget(_app(repository: withCards()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('benefitModels-c2')));
      await tester.pumpAndSettle();

      expect(find.text('No models available on this card'), findsOneWidget);
    });

    testWidgets('a models request that fails can be retried', (tester) async {
      _useLargeSurface(tester);
      final repository = withCards()
        ..benefitCardModelsError = Exception('models are down');
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('benefitModels-c1')));
      await tester.pumpAndSettle();
      expect(find.text('Failed to load models'), findsOneWidget);
      expect(find.text('models are down'), findsOneWidget);

      repository.benefitCardModelsError = null;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('Failed to load models'), findsNothing);
      expect(find.text('OpenAI · gpt-5'), findsOneWidget);
    });

    group('copying a model name', () {
      const claudeModel = BenefitCardModel(
        modelId: 'bc_2',
        modelName: 'claude-sonnet-4',
        provider: 'Anthropic',
      );
      // The server sent a vendor but no name: there is nothing to copy.
      const nameless = BenefitCardModel(
        modelId: 'bc_3',
        modelName: '',
        provider: 'Mystery',
      );

      FakeFinanceRepository withModels() => withCards()
        ..benefitCardModels = {
          'c1': const [gptModel, claudeModel, nameless],
        };

      Future<List<String>> openModels(
        WidgetTester tester, {
        Locale locale = const Locale('en', 'US'),
      }) async {
        _useLargeSurface(tester);
        final copied = mockClipboard(tester);
        await tester.pumpWidget(_app(repository: withModels(), locale: locale));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('benefitModels-c1')));
        await tester.pumpAndSettle();
        return copied;
      }

      testWidgets('copies the model name alone, without the vendor', (tester) async {
        final copied = await openModels(tester);

        await tester.tap(find.text('OpenAI · gpt-5'));
        await tester.pump();

        expect(copied, ['gpt-5']);
        expect(find.text('OpenAI · gpt-5'), findsOneWidget, reason: 'the chip still shows the vendor');
        await _drainToasts(tester);
      });

      testWidgets('only says that it worked, without the model name', (tester) async {
        await openModels(tester);

        await tester.tap(find.text('OpenAI · gpt-5'));
        await tester.pump();

        expect(find.text('Copied successfully'), findsOneWidget);
        expect(
          find.textContaining('gpt-5'),
          findsOneWidget,
          reason: 'only the chip itself carries the name, the toast does not',
        );
        await _drainToasts(tester);
      });

      testWidgets('copies the name of the model that was tapped', (tester) async {
        final copied = await openModels(tester);

        await tester.tap(find.text('Anthropic · claude-sonnet-4'));
        await tester.pump();
        await _drainToasts(tester);
        await tester.tap(find.text('OpenAI · gpt-5'));
        await tester.pump();
        await _drainToasts(tester);

        expect(copied, ['claude-sonnet-4', 'gpt-5']);
      });

      testWidgets('have no hover tooltip, the chip is a button on its own', (tester) async {
        await openModels(tester);

        for (final label in ['OpenAI · gpt-5', 'Anthropic · claude-sonnet-4', 'Mystery']) {
          expect(
            find.ancestor(of: find.text(label), matching: find.byType(Tooltip)),
            findsNothing,
            reason: label,
          );
        }
        expect(find.byTooltip('Copy model name'), findsNothing);
        expect(
          find.ancestor(of: find.text('OpenAI · gpt-5'), matching: find.byType(InkWell)),
          findsOneWidget,
        );
      });

      testWidgets('a model without a name is not tappable and copies nothing', (tester) async {
        final copied = await openModels(tester);

        expect(find.text('Mystery'), findsOneWidget);
        expect(
          tester.widget<InkWell>(
            find.ancestor(of: find.text('Mystery'), matching: find.byType(InkWell)),
          ).onTap,
          isNull,
        );

        await tester.tap(find.text('Mystery'));
        await tester.pump();

        expect(copied, isEmpty);
        expect(find.textContaining('Copied'), findsNothing);
      });

      testWidgets('speaks Chinese under the Chinese locale', (tester) async {
        final copied = await openModels(tester, locale: const Locale('zh', 'CN'));

        expect(find.byTooltip('点击复制模型名'), findsNothing);
        await tester.tap(find.text('OpenAI · gpt-5'));
        await tester.pump();

        expect(copied, ['gpt-5']);
        expect(find.text('复制成功'), findsOneWidget);
        expect(find.textContaining('已复制'), findsNothing);
        await _drainToasts(tester);
      });
    });

    testWidgets('show the BaseUrl, resolve a relative one and copy it', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final copied = mockClipboard(tester);
      await tester.pumpWidget(_app(repository: withCards()));
      await tester.pumpAndSettle();

      expect(find.text(serverBaseUrl), findsNWidgets(2));

      await tester.tap(find.byKey(const Key('benefitCopyBaseUrl-c2')));
      await tester.pump();

      expect(copied, [serverBaseUrl]);
      expect(find.text('BaseUrl copied'), findsOneWidget);
      await _drainToasts(tester);
    });

    testWidgets('the BaseUrl value has no hover tooltip', (tester) async {
      _useLargeSurface(tester);
      await tester.pumpWidget(_app(repository: withCards()));
      await tester.pumpAndSettle();

      expect(find.text(serverBaseUrl), findsNWidgets(2));
      // The value is already visible in full; only the copy button keeps its own tooltip.
      expect(find.byTooltip(serverBaseUrl), findsNothing);
      expect(
        find.ancestor(
          of: find.text(serverBaseUrl),
          matching: find.byType(Tooltip),
        ),
        findsNothing,
      );
    });

    testWidgets('a card without a BaseUrl shows no BaseUrl row', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..benefitCards = const [
          UserBenefitCard(cardId: 'c3', cardName: 'Bare card', enabled: true),
        ];
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      expect(find.text('Bare card'), findsOneWidget);
      expect(find.text('BaseUrl'), findsNothing);
      expect(find.text('API Keys'), findsOneWidget);
      expect(find.text('No API keys yet'), findsOneWidget);
    });

    group('API keys', () {
      final defaultKey = BenefitCardApiKey(
        id: 'k1',
        name: 'Default key',
        maskedApiKey: 'aos_mk_******0rtB-Q',
        usedFen: '10.836',
        totalFen: '50000',
        createdAt: DateTime(2026, 11, 25, 17, 46),
        lastUsedAt: DateTime(2026, 11, 25, 18, 7),
      );
      const ciKey = BenefitCardApiKey(
        id: 'k2',
        name: 'CI key',
        usedFen: '0',
        totalFen: '10800',
      );

      FakeFinanceRepository withKeys() => withCards()
        ..benefitCardApiKeys = {
          'c1': [defaultKey, ciKey],
        };

      Finder keysError(String cardId) =>
          find.byKey(Key('benefitKeysError-$cardId'));

      Future<void> openPanel(
        WidgetTester tester,
        FakeFinanceRepository repository, {
        Locale locale = const Locale('en', 'US'),
        Brightness? brightness,
      }) async {
        _useLargeSurface(tester);
        await tester.pumpWidget(
          _app(repository: repository, locale: locale, brightness: brightness),
        );
        await tester.pumpAndSettle();
      }

      Future<void> tapKey(WidgetTester tester, String key) async {
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }

      Future<void> submit(WidgetTester tester) => tapKey(tester, 'apiKeyDialogSubmit');

      /// Opens the "more" menu of a key and picks one entry (`Rename`, `Quota` or `Delete`).
      Future<void> openMenuAction(WidgetTester tester, String keyId, String action) async {
        await tapKey(tester, 'benefitKeyMenu-$keyId');
        await tapKey(tester, 'benefitKey$action-$keyId');
      }

      /// Filled share and color of the usage bar of a key.
      ({double fraction, Color? color}) usageBar(WidgetTester tester, String keyId) {
        final bar = find.byKey(Key('benefitKeyBar-$keyId'));
        final fill = find.descendant(of: bar, matching: find.byType(FractionallySizedBox));
        final container = tester.widget<Container>(
          find.descendant(of: fill, matching: find.byType(Container)),
        );
        return (
          fraction: tester.widget<FractionallySizedBox>(fill).widthFactor!,
          color: (container.decoration as BoxDecoration).color,
        );
      }

      /// What stands beside the bar of a key: the remaining percent.
      String remainingText(WidgetTester tester, String keyId) =>
          tester.widget<Text>(find.byKey(Key('benefitKeyRemaining-$keyId'))).data!;

      /// How the remaining percent of a key is drawn.
      TextStyle remainingStyle(WidgetTester tester, String keyId) =>
          tester.widget<Text>(find.byKey(Key('benefitKeyRemaining-$keyId'))).style!;

      /// What the "Used ¥x / ¥total" line of a key says, spans joined.
      String usageText(WidgetTester tester, String keyId) => tester
          .widget<Text>(find.byKey(Key('benefitKeyUsage-$keyId')))
          .textSpan!
          .toPlainText();

      testWidgets('list the keys of an enabled card with their quota and dates', (tester) async {
        final repository = withKeys();
        await openPanel(tester, repository);

        expect(repository.apiKeyRequests, unorderedEquals(['c1', 'c2']));
        expect(find.text('API Keys'), findsNWidgets(2));
        expect(find.text('Default key'), findsOneWidget);
        expect(find.text('aos_mk_******0rtB-Q'), findsOneWidget);
        expect(find.text('CI key'), findsOneWidget);
        // Beside the bar sits what is left in percent, under it "Used / total": the spent amount
        // keeps four digits and the exact figure is on hover.
        expect(remainingText(tester, 'k1'), '99.98% left');
        expect(remainingText(tester, 'k2'), '100% left');
        expect(usageText(tester, 'k1'), 'Used ¥0.1084 / ¥500.00');
        expect(find.byTooltip('¥0.10836 / ¥500.00'), findsOneWidget);
        expect(usageText(tester, 'k2'), 'Used ¥0.00 / ¥108.00');
        expect(find.byTooltip('¥0.00 / ¥108.00'), findsNothing, reason: 'nothing was rounded');
        // No amount of what is left any more: the only ¥ texts are the used / total ones.
        for (final id in ['k1', 'k2']) {
          expect(
            find.descendant(
              of: find.byKey(ValueKey('benefitKey-$id')),
              matching: find.textContaining('¥'),
            ),
            findsOneWidget,
            reason: id,
          );
        }
        expect(find.text('Last used 2026/11/25 18:07'), findsOneWidget);
        expect(find.textContaining('Last used'), findsOneWidget, reason: 'the second key has no time');
        // The creation time is not shown, it is one hover away from the name.
        expect(find.textContaining('Created'), findsNothing);
        expect(find.byTooltip('Created 2026/11/25 17:46'), findsOneWidget);
        expect(find.byTooltip('Created —'), findsNothing);
        expect(find.text('No API keys yet'), findsOneWidget, reason: 'the second card has none');
        expect(find.text('aos_mk_full-new-key'), findsNothing, reason: 'a full key is never listed');
      });

      testWidgets('put the masked key beside the name, then the bar with the percent, then used and last use', (
        tester,
      ) async {
        await openPanel(tester, withKeys());

        final row = tester.getRect(find.byKey(const ValueKey('benefitKey-k1')));
        final name = tester.getRect(find.text('Default key'));
        final masked = tester.getRect(find.byKey(const Key('benefitKeyMasked-k1')));
        final menu = tester.getRect(find.byKey(const Key('benefitKeyMenu-k1')));
        final bar = tester.getRect(find.byKey(const Key('benefitKeyBar-k1')));
        final remaining = tester.getRect(find.byKey(const Key('benefitKeyRemaining-k1')));
        final usage = tester.getRect(find.byKey(const Key('benefitKeyUsage-k1')));
        final lastUsed = tester.getRect(find.byKey(const Key('benefitKeyLastUsed-k1')));

        // The masked key is on the line of the name, to its right, not on a line of its own.
        expect(masked.left, greaterThan(name.right), reason: 'masked key right of the name');
        expect((masked.center.dy - name.center.dy).abs(), lessThan(4), reason: 'same line');
        expect(masked.right, lessThan(menu.left));
        expect((menu.center.dy - name.center.dy).abs(), lessThan(6), reason: 'menu on that line');
        expect(menu.right, lessThanOrEqualTo(row.right));
        expect(name.bottom, lessThanOrEqualTo(bar.top), reason: 'bar under the identity');
        expect(masked.bottom, lessThanOrEqualTo(bar.top));

        // The remaining percent sits right of the bar, on its line.
        expect(bar.right, lessThan(remaining.left));
        expect((bar.center.dy - remaining.center.dy).abs(), lessThan(10));
        expect(remaining.right, lessThanOrEqualTo(row.right));
        expect(bar.height, 4, reason: 'a hairline, not a chunky bar');
        expect(bar.left, closeTo(name.left, 0.01), reason: 'one left edge for the whole card');

        // "Used / total" is under the bar at the lower left, on the left edge of the whole card.
        expect(bar.bottom, lessThanOrEqualTo(usage.top), reason: 'under the bar');
        expect(remaining.bottom, lessThanOrEqualTo(usage.top));
        expect(usage.left, closeTo(name.left, 0.01));
        expect(usage.right, lessThan(remaining.left), reason: 'the left half of the line');

        // The last use shares that line at the lower right, under the percent.
        expect(lastUsed.left, greaterThan(usage.right), reason: 'right of used / total');
        expect((lastUsed.center.dy - usage.center.dy).abs(), lessThan(4), reason: 'same line');
        expect(remaining.bottom, lessThanOrEqualTo(lastUsed.top));
        expect(lastUsed.right, closeTo(remaining.right, 0.01), reason: 'one right edge');
        expect(lastUsed.right, lessThanOrEqualTo(row.right));
      });

      testWidgets('show the masked key a size smaller than the name, in the color it had', (
        tester,
      ) async {
        await openPanel(tester, withKeys());

        final nameStyle = tester.widget<Text>(find.text('Default key')).style!;
        final maskedFinder = find.byKey(const Key('benefitKeyMasked-k1'));
        final maskedStyle = tester.widget<Text>(maskedFinder).style!;
        final palette = SettingsPalette.of(tester.element(maskedFinder));

        expect(nameStyle.fontSize, 14);
        expect(maskedStyle.fontSize, 11, reason: 'one size below the 12 it had');
        expect(maskedStyle.color, palette.tertiaryText, reason: 'the color is unchanged');
        expect(maskedStyle.fontFamily, 'monospace');
      });

      group('last use', () {
        final created = DateTime(2026, 11, 25, 17, 46, 5, 120);

        BenefitCardApiKey keyAt(String id, DateTime? createdAt, DateTime? updatedAt) =>
            BenefitCardApiKey(
              id: id,
              name: 'Key $id',
              maskedApiKey: 'aos_mk_******$id',
              usedFen: '0',
              totalFen: '1000',
              createdAt: createdAt,
              lastUsedAt: updatedAt,
            );

        FakeFinanceRepository withTimes() => withCards()
          ..benefitCardApiKeys = {
            'c1': [
              keyAt('same', created, created),
              keyAt('close', created, created.add(const Duration(milliseconds: 1))),
              keyAt('used', created, DateTime(2026, 11, 25, 18, 7)),
            ],
          };

        testWidgets('is left out when the update time is the creation time', (tester) async {
          await openPanel(tester, withTimes());

          expect(find.byKey(const Key('benefitKeyLastUsed-same')), findsNothing);
          expect(
            find.byKey(const Key('benefitKeyLastUsed-close')),
            findsNothing,
            reason: 'the two stamps of a new key are a moment apart',
          );
          expect(find.byKey(const Key('benefitKeyLastUsed-used')), findsOneWidget);
          expect(find.text('Last used 2026/11/25 18:07'), findsOneWidget);
          expect(find.textContaining('Last used'), findsOneWidget);
          expect(find.text('Last used —'), findsNothing, reason: 'no placeholder either');
        });

        testWidgets('keeps used / total for a key that was never used', (tester) async {
          await openPanel(tester, withTimes());

          // The line under the bar is always there; only the last use on its right comes and goes.
          for (final id in ['same', 'close', 'used']) {
            expect(usageText(tester, id), 'Used ¥0.00 / ¥10.00', reason: id);
          }
          double heightOf(String id) =>
              tester.getSize(find.byKey(ValueKey('benefitKey-$id'))).height;
          expect(heightOf('same'), heightOf('used'), reason: 'no gap, no jump');
          expect(heightOf('close'), heightOf('same'));
        });

        testWidgets('does not take the creation time with it', (tester) async {
          await openPanel(tester, withTimes());

          // Hovering the name still tells when each key was created.
          expect(find.byTooltip('Created 2026/11/25 17:46'), findsNWidgets(3));
        });
      });

      /// The outermost [Container] a widget paints for itself.
      Finder outerBox(Finder widget) =>
          find.descendant(of: widget, matching: find.byType(Container)).first;

      /// Fill color of the [Container] found by [box].
      Color fillOf(WidgetTester tester, Finder box) =>
          (tester.widget<Container>(box).decoration as BoxDecoration).color!;

      for (final brightness in Brightness.values) {
        testWidgets('paint a key cell lighter than the benefit card in the ${brightness.name} theme', (
          tester,
        ) async {
          await openPanel(tester, withKeys(), brightness: brightness);

          final tileFinder = find.byKey(const ValueKey('benefitCard-c1'));
          final palette = SettingsPalette.of(tester.element(tileFinder));
          expect(palette.isDark, brightness == Brightness.dark);

          // What the benefit card looks like: its own (maybe translucent) fill over the settings
          // card behind it.
          final tile = Color.alphaBlend(fillOf(tester, outerBox(tileFinder)), palette.card);

          for (final id in ['k1', 'k2']) {
            final color = fillOf(tester, outerBox(find.byKey(ValueKey('benefitKey-$id'))));
            expect(color, palette.insetCard);
            expect(color.a, 1, reason: 'opaque, so it does not depend on what is behind it');
            expect(color, isNot(palette.card), reason: 'not the flat card color');
            expect(color, isNot(Colors.white), reason: 'never pure white');
            expect(color, isNot(Colors.black), reason: 'never pure black');
            expect(
              color.computeLuminance(),
              greaterThan(tile.computeLuminance()),
              reason: 'a key cell is lighter than the benefit card around it',
            );
          }
        });
      }

      testWidgets('paint the empty placeholder like a key cell', (tester) async {
        await openPanel(tester, withKeys(), brightness: Brightness.dark);

        // The second card has no key; its placeholder is the nearest box around the note.
        final placeholder = find
            .ancestor(of: find.text('No API keys yet'), matching: find.byType(Container))
            .first;
        final palette = SettingsPalette.of(tester.element(placeholder));
        expect(fillOf(tester, placeholder), palette.insetCard);
      });

      testWidgets('keep every action in one menu per key', (tester) async {
        await openPanel(tester, withKeys());

        // One button per key instead of a row of loose icons.
        final keyRow = find.byKey(const ValueKey('benefitKey-k1'));
        expect(find.descendant(of: keyRow, matching: find.byType(IconButton)), findsOneWidget);
        expect(find.byTooltip('More actions'), findsNWidgets(2));
        expect(find.text('Rename'), findsNothing, reason: 'the entries show only when asked for');

        await tapKey(tester, 'benefitKeyMenu-k1');
        expect(find.byKey(const Key('benefitKeyRename-k1')), findsOneWidget);
        expect(find.byKey(const Key('benefitKeyQuota-k1')), findsOneWidget);
        expect(find.byKey(const Key('benefitKeyDelete-k1')), findsOneWidget);
        expect(find.text('Rename'), findsOneWidget);
        expect(find.text('Adjust quota'), findsOneWidget);
        expect(find.text('Delete'), findsOneWidget);

        // Deleting is last and in the warning color, the safe entries come first.
        expect(
          tester.getTopLeft(find.text('Rename')).dy,
          lessThan(tester.getTopLeft(find.text('Adjust quota')).dy),
        );
        expect(
          tester.getTopLeft(find.text('Adjust quota')).dy,
          lessThan(tester.getTopLeft(find.text('Delete')).dy),
        );
        expect(tester.widget<Text>(find.text('Delete')).style!.color, SettingsPalette.red);

        await tester.tap(find.byKey(const Key('benefitKeyRename-k1')));
        await tester.pumpAndSettle();
        expect(find.text('Rename API key'), findsOneWidget);
        expect(find.text('Adjust quota'), findsNothing, reason: 'the menu closed');
      });

      testWidgets('show a loading state until the keys arrive', (tester) async {
        final gate = Completer<void>();
        final repository = withKeys()..apiKeysGate = () => gate.future;
        _useLargeSurface(tester);
        await tester.pumpWidget(_app(repository: repository));
        await tester.pump();
        await tester.pump();

        expect(find.text('Loading API keys…'), findsNWidgets(2));
        expect(find.text('Default key'), findsNothing);

        gate.complete();
        await tester.pumpAndSettle();
        expect(find.text('Loading API keys…'), findsNothing);
        expect(find.text('Default key'), findsOneWidget);
      });

      testWidgets('a failing list shows the error with a retry', (tester) async {
        final repository = withKeys()..apiKeysError = Exception('keys are down');
        await openPanel(tester, repository);

        expect(find.text('Failed to load API keys'), findsNWidgets(2));
        expect(find.text('keys are down'), findsNWidgets(2));
        expect(find.text('Default key'), findsNothing);
        expect(find.text('Benefit cards'), findsOneWidget, reason: 'the cards stay');

        repository.apiKeysError = null;
        await tester.tap(find.descendant(of: keysError('c1'), matching: find.text('Retry')));
        await tester.pumpAndSettle();

        expect(keysError('c1'), findsNothing);
        expect(keysError('c2'), findsOneWidget, reason: 'only the retried card reloads');
        expect(find.text('Default key'), findsOneWidget);
      });

      testWidgets('a failed reload keeps the keys shown and adds the error', (tester) async {
        final repository = withKeys();
        await openPanel(tester, repository);

        repository.apiKeysError = Exception('offline');
        await _openWebAndReturn(tester);

        expect(find.text('Default key'), findsOneWidget);
        expect(keysError('c1'), findsOneWidget);
        expect(find.text('offline'), findsNWidgets(2));
      });

      testWidgets('are reloaded with the billing data after the web visit', (tester) async {
        final repository = withKeys();
        await openPanel(tester, repository);
        expect(repository.apiKeyRequests.where((id) => id == 'c1'), hasLength(1));

        repository.benefitCardApiKeys = {
          'c1': [defaultKey],
        };
        await _openWebAndReturn(tester);

        expect(repository.apiKeyRequests.where((id) => id == 'c1'), hasLength(2));
        expect(find.text('CI key'), findsNothing);
      });

      testWidgets('a server without the key endpoints hides the section', (tester) async {
        final repository = withCards()..apiKeysError = const FinanceUnsupportedException();
        await openPanel(tester, repository);

        expect(find.text('Pro card'), findsOneWidget);
        expect(find.text('API Keys'), findsNothing);
        expect(find.byKey(const Key('benefitKeyCreate-c1')), findsNothing);
      });

      testWidgets('a card that is not enabled has no keys', (tester) async {
        final repository = FakeFinanceRepository()
          ..benefitCards = const [
            UserBenefitCard(cardId: 'off', cardName: 'Stopped card', enabled: false),
          ];
        await openPanel(tester, repository);

        expect(find.text('Stopped card'), findsOneWidget);
        expect(find.text('API Keys'), findsNothing);
        expect(repository.apiKeyRequests, isEmpty);
      });

      testWidgets('can be collapsed and opened again', (tester) async {
        await openPanel(tester, withKeys());
        expect(find.text('Default key'), findsOneWidget);

        await tapKey(tester, 'benefitKeysToggle-c1');
        expect(find.text('Default key'), findsNothing);
        expect(find.byKey(const Key('benefitKeyCreate-c1')), findsOneWidget);

        await tapKey(tester, 'benefitKeysToggle-c1');
        expect(find.text('Default key'), findsOneWidget);
      });

      testWidgets('use the Chinese labels under the Chinese locale', (tester) async {
        await openPanel(tester, withKeys(), locale: const Locale('zh', 'CN'));

        expect(find.byTooltip('创建于 2026/11/25 17:46'), findsOneWidget);
        expect(find.text('最近使用 2026/11/25 18:07'), findsOneWidget);
        expect(remainingText(tester, 'k1'), '剩余 99.98%');
        expect(remainingText(tester, 'k2'), '剩余 100%');
        expect(usageText(tester, 'k1'), '已使用 ¥0.1084 / ¥500.00');
        expect(usageText(tester, 'k2'), '已使用 ¥0.00 / ¥108.00');
        expect(find.text('暂无 API Key'), findsOneWidget);
        expect(find.byTooltip('更多操作'), findsNWidgets(2));

        await tapKey(tester, 'benefitKeyMenu-k2');
        expect(find.text('修改名称'), findsOneWidget);
        expect(find.text('调整额度'), findsOneWidget);
        expect(find.text('删除'), findsOneWidget);
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();

        await openMenuAction(tester, 'k2', 'Delete');
        expect(find.text('删除 API Key'), findsOneWidget);
        expect(find.textContaining('确定删除「CI key」'), findsOneWidget);
      });

      testWidgets('fill the quota bar with what is left, colored like the bars of a plan', (
        tester,
      ) async {
        final repository = withCards()
          ..benefitCardApiKeys = {
            'c1': const [
              BenefitCardApiKey(id: 'low', name: 'low', usedFen: '0', totalFen: '100'),
              BenefitCardApiKey(id: 'mid', name: 'mid', usedFen: '60', totalFen: '100'),
              BenefitCardApiKey(id: 'full', name: 'full', usedFen: '100', totalFen: '100'),
              BenefitCardApiKey(id: 'over', name: 'over', usedFen: '250', totalFen: '100'),
              BenefitCardApiKey(id: 'none', name: 'none', usedFen: '0', totalFen: '0'),
            ],
          };
        await openPanel(tester, repository);

        expect(usageBar(tester, 'low').fraction, 1, reason: 'nothing spent: the bar is full');
        expect(usageBar(tester, 'low').color, SettingsPalette.green);
        expect(remainingText(tester, 'low'), '100% left');
        expect(usageText(tester, 'low'), 'Used ¥0.00 / ¥1.00');
        expect(usageBar(tester, 'mid').fraction, closeTo(0.4, 1e-9));
        expect(usageBar(tester, 'mid').color, SettingsPalette.orange);
        expect(remainingText(tester, 'mid'), '40% left');
        expect(usageText(tester, 'mid'), 'Used ¥0.60 / ¥1.00');
        expect(usageBar(tester, 'full').fraction, 0, reason: 'all spent: the bar is empty');
        expect(usageBar(tester, 'full').color, SettingsPalette.red);
        expect(remainingText(tester, 'full'), '0% · Used up', reason: 'worded like a plan');
        expect(usageBar(tester, 'over').fraction, 0, reason: 'overspending leaves nothing');
        expect(usageBar(tester, 'over').color, SettingsPalette.red);
        expect(remainingText(tester, 'over'), '0% · Used up', reason: 'never a negative percent');
        expect(usageText(tester, 'over'), 'Used ¥2.50 / ¥1.00', reason: 'the overspend is told');
        expect(usageBar(tester, 'none').fraction, 0, reason: 'no quota, nothing left');
        expect(usageBar(tester, 'none').color, SettingsPalette.red);
        expect(remainingText(tester, 'none'), '0% · Used up');
      });

      testWidgets('show the remaining text plain while there is quota and bold red once used up', (
        tester,
      ) async {
        final repository = withCards()
          ..benefitCardApiKeys = {
            'c1': const [
              BenefitCardApiKey(id: 'low', name: 'low', usedFen: '0', totalFen: '100'),
              BenefitCardApiKey(id: 'mid', name: 'mid', usedFen: '60', totalFen: '100'),
              BenefitCardApiKey(id: 'near', name: 'near', usedFen: '99', totalFen: '100'),
              BenefitCardApiKey(id: 'full', name: 'full', usedFen: '100', totalFen: '100'),
              BenefitCardApiKey(id: 'none', name: 'none', usedFen: '0', totalFen: '0'),
            ],
          };
        await openPanel(tester, repository);
        final palette = SettingsPalette.of(
          tester.element(find.byKey(const Key('benefitKeyRemaining-low'))),
        );

        // The text never takes the color of the bar: orange and red bars still have plain text
        // as long as something is left.
        for (final id in ['low', 'mid', 'near']) {
          final style = remainingStyle(tester, id);
          expect(style.color, palette.primaryText, reason: id);
          expect(style.fontWeight, FontWeight.w500, reason: id);
          expect(style.fontSize, 13, reason: id);
        }
        expect(remainingText(tester, 'near'), '1% left');
        expect(usageBar(tester, 'near').color, SettingsPalette.red, reason: 'a red bar, plain text');

        // Used up, overspent or without quota: the plan's bold red wording.
        for (final id in ['full', 'none']) {
          final style = remainingStyle(tester, id);
          expect(style.color, SettingsPalette.red, reason: id);
          expect(style.fontWeight, FontWeight.w600, reason: id);
          expect(style.fontSize, 13, reason: id);
          expect(remainingText(tester, id), '0% · Used up', reason: id);
        }
      });

      testWidgets('have no hover hint on the used up wording, unlike a plan', (tester) async {
        final repository = withCards()
          ..benefitCardApiKeys = {
            'c1': const [
              BenefitCardApiKey(id: 'full', name: 'full', usedFen: '100', totalFen: '100'),
            ],
          };
        await openPanel(tester, repository);

        expect(
          find.ancestor(
            of: find.byKey(const Key('benefitKeyRemaining-full')),
            matching: find.byType(Tooltip),
          ),
          findsNothing,
        );
        expect(
          find.byTooltip(
            'Usage pauses when any cycle quota is used up and resumes after the quota resets.',
          ),
          findsOneWidget,
          reason: 'only the plan row keeps its own hint about the reset',
        );
      });

      for (final (name, planPercent, keyId, keyUsed) in [
        ('with quota left', 37.0, 'mid', '60'),
        ('used up', 0.0, 'full', '100'),
      ]) {
        testWidgets('word and style the remaining text like a plan row does, $name', (
          tester,
        ) async {
          final repository = withCards()
            ..planUsages = _planUsage(
              UsageWindow(
                kind: UsageWindowKind.fiveHours,
                remainingPercentage: planPercent,
                resetAt: null,
              ),
              UsageWindow(
                kind: UsageWindowKind.sevenDays,
                remainingPercentage: planPercent,
                resetAt: null,
              ),
            )
            ..benefitCardApiKeys = {
              'c1': [
                BenefitCardApiKey(id: keyId, name: keyId, usedFen: keyUsed, totalFen: '100'),
              ],
            };
          await openPanel(tester, repository);

          final planTexts = find.descendant(
            of: find.byType(AccountPlanCard),
            matching: find.textContaining(planPercent == 0 ? 'Used up' : 'left'),
          );
          expect(planTexts, findsWidgets);
          // The 7-day row is the one that carries the used up wording.
          final planText = tester.widget<Text>(planTexts.last);
          final plan = planText.style!;
          final key = remainingStyle(tester, keyId);

          expect(key.color, plan.color);
          expect(key.fontWeight, plan.fontWeight);
          expect(key.fontSize, plan.fontSize);
          if (planPercent == 0) {
            expect(remainingText(tester, keyId), planText.data, reason: 'same words');
          } else {
            // The same wording around a different number.
            expect(remainingText(tester, keyId).replaceFirst('40', '37'), planText.data);
          }
        });
      }

      testWidgets('say used up in Chinese like a plan does', (tester) async {
        final repository = withCards()
          ..benefitCardApiKeys = {
            'c1': const [
              BenefitCardApiKey(id: 'full', name: 'full', usedFen: '100', totalFen: '100'),
              BenefitCardApiKey(id: 'mid', name: 'mid', usedFen: '60', totalFen: '100'),
            ],
          };
        await openPanel(tester, repository, locale: const Locale('zh', 'CN'));

        expect(remainingText(tester, 'full'), '0% · 已耗尽');
        expect(remainingText(tester, 'mid'), '剩余 40%');
      });

      testWidgets('switch the bar color at the same 20 and 50 percent as a plan does', (
        tester,
      ) async {
        final repository = withCards()
          ..benefitCardApiKeys = {
            'c1': const [
              BenefitCardApiKey(id: 'b50', name: 'b50', usedFen: '50', totalFen: '100'),
              BenefitCardApiKey(id: 'b49', name: 'b49', usedFen: '51', totalFen: '100'),
              BenefitCardApiKey(id: 'b20', name: 'b20', usedFen: '80', totalFen: '100'),
              BenefitCardApiKey(id: 'b19', name: 'b19', usedFen: '81', totalFen: '100'),
            ],
          };
        await openPanel(tester, repository);

        expect(remainingText(tester, 'b50'), '50% left');
        expect(usageBar(tester, 'b50').color, SettingsPalette.green, reason: '50 is still green');
        expect(remainingText(tester, 'b49'), '49% left');
        expect(usageBar(tester, 'b49').color, SettingsPalette.orange);
        expect(remainingText(tester, 'b20'), '20% left');
        expect(usageBar(tester, 'b20').color, SettingsPalette.orange, reason: '20 is still orange');
        expect(remainingText(tester, 'b19'), '19% left');
        expect(usageBar(tester, 'b19').color, SettingsPalette.red);
      });

      test('the quota color is green from 50 percent left, orange from 20 and red below', () {
        expect(quotaToneForRemaining(100), SettingsPalette.green);
        expect(quotaToneForRemaining(50), SettingsPalette.green);
        expect(quotaToneForRemaining(49.99), SettingsPalette.orange);
        expect(quotaToneForRemaining(20), SettingsPalette.orange);
        expect(quotaToneForRemaining(19.99), SettingsPalette.red);
        expect(quotaToneForRemaining(0), SettingsPalette.red);
      });

      group('creating', () {
        testWidgets('checks the input, issues the key and shows it once', (tester) async {
          final copied = mockClipboard(tester);
          final repository = withKeys();
          await openPanel(tester, repository);

          await tapKey(tester, 'benefitKeyCreate-c1');
          expect(find.text('Create API key'), findsOneWidget);

          await submit(tester);
          expect(inDialog(find.text('Enter a key name')), findsOneWidget);

          await tester.enterText(find.byKey(const Key('apiKeyNameField')), 'Laptop');
          await submit(tester);
          expect(
            inDialog(find.text('Enter a valid nonnegative quota with up to two decimal places')),
            findsOneWidget,
            reason: 'the quota is required',
          );

          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '1.234');
          await submit(tester);
          expect(
            inDialog(find.text('Enter a valid nonnegative quota with up to two decimal places')),
            findsOneWidget,
            reason: 'at most two decimals',
          );

          await tester.enterText(
            find.byKey(const Key('apiKeyAmountField')),
            '99999999999999999',
          );
          await submit(tester);
          expect(
            inDialog(find.text('The amount exceeds the allowed range')),
            findsOneWidget,
          );
          expect(repository.createdApiKeys, isEmpty, reason: 'nothing is sent while invalid');

          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '108.5');
          await submit(tester);

          expect(repository.createdApiKeys.single, (
            cardId: 'c1',
            name: 'Laptop',
            totalFen: 10850,
          ));
          expect(find.text('New API Key'), findsOneWidget);
          expect(find.text('aos_mk_full-new-key'), findsOneWidget);
          expect(find.textContaining('shown only once'), findsOneWidget);
          expect(find.text('Laptop'), findsOneWidget, reason: 'the list is already refreshed');

          await tester.tap(find.text('Copy API Key'));
          await tester.pump();
          expect(copied, ['aos_mk_full-new-key']);
          expect(find.text('API Key copied'), findsOneWidget);
          expect(
            find.text('aos_mk_full-new-key'),
            findsOneWidget,
            reason: 'copying keeps the dialog open',
          );
          await _drainToasts(tester);

          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();
          expect(
            find.text('aos_mk_full-new-key'),
            findsNothing,
            reason: 'gone for good once closed',
          );
          expect(find.text('Laptop'), findsOneWidget);
        });

        testWidgets('a quota of zero is allowed', (tester) async {
          final repository = withKeys();
          await openPanel(tester, repository);

          await tapKey(tester, 'benefitKeyCreate-c1');
          await tester.enterText(find.byKey(const Key('apiKeyNameField')), '  Empty  ');
          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '0');
          await submit(tester);

          expect(repository.createdApiKeys.single, (
            cardId: 'c1',
            name: 'Empty',
            totalFen: 0,
          ));
        });

        testWidgets('a card without keys gets its first one', (tester) async {
          final repository = withKeys();
          await openPanel(tester, repository);
          expect(find.text('No API keys yet'), findsOneWidget);

          await tapKey(tester, 'benefitKeyCreate-c2');
          await tester.enterText(find.byKey(const Key('apiKeyNameField')), 'First');
          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '5');
          await submit(tester);
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();

          expect(repository.createdApiKeys.single.cardId, 'c2');
          expect(find.text('No API keys yet'), findsNothing);
          expect(find.text('First'), findsOneWidget);
        });

        testWidgets('a refusal is shown in the dialog, which stays open', (tester) async {
          final repository = withKeys()
            ..createApiKeyError = const RemoteApiException(
              code: 20203,
              message: 'benefit card not enabled',
            );
          await openPanel(tester, repository);

          await tapKey(tester, 'benefitKeyCreate-c1');
          await tester.enterText(find.byKey(const Key('apiKeyNameField')), 'Laptop');
          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '1');
          await submit(tester);

          expect(inDialog(find.text('benefit card not enabled')), findsOneWidget);
          expect(find.text('New API Key'), findsNothing);
          expect(find.text('Create API key'), findsOneWidget);

          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsNothing);
          expect(find.text('Laptop'), findsNothing);
        });

        testWidgets('cannot be closed while the request runs', (tester) async {
          final gate = Completer<void>();
          final repository = withKeys();
          await openPanel(tester, repository);
          repository.createApiKeyGate = () => gate.future;

          await tapKey(tester, 'benefitKeyCreate-c1');
          await tester.enterText(find.byKey(const Key('apiKeyNameField')), 'Laptop');
          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '1');
          await tester.tap(find.byKey(const Key('apiKeyDialogSubmit')));
          await tester.pump();

          expect(find.byType(CircularProgressIndicator), findsWidgets);
          await tester.tap(find.text('Cancel'), warnIfMissed: false);
          await tester.pump();
          expect(find.text('Create API key'), findsOneWidget, reason: 'cancel is disabled');

          gate.complete();
          await tester.pumpAndSettle();
          expect(find.text('New API Key'), findsOneWidget);
        });
      });

      group('renaming', () {
        testWidgets('starts from the current name, rejects an empty one and saves', (
          tester,
        ) async {
          final repository = withKeys();
          await openPanel(tester, repository);

          await openMenuAction(tester, 'k1', 'Rename');
          expect(find.text('Rename API key'), findsOneWidget);
          expect(
            tester.widget<TextField>(find.byKey(const Key('apiKeyNameField'))).controller!.text,
            'Default key',
          );

          await tester.enterText(find.byKey(const Key('apiKeyNameField')), '   ');
          await submit(tester);
          expect(inDialog(find.text('Enter a key name')), findsOneWidget);
          expect(repository.renamedApiKeys, isEmpty);

          await tester.enterText(find.byKey(const Key('apiKeyNameField')), 'Main key');
          await submit(tester);

          expect(repository.renamedApiKeys.single, (
            cardId: 'c1',
            keyId: 'k1',
            name: 'Main key',
          ));
          expect(find.byType(Dialog), findsNothing);
          expect(find.text('Main key'), findsOneWidget);
          expect(find.text('Default key'), findsNothing);
          expect(find.text('Key renamed'), findsOneWidget);
          await _drainToasts(tester);
        });

        testWidgets('a refusal is shown in the dialog', (tester) async {
          final repository = withKeys()
            ..renameApiKeyError = const RemoteApiException(
              code: 404,
              message: 'API key does not exist',
            );
          await openPanel(tester, repository);

          await openMenuAction(tester, 'k1', 'Rename');
          await tester.enterText(find.byKey(const Key('apiKeyNameField')), 'Main key');
          await submit(tester);

          expect(inDialog(find.text('API key does not exist')), findsOneWidget);
          expect(find.text('Default key'), findsOneWidget);
          expect(find.text('Key renamed'), findsNothing);
        });
      });

      group('adjusting the quota', () {
        testWidgets('shows the used and current figures and starts from the total', (
          tester,
        ) async {
          await openPanel(tester, withKeys());

          await openMenuAction(tester, 'k1', 'Quota');

          expect(find.text('Adjust API key quota'), findsOneWidget);
          expect(inDialog(find.text('Used quota')), findsOneWidget);
          expect(inDialog(find.text('¥0.10836')), findsOneWidget);
          expect(inDialog(find.text('Current total quota')), findsOneWidget);
          expect(inDialog(find.text('¥500.00')), findsOneWidget);
          expect(
            tester.widget<TextField>(find.byKey(const Key('apiKeyAmountField'))).controller!.text,
            '500.00',
          );
        });

        testWidgets('raising the total sends the difference in fen', (tester) async {
          final repository = withKeys();
          await openPanel(tester, repository);

          await openMenuAction(tester, 'k1', 'Quota');
          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '600');
          await submit(tester);

          expect(repository.quotaAdjustments.single, (
            cardId: 'c1',
            keyId: 'k1',
            adjustFen: 10000,
          ));
          expect(find.byType(Dialog), findsNothing);
          expect(usageText(tester, 'k1'), 'Used ¥0.1084 / ¥600.00', reason: 'the new total');
          expect(remainingText(tester, 'k1'), '99.98% left');
          expect(find.text('Quota updated'), findsOneWidget);
          await _drainToasts(tester);
        });

        testWidgets('lowering the total sends a negative difference', (tester) async {
          final repository = withKeys();
          await openPanel(tester, repository);

          await openMenuAction(tester, 'k1', 'Quota');
          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '400.5');
          await submit(tester);

          expect(repository.quotaAdjustments.single.adjustFen, -9950);
          expect(usageText(tester, 'k1'), 'Used ¥0.1084 / ¥400.50', reason: 'the new total');
          expect(remainingText(tester, 'k1'), '99.97% left');
          await _drainToasts(tester);
        });

        testWidgets('a total below what is spent is refused before asking the server', (
          tester,
        ) async {
          final repository = withCards()
            ..benefitCardApiKeys = {
              'c1': const [
                BenefitCardApiKey(id: 'k9', name: 'Busy', usedFen: '150.4', totalFen: '500'),
              ],
            };
          await openPanel(tester, repository);

          await openMenuAction(tester, 'k9', 'Quota');
          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '1.5');
          await submit(tester);

          expect(
            inDialog(find.text('The new total cannot be lower than the used quota')),
            findsOneWidget,
          );
          expect(repository.quotaAdjustments, isEmpty);

          // Just above what is spent is accepted: 1.51 yuan is 151 fen, over the 150.4 used.
          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '1.51');
          await submit(tester);
          expect(repository.quotaAdjustments.single.adjustFen, -349);
          await _drainToasts(tester);
        });

        testWidgets('an unchanged total just closes the dialog', (tester) async {
          final repository = withKeys();
          await openPanel(tester, repository);

          await openMenuAction(tester, 'k1', 'Quota');
          await submit(tester);

          expect(find.byType(Dialog), findsNothing);
          expect(repository.quotaAdjustments, isEmpty);
          expect(find.text('Quota updated'), findsNothing);
        });

        testWidgets('an invalid or huge total is rejected', (tester) async {
          final repository = withKeys();
          await openPanel(tester, repository);

          await openMenuAction(tester, 'k1', 'Quota');
          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '');
          await submit(tester);
          expect(
            inDialog(find.text('Enter a valid nonnegative quota with up to two decimal places')),
            findsOneWidget,
          );

          await tester.enterText(
            find.byKey(const Key('apiKeyAmountField')),
            '99999999999999999',
          );
          await submit(tester);
          expect(
            inDialog(find.text('The amount exceeds the allowed range')),
            findsOneWidget,
          );
          expect(repository.quotaAdjustments, isEmpty);
        });

        testWidgets('a refusal is shown in the dialog', (tester) async {
          final repository = withKeys()
            ..adjustApiKeyQuotaError = const RemoteApiException(
              code: 400,
              message: 'quota is below the used amount',
            );
          await openPanel(tester, repository);

          await openMenuAction(tester, 'k1', 'Quota');
          await tester.enterText(find.byKey(const Key('apiKeyAmountField')), '600');
          await submit(tester);

          expect(inDialog(find.text('quota is below the used amount')), findsOneWidget);
          expect(find.text('Quota updated'), findsNothing);
        });
      });

      group('deleting', () {
        testWidgets('asks first, then removes the key', (tester) async {
          final repository = withKeys();
          await openPanel(tester, repository);

          await openMenuAction(tester, 'k2', 'Delete');
          expect(find.text('Delete API key'), findsOneWidget);
          expect(find.textContaining('Delete "CI key"?'), findsOneWidget);

          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(repository.deletedApiKeys, isEmpty);
          expect(find.text('CI key'), findsOneWidget);

          await openMenuAction(tester, 'k2', 'Delete');
          await submit(tester);

          expect(repository.deletedApiKeys.single, (cardId: 'c1', keyId: 'k2'));
          expect(find.byType(Dialog), findsNothing);
          expect(find.text('CI key'), findsNothing);
          expect(find.text('Default key'), findsOneWidget);
          expect(find.text('API key deleted'), findsOneWidget);
          await _drainToasts(tester);
        });

        testWidgets('removing the last key shows the empty state', (tester) async {
          final repository = withCards()
            ..benefitCardApiKeys = {
              'c1': [defaultKey],
            };
          await openPanel(tester, repository);

          await openMenuAction(tester, 'k1', 'Delete');
          await submit(tester);

          expect(find.text('Default key'), findsNothing);
          expect(find.text('No API keys yet'), findsNWidgets(2));
          await _drainToasts(tester);
        });

        testWidgets('a refusal is shown in the dialog', (tester) async {
          final repository = withKeys()
            ..deleteApiKeyError = const RemoteApiException(
              code: 404,
              message: 'API key does not exist',
            );
          await openPanel(tester, repository);

          await openMenuAction(tester, 'k2', 'Delete');
          await submit(tester);

          expect(inDialog(find.text('API key does not exist')), findsOneWidget);
          expect(find.text('CI key'), findsOneWidget);
          expect(find.text('API key deleted'), findsNothing);
        });
      });
    });

    testWidgets('a failing card list shows the error with a retry and keeps the billing cards', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = FakeFinanceRepository()
        ..benefitCardsError = Exception('server busy');
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      expect(find.text('Benefit cards'), findsOneWidget);
      expect(find.text('Failed to load benefit cards'), findsOneWidget);
      expect(find.text('server busy'), findsOneWidget);
      expect(find.text('Balance'), findsOneWidget);
      expect(find.text('Current plan'), findsOneWidget);

      repository
        ..benefitCardsError = null
        ..benefitCards = const [proCard];
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('Failed to load benefit cards'), findsNothing);
      expect(find.text('Pro card'), findsOneWidget);
    });

    testWidgets('a failing savings overview still shows the cards', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = withCards()
        ..savingsSummaryError = Exception('savings are down');
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();

      expect(find.text('Failed to load savings'), findsOneWidget);
      expect(find.text('Pro card'), findsOneWidget);
      expect(find.text('Team card'), findsOneWidget);
    });

    testWidgets('are reloaded together with the billing data after the web visit', (
      tester,
    ) async {
      _useLargeSurface(tester);
      final repository = withCards();
      await tester.pumpWidget(_app(repository: repository));
      await tester.pumpAndSettle();
      expect(repository.benefitCardsCalls, 1);
      expect(repository.savingsSummaryCalls, 1);

      repository.savingsSummary = const SavingsSummary(
        todayFen: '5000',
        weekFen: '5000',
        monthFen: '5000',
      );
      await _openWebAndReturn(tester);

      expect(repository.benefitCardsCalls, 2);
      expect(repository.savingsSummaryCalls, 2);
      expect(find.text('¥50.00'), findsNWidgets(3));
    });

    group('savings details', () {
      Finder savingsDetails() => find.byKey(const Key('benefitSavingsDetails'));

      testWidgets('open the savings details of the web version, not a native dialog', (
        tester,
      ) async {
        _useLargeSurface(tester);
        final opened = <Uri>[];
        final repository = withCards();
        await tester.pumpWidget(_app(repository: repository, opened: opened));
        await tester.pumpAndSettle();

        await tester.tap(savingsDetails());
        await tester.pump();

        // The benefit cards, and with them the savings details, are in the account section of
        // the web version, not in its finance section; `savings-details` opens the dialog.
        expect(opened.map((e) => e.toString()), [
          '$_server/agentos-web/user?app=settings&section=account&action=savings-details',
        ]);
        expect(find.byType(Dialog), findsNothing);
        expect(repository.savingsRecordRequests, isEmpty, reason: 'the list is not loaded natively');
      });

      testWidgets('are labelled just "Details" and look like top up', (tester) async {
        _useLargeSurface(tester);
        await tester.pumpWidget(_app(repository: withCards()));
        await tester.pumpAndSettle();

        expect(find.text('Savings details'), findsNothing);
        expect(
          find.descendant(of: savingsDetails(), matching: find.text('Details')),
          findsOneWidget,
        );
        expect(tester.widget(savingsDetails()), isA<WebLinkButton>());

        final details = tester.widget<OutlinedButton>(
          find.descendant(of: savingsDetails(), matching: find.byType(OutlinedButton)),
        );
        final topUp = tester.widget<OutlinedButton>(
          find.ancestor(of: find.text('Top up'), matching: find.byType(OutlinedButton)),
        );
        expect(
          tester
              .widget<Icon>(
                find.descendant(of: savingsDetails(), matching: find.byType(Icon)),
              )
              .icon,
          webLinkIcon,
        );
        expect(
          details.style!.foregroundColor?.resolve({}),
          topUp.style!.foregroundColor?.resolve({}),
        );
        expect(details.style!.side?.resolve({}), topUp.style!.side?.resolve({}));
        expect(details.style!.padding?.resolve({}), topUp.style!.padding?.resolve({}));
      });

      testWidgets('are reloaded after coming back from the web version', (tester) async {
        _useLargeSurface(tester);
        final repository = withCards();
        await tester.pumpWidget(_app(repository: repository));
        await tester.pumpAndSettle();
        expect(repository.savingsSummaryCalls, 1);

        await tester.tap(savingsDetails());
        await tester.pump();
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/lifecycle',
          const StringCodec().encodeMessage('AppLifecycleState.resumed'),
          (_) {},
        );
        await tester.pumpAndSettle();

        expect(repository.savingsSummaryCalls, 2);
      });

      testWidgets('show an error toast when the browser cannot be opened', (tester) async {
        _useLargeSurface(tester);
        final opened = <Uri>[];
        await tester.pumpWidget(
          _app(repository: withCards(), opened: opened, openSucceeds: false),
        );
        await tester.pumpAndSettle();

        await tester.tap(savingsDetails());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(opened, hasLength(1));
        expect(find.text('Unable to open the web page'), findsOneWidget);
        await _drainToasts(tester);
      });
    });

    for (final locale in [const Locale('en', 'US'), const Locale('zh', 'CN')]) {
      testWidgets(
        'fit the narrowest settings window without overflow (${locale.languageCode})',
        (tester) async {
          _useLargeSurface(tester);
          final repository = FakeFinanceRepository()
            ..benefitCards = const [
              UserBenefitCard(
                cardId: 'c1',
                cardName:
                    'A benefit card with a very long name that keeps going and going',
                enabled: true,
                baseUrl:
                    'https://a.very.long.host.name.for.testing.example-domain.com/agentos-server',
              ),
              UserBenefitCard(
                cardId: 'c2',
                cardName: 'Stopped card',
                enabled: false,
              ),
            ]
            ..benefitCardModels = {
              'c1': [
                for (var i = 0; i < 12; i++)
                  BenefitCardModel(
                    modelId: 'bc_$i',
                    modelName: 'a-model-with-a-quite-long-name-$i',
                    provider: 'Some Provider',
                  ),
              ],
            }
            ..benefitCardApiKeys = {
              'c1': [
                BenefitCardApiKey(
                  id: 'k1',
                  name: 'An API key with a very long name that keeps going and going',
                  maskedApiKey: 'aos_mk_******0rtB-Q-with-a-very-long-tail',
                  usedFen: '123456789.1234567',
                  totalFen: '98765432198765',
                  createdAt: DateTime(2026, 11, 25, 17, 46),
                  lastUsedAt: DateTime(2026, 11, 25, 18, 7),
                ),
                const BenefitCardApiKey(
                  id: 'k2',
                  name: 'Short',
                  usedFen: '0',
                  totalFen: '0',
                ),
              ],
            }
            ..savingsSummary = const SavingsSummary(
              todayFen: '123456789.1234567',
              weekFen: '987654321.7654321',
              monthFen: '99999999999.999',
            );

          await tester.pumpWidget(
            GetMaterialApp(
              translations: AppTranslations(),
              locale: locale,
              home: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(24),
                  child: SizedBox(
                    width: 552,
                    child: AccountPanel(
                      account: Account(
                        name: 'Alice',
                        email: 'alice@example.com',
                        mobile: '13800000000',
                      ),
                      isLoadingAccount: false,
                      serverAddress: _server,
                      accessToken: null,
                      onLogout: () {},
                      onReloadAccount: () {},
                      repository: repository,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('benefitKey-k1')), findsOneWidget);

          await tester.tap(find.byKey(const Key('benefitModels-c1')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          for (final (menu, action) in [
            (null, 'benefitKeyCreate-c1'),
            ('benefitKeyMenu-k1', 'benefitKeyQuota-k1'),
            ('benefitKeyMenu-k1', 'benefitKeyDelete-k1'),
          ]) {
            if (menu != null) {
              await tester.ensureVisible(find.byKey(Key(menu)));
              await tester.tap(find.byKey(Key(menu)));
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull, reason: 'menu for $action');
            }
            await tester.ensureVisible(find.byKey(Key(action)));
            await tester.tap(find.byKey(Key(action)));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: action);
            expect(find.byType(Dialog), findsOneWidget, reason: action);
            await tester.tap(find.text(locale.languageCode == 'zh' ? '取消' : 'Cancel'));
            await tester.pumpAndSettle();
          }

          // The two web links of the detail lists fit next to their captions as well.
          for (final key in ['balanceUsageDetails', 'benefitSavingsDetails']) {
            await tester.ensureVisible(find.byKey(Key(key)));
            await tester.pumpAndSettle();
            expect(find.byKey(Key(key)), findsOneWidget, reason: key);
            expect(tester.takeException(), isNull, reason: key);
          }
        },
      );
    }
  });
}
