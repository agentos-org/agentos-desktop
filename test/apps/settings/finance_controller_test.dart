import 'dart:async';

import 'package:agentos_desktop/apps/settings/controllers/finance_controller.dart';
import 'package:agentos_desktop/kernel/event/event_bus.dart';
import 'package:agentos_desktop/kernel/event/events.dart';
import 'package:agentos_desktop/services/finance/finance_models.dart';
import 'package:agentos_desktop/services/finance/finance_repository.dart';
import 'package:agentos_desktop/services/remote/remote_api_exception.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_finance_repository.dart';

void main() {
  late FakeFinanceRepository repository;
  late FinanceController controller;

  setUp(() {
    repository = FakeFinanceRepository();
    controller = FinanceController(repository);
  });

  tearDown(() => controller.dispose());

  group('load', () {
    test('loads every section and becomes ready', () async {
      expect(controller.state, FinanceLoadState.idle);

      final states = <FinanceLoadState>[];
      controller.addListener(() => states.add(controller.state));
      await controller.load();

      expect(states, [FinanceLoadState.loading, FinanceLoadState.ready]);
      expect(controller.subscription.planId, 'pro');
      expect(controller.balance!.balanceFen, 1310);
      expect(controller.usageSummary!.todayFen, '0.514772');
      expect(controller.payAsYouGo!.available, isTrue);
      expect(controller.currentPlanUsage!.windows, hasLength(2));
      expect(controller.hasPartialFailure, isFalse);
      expect(controller.isRefreshing, isFalse);
    });

    test('an account without a subscription record is on the free plan', () async {
      repository.subscription = null;
      await controller.load();

      expect(controller.state, FinanceLoadState.ready);
      expect(controller.subscription.isPaid, isFalse);
    });

    test('a server without billing support hides the section', () async {
      repository.subscriptionError = const FinanceUnsupportedException();
      await controller.load();

      expect(controller.state, FinanceLoadState.unsupported);
      expect(controller.balance, isNull);
    });

    test('unsupported also clears data that was loaded before', () async {
      await controller.load();
      expect(controller.state, FinanceLoadState.ready);

      repository.subscriptionError = const FinanceUnsupportedException();
      await controller.load();

      expect(controller.state, FinanceLoadState.unsupported);
      expect(controller.balance, isNull);
      expect(controller.payAsYouGo, isNull);
    });

    test('failing essential data on the first load is an error', () async {
      repository.balanceError = const RemoteApiException(
        httpStatus: 500,
        message: 'database down',
      );
      await controller.load();

      expect(controller.state, FinanceLoadState.error);
      expect(controller.errorMessage, 'database down');
    });

    test('non-essential failures degrade to a partial result', () async {
      repository.summaryError = Exception('summary failed');
      repository.planUsagesError = Exception('usage failed');
      repository.payAsYouGoError = Exception('policy failed');
      await controller.load();

      expect(controller.state, FinanceLoadState.ready);
      expect(controller.hasPartialFailure, isTrue);
      expect(controller.usageSummary, isNull);
      expect(controller.currentPlanUsage, isNull);
      expect(controller.payAsYouGo, isNull);
      expect(controller.balance, isNotNull);
    });

    test('a failed refresh keeps the old data and reports the error', () async {
      await controller.load();

      repository.balanceError = Exception('timeout');
      await controller.load();

      expect(controller.state, FinanceLoadState.ready);
      expect(controller.balance!.balanceFen, 1310);
      expect(controller.refreshError, 'timeout');
      expect(controller.isRefreshing, isFalse);

      repository.balanceError = null;
      await controller.load();
      expect(controller.refreshError, isNull);
    });

    test('losing the login on a refresh drops the old data', () async {
      await controller.load();
      expect(controller.state, FinanceLoadState.ready);

      repository.balanceError = const RemoteAuthException(
        RemoteAuthFailure.sessionExpired,
        'Session expired',
      );
      await controller.load();

      expect(controller.state, FinanceLoadState.error);
      expect(controller.errorMessage, 'Session expired');
      expect(controller.balance, isNull);
      expect(controller.usageSummary, isNull);
      expect(controller.currentPlanUsage, isNull);
      expect(controller.payAsYouGo, isNull);
      expect(controller.refreshError, isNull);
      expect(controller.hasPartialFailure, isFalse);
      expect(controller.isRefreshing, isFalse);
    });

    test('losing the login on the first load is an error', () async {
      repository.subscriptionError = const RemoteAuthException(
        RemoteAuthFailure.notAuthenticated,
        'Not signed in',
      );
      await controller.load();

      expect(controller.state, FinanceLoadState.error);
      expect(controller.errorMessage, 'Not signed in');
      expect(controller.balance, isNull);
    });

    test('a login lost on optional data also drops everything', () async {
      await controller.load();

      repository.summaryError = const RemoteAuthException(
        RemoteAuthFailure.unauthorized,
        'Unauthorized',
      );
      await controller.load();

      expect(controller.state, FinanceLoadState.error);
      expect(controller.errorMessage, 'Unauthorized');
      expect(controller.balance, isNull);
    });

    test('the data comes back after signing in again', () async {
      await controller.load();
      repository.balanceError = const RemoteAuthException(
        RemoteAuthFailure.sessionExpired,
        'Session expired',
      );
      await controller.load();
      expect(controller.state, FinanceLoadState.error);

      repository.balanceError = null;
      await controller.load();

      expect(controller.state, FinanceLoadState.ready);
      expect(controller.balance!.balanceFen, 1310);
      expect(controller.errorMessage, isNull);
    });

    test('a refresh failure of optional data keeps its previous value', () async {
      await controller.load();

      repository.summaryError = Exception('x');
      await controller.load();

      expect(controller.usageSummary!.recent7DaysFen, '507.8502348');
      expect(controller.hasPartialFailure, isTrue);
    });

    test('an outdated response never overwrites a newer one', () async {
      final firstGate = Completer<void>();
      var call = 0;
      repository.balanceGate = () {
        call++;
        return call == 1 ? firstGate.future : Future.value();
      };

      repository.balance = const UserBalance(
        balanceFen: 111,
        giftBalanceFen: 0,
        autoRenew: false,
        pendingFen: '0',
      );
      final slow = controller.load();

      // Newer request completes first with different data.
      await Future<void>.delayed(Duration.zero);
      repository.balance = const UserBalance(
        balanceFen: 222,
        giftBalanceFen: 0,
        autoRenew: false,
        pendingFen: '0',
      );
      await controller.load();
      expect(controller.balance!.balanceFen, 222);

      firstGate.complete();
      await slow;
      expect(controller.balance!.balanceFen, 222);
      expect(controller.state, FinanceLoadState.ready);
    });

    test('disposing during a load does not notify', () async {
      final gate = Completer<void>();
      repository.balanceGate = () => gate.future;
      final pending = controller.load();

      controller.dispose();
      gate.complete();
      await pending;

      // Re-created for tearDown, which disposes it again.
      controller = FinanceController(repository);
    });
  });

  group('quota selection', () {
    PlanUsage plan(String? id, String name) => PlanUsage(
          planId: id,
          nameZh: name,
          nameEn: name,
          windows: const [
            UsageWindow(
              kind: UsageWindowKind.fiveHours,
              remainingPercentage: 50,
              resetAt: null,
            ),
          ],
        );

    test('the plan matching the subscription is the current one', () async {
      repository.planUsages = [plan('free', 'Free'), plan('pro', 'Pro')];
      await controller.load();

      expect(controller.currentPlanUsage!.nameEn, 'Pro');
      expect(controller.fallbackPlanUsages.map((e) => e.nameEn), ['Free']);
    });

    test('without a match the first plan is the current one', () async {
      repository.planUsages = [plan('a', 'A'), plan('b', 'B')];
      await controller.load();

      expect(controller.currentPlanUsage!.nameEn, 'A');
      expect(controller.fallbackPlanUsages.map((e) => e.nameEn), ['B']);
    });
  });

  group('setAutoRenew', () {
    test('updates optimistically and keeps the new value on success', () async {
      await controller.load();

      final seen = <bool>[];
      controller.addListener(() => seen.add(controller.balance!.autoRenew));
      final error = await controller.setAutoRenew(true);

      expect(error, isNull);
      expect(repository.autoRenewRequests, [true]);
      expect(controller.balance!.autoRenew, isTrue);
      expect(controller.autoRenewBusy, isFalse);
      expect(seen.first, isTrue, reason: 'switch flips before the request ends');
    });

    test('rolls back and returns the message when the server refuses', () async {
      await controller.load();
      repository.setAutoRenewError = const RemoteApiException(
        httpStatus: 200,
        code: 20002,
        message: 'plan cannot auto-renew',
      );

      final error = await controller.setAutoRenew(true);

      expect(error, 'plan cannot auto-renew');
      expect(controller.balance!.autoRenew, isFalse);
      expect(controller.autoRenewBusy, isFalse);
    });

    test('ignores no-op changes and calls before data is loaded', () async {
      expect(await controller.setAutoRenew(true), isNull);
      expect(repository.autoRenewRequests, isEmpty);

      await controller.load();
      expect(await controller.setAutoRenew(false), isNull);
      expect(repository.autoRenewRequests, isEmpty);
    });
  });

  group('setPayAsYouGo', () {
    test('stores the policy returned by the server', () async {
      await controller.load();

      final error = await controller.setPayAsYouGo(PayAsYouGoStrategy.persistent);

      expect(error, isNull);
      expect(repository.payAsYouGoRequests, [PayAsYouGoStrategy.persistent]);
      expect(controller.payAsYouGo!.strategy, PayAsYouGoStrategy.persistent);
      expect(controller.payAsYouGoBusy, isFalse);
    });

    test('keeps the previous policy and returns the message on failure', () async {
      await controller.load();
      repository.setPayAsYouGoError = Exception('no model configured');

      final error = await controller.setPayAsYouGo(PayAsYouGoStrategy.priority);

      expect(error, 'no model configured');
      expect(controller.payAsYouGo!.strategy, PayAsYouGoStrategy.off);
      expect(controller.payAsYouGoBusy, isFalse);
    });

    test('rejects a second request while one is running', () async {
      await controller.load();
      final first = controller.setPayAsYouGo(PayAsYouGoStrategy.temporary);
      final second = await controller.setPayAsYouGo(PayAsYouGoStrategy.priority);
      await first;

      expect(second, isNull);
      expect(repository.payAsYouGoRequests, [PayAsYouGoStrategy.temporary]);
    });

    group('change event', () {
      late List<BillingEvent> events;
      late StreamSubscription<BillingEvent> subscription;

      setUp(() {
        events = [];
        subscription = eventBus.on<BillingEvent>().listen(events.add);
      });

      tearDown(() => subscription.cancel());

      test('is emitted once the server has saved the strategy', () async {
        await controller.load();

        await controller.setPayAsYouGo(PayAsYouGoStrategy.persistent);
        await pumpEventQueue();

        expect(events, hasLength(1));
        expect(events.single, isA<PayAsYouGoChangedEvent>());
      });

      test('is emitted when the feature is turned off', () async {
        await controller.load();
        await controller.setPayAsYouGo(PayAsYouGoStrategy.persistent);
        await pumpEventQueue();
        events.clear();

        await controller.setPayAsYouGo(PayAsYouGoStrategy.off);
        await pumpEventQueue();

        expect(events.single, isA<PayAsYouGoChangedEvent>());
      });

      test('is not emitted when the server refuses the change', () async {
        await controller.load();
        repository.setPayAsYouGoError = Exception('no model configured');

        await controller.setPayAsYouGo(PayAsYouGoStrategy.priority);
        await pumpEventQueue();

        expect(events, isEmpty);
      });

      test('is not emitted again for a request that was rejected as busy', () async {
        await controller.load();

        final first = controller.setPayAsYouGo(PayAsYouGoStrategy.temporary);
        await controller.setPayAsYouGo(PayAsYouGoStrategy.priority);
        await first;
        await pumpEventQueue();

        expect(events, hasLength(1));
      });
    });
  });
}
