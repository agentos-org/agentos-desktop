import 'package:agentos_desktop/services/finance/finance_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UserBalance', () {
    test('parses the server payload', () {
      final balance = UserBalance.fromJson({
        'balance': 1310,
        'giftBalance': 485,
        'autoRenew': true,
        'pendingAmount': '0.84387225',
      });
      expect(balance.balanceFen, 1310);
      expect(balance.giftBalanceFen, 485);
      expect(balance.autoRenew, isTrue);
      expect(balance.pendingFen, '0.84387225');
    });

    test('falls back to neutral defaults', () {
      final balance = UserBalance.fromJson({});
      expect(balance.balanceFen, 0);
      expect(balance.giftBalanceFen, 0);
      expect(balance.autoRenew, isFalse);
      expect(balance.pendingFen, '0');
    });

    test('accepts numeric strings and doubles for the integer fields', () {
      final balance = UserBalance.fromJson({'balance': '250', 'giftBalance': 10.0});
      expect(balance.balanceFen, 250);
      expect(balance.giftBalanceFen, 10);
    });

    test('copyWith only changes auto renew', () {
      final balance = UserBalance.fromJson({'balance': 5, 'pendingAmount': '1'});
      final changed = balance.copyWith(autoRenew: true);
      expect(changed.autoRenew, isTrue);
      expect(changed.balanceFen, 5);
      expect(changed.pendingFen, '1');
    });
  });

  group('UsageSummary / UsageRecord', () {
    test('summary keeps decimal strings', () {
      final summary = UsageSummary.fromJson({
        'todayAmount': '0.514772',
        'recent7DaysAmount': '507.8502348',
      });
      expect(summary.todayFen, '0.514772');
      expect(summary.recent7DaysFen, '507.8502348');
      expect(UsageSummary.fromJson({}).todayFen, '0');
    });

    test('record parses the millisecond timestamp and model label', () {
      final millis = DateTime(2026, 11, 17, 10, 0).millisecondsSinceEpoch;
      final record = UsageRecord.fromJson({
        'modelId': 'gpt-x',
        'modelName': '',
        'cardName': ' Pro card ',
        'occurredAt': millis,
        'amount': '0.12',
      });
      expect(record.displayModel, 'gpt-x');
      expect(record.cardName, 'Pro card');
      expect(record.occurredAt, DateTime(2026, 11, 17, 10, 0));
      expect(record.amountFen, '0.12');
    });
  });

  group('PagedResult', () {
    test('parses items and limits them to the page size', () {
      final page = PagedResult<UsageRecord>.fromJson(
        {
          'pageNum': 2,
          'pageSize': 2,
          'totalSize': 5,
          'totalPages': 3,
          'contentData': [
            {'modelId': 'a', 'amount': '1'},
            {'modelId': 'b', 'amount': '2'},
            {'modelId': 'c', 'amount': '3'},
            'not an object',
          ],
        },
        UsageRecord.fromJson,
        fallbackPageNum: 1,
        fallbackPageSize: 2,
      );
      expect(page.items.map((e) => e.modelId), ['a', 'b']);
      expect(page.pageNum, 2);
      expect(page.total, 5);
      expect(page.totalPages, 3);
    });

    test('derives total pages when the server omits them', () {
      final page = PagedResult<UsageRecord>.fromJson(
        {'totalSize': 17},
        UsageRecord.fromJson,
        fallbackPageNum: 1,
        fallbackPageSize: 8,
      );
      expect(page.items, isEmpty);
      expect(page.pageSize, 8);
      expect(page.totalPages, 3);
    });
  });

  group('PayAsYouGo', () {
    test('strategy parsing is case-insensitive and defaults to off', () {
      expect(PayAsYouGoStrategy.parse('persistent'), PayAsYouGoStrategy.persistent);
      expect(PayAsYouGoStrategy.parse('PRIORITY'), PayAsYouGoStrategy.priority);
      expect(PayAsYouGoStrategy.parse('TEMPORARY'), PayAsYouGoStrategy.temporary);
      expect(PayAsYouGoStrategy.parse('MIXED'), PayAsYouGoStrategy.mixed);
      expect(PayAsYouGoStrategy.parse('mixed'), PayAsYouGoStrategy.mixed);
      expect(PayAsYouGoStrategy.parse('whatever'), PayAsYouGoStrategy.off);
      expect(PayAsYouGoStrategy.parse(null), PayAsYouGoStrategy.off);
    });

    test('only strategies other than off are selectable and enabled', () {
      expect(PayAsYouGoStrategy.selectable, isNot(contains(PayAsYouGoStrategy.off)));
      expect(PayAsYouGoStrategy.off.isEnabled, isFalse);
      expect(PayAsYouGoStrategy.priority.isEnabled, isTrue);
      expect(PayAsYouGoStrategy.priority.wireName, 'PRIORITY');
      expect(PayAsYouGoStrategy.mixed.isEnabled, isTrue);
      expect(PayAsYouGoStrategy.mixed.wireName, 'MIXED');
    });

    test('the four strategies are offered in the same order as the web', () {
      expect(PayAsYouGoStrategy.selectable, [
        PayAsYouGoStrategy.temporary,
        PayAsYouGoStrategy.persistent,
        PayAsYouGoStrategy.priority,
        PayAsYouGoStrategy.mixed,
      ]);
    });

    test('policy is unavailable unless the server says so', () {
      final policy = PayAsYouGoPolicy.fromJson({'strategy': 'TEMPORARY'});
      expect(policy.strategy, PayAsYouGoStrategy.temporary);
      expect(policy.active, isFalse);
      expect(policy.available, isFalse);
      expect(
        PayAsYouGoPolicy.fromJson({'available': true, 'active': true}).available,
        isTrue,
      );
    });
  });

  group('CurrentSubscription', () {
    final now = DateTime(2026, 11, 17, 12);

    CurrentSubscription paid({
      DateTime? start,
      DateTime? end,
      bool isPublic = true,
    }) {
      return CurrentSubscription(
        planId: 'p1',
        nameZh: '专业版',
        nameEn: 'Pro',
        planType: SubscriptionPlanType.paid,
        billingCycle: BillingCycle.monthly,
        priceFen: 1000,
        isPublic: isPublic,
        startTime: start,
        endTime: end,
      );
    }

    test('parses a paid plan', () {
      final plan = CurrentSubscription.fromJson({
        'id': 'p1',
        'nameZh': '专业版',
        'nameEn': 'Pro',
        'planType': 'PAID',
        'billingCycle': 'YEARLY',
        'priceAmount': 99900,
        'isPublic': true,
        'startTime': '2026-01-01T00:00:00',
        'endTime': '2027-01-01T00:00:00',
      });
      expect(plan.isPaid, isTrue);
      expect(plan.billingCycle, BillingCycle.yearly);
      expect(plan.priceFen, 99900);
      expect(plan.endTime, DateTime(2027, 1, 1));
    });

    test('unknown plan type is treated as free', () {
      final plan = CurrentSubscription.fromJson({'planType': 'WHATEVER'});
      expect(plan.isPaid, isFalse);
      expect(plan.billingCycle, isNull);
      expect(plan.priceFen, isNull);
    });

    test('lifecycle status depends on the validity window', () {
      expect(paid().statusAt(now), SubscriptionStatus.active);
      expect(
        paid(end: now.subtract(const Duration(days: 1))).statusAt(now),
        SubscriptionStatus.expired,
      );
      expect(
        paid(start: now.add(const Duration(days: 1))).statusAt(now),
        SubscriptionStatus.pending,
      );
      expect(const CurrentSubscription.free().statusAt(now), SubscriptionStatus.active);
    });

    test('non-public paid plans are admin assigned', () {
      expect(paid(isPublic: false).isAdminAssigned, isTrue);
      expect(paid().isAdminAssigned, isFalse);
      expect(const CurrentSubscription.free().isAdminAssigned, isFalse);
    });

    test('display name follows the preferred language with fallback', () {
      expect(paid().displayName(preferChinese: true), '专业版');
      expect(paid().displayName(preferChinese: false), 'Pro');
      const onlyEnglish = CurrentSubscription(
        planId: 'x',
        nameZh: '',
        nameEn: 'Only',
        planType: SubscriptionPlanType.free,
      );
      expect(onlyEnglish.displayName(preferChinese: true), 'Only');
      expect(const CurrentSubscription.free().displayName(preferChinese: true), isNull);
    });
  });

  group('PlanUsage', () {
    test('windows are ordered 5h then 7d and clamped', () {
      final usage = PlanUsage.fromJson({
        'planId': 'p1',
        'nameZh': '专业版',
        'usage': {
          '7d': {'remainingPercentage': 150, 'resetAt': '2026-11-24T16:34:00'},
          '5h': {'remainingPercentage': '22.78%', 'resetAt': null},
        },
      });
      expect(usage.planId, 'p1');
      expect(usage.windows.map((w) => w.kind), [
        UsageWindowKind.fiveHours,
        UsageWindowKind.sevenDays,
      ]);
      expect(usage.windows[0].remainingPercentage, closeTo(22.78, 1e-9));
      expect(usage.windows[0].resetAt, isNull);
      expect(usage.windows[1].remainingPercentage, 100);
      expect(usage.windows[1].resetAt, DateTime(2026, 11, 24, 16, 34));
    });

    test('invalid or missing windows are skipped', () {
      final usage = PlanUsage.fromJson({
        'usage': {
          '5h': {'remainingPercentage': 'n/a'},
          '7d': 'oops',
        },
      });
      expect(usage.planId, isNull);
      expect(usage.windows, isEmpty);
      expect(PlanUsage.fromJson({}).windows, isEmpty);
    });
  });

  group('UsageWindowsDisplay', () {
    UsageWindow window(
      UsageWindowKind kind,
      double percent, {
      DateTime? resetAt,
    }) {
      return UsageWindow(kind: kind, remainingPercentage: percent, resetAt: resetAt);
    }

    final reset = DateTime(2026, 11, 24);

    test('exhausted badge is shown once on the 7-day row when it is exhausted', () {
      final five = window(UsageWindowKind.fiveHours, 0, resetAt: reset);
      final seven = window(UsageWindowKind.sevenDays, 0, resetAt: reset);
      final all = [five, seven];
      expect(all.showsExhaustedBadge(five), isFalse);
      expect(all.showsExhaustedBadge(seven), isTrue);
      expect(all.showsResetHint(five), isFalse);
      expect(all.showsResetHint(seven), isTrue);
    });

    test('a lone exhausted 5-hour cycle shows its own badge and reset', () {
      final five = window(UsageWindowKind.fiveHours, 0, resetAt: reset);
      final seven = window(UsageWindowKind.sevenDays, 80, resetAt: reset);
      final all = [five, seven];
      expect(all.showsExhaustedBadge(five), isTrue);
      expect(all.showsExhaustedBadge(seven), isFalse);
      expect(all.showsResetHint(five), isTrue);
      expect(all.showsResetHint(seven), isTrue);
    });

    test('no reset hint without a reset time', () {
      final five = window(UsageWindowKind.fiveHours, 50);
      expect([five].showsResetHint(five), isFalse);
    });

    test('an untouched 5-hour cycle is blocked while the 7-day cycle is exhausted', () {
      // Never used before or after: the 5-hour cycle has not started (full, no reset time).
      final five = window(UsageWindowKind.fiveHours, 100);
      final seven = window(UsageWindowKind.sevenDays, 0, resetAt: reset);
      final all = [five, seven];
      expect(all.isBlockedBySevenDays(five), isTrue);
      expect(all.isBlockedBySevenDays(seven), isFalse);
    });

    test('an exhausted 5-hour cycle is also blocked by an exhausted 7-day cycle', () {
      final five = window(UsageWindowKind.fiveHours, 0, resetAt: reset);
      final seven = window(UsageWindowKind.sevenDays, 0, resetAt: reset);
      expect([five, seven].isBlockedBySevenDays(five), isTrue);
    });

    test('nothing is blocked while the 7-day cycle still has quota', () {
      final five = window(UsageWindowKind.fiveHours, 0, resetAt: reset);
      final seven = window(UsageWindowKind.sevenDays, 80, resetAt: reset);
      final all = [five, seven];
      expect(all.isBlockedBySevenDays(five), isFalse);
      expect(all.isBlockedBySevenDays(seven), isFalse);
    });

    test('the 7-day cycle is never blocked by the 5-hour cycle', () {
      final five = window(UsageWindowKind.fiveHours, 0, resetAt: reset);
      final seven = window(UsageWindowKind.sevenDays, 50, resetAt: reset);
      expect([five, seven].isBlockedBySevenDays(seven), isFalse);
    });

    test('a lone 5-hour window is not blocked', () {
      final five = window(UsageWindowKind.fiveHours, 100);
      expect([five].isBlockedBySevenDays(five), isFalse);
    });
  });

  group('parseServerDateTime', () {
    test('reads local time without zone and converts zoned values', () {
      expect(parseServerDateTime('2026-11-17T08:30:00'), DateTime(2026, 11, 17, 8, 30));
      expect(
        parseServerDateTime('2026-11-17T08:30:00Z'),
        DateTime.utc(2026, 11, 17, 8, 30).toLocal(),
      );
    });

    test('tolerates more than six fractional digits', () {
      final parsed = parseServerDateTime('2026-11-17T08:30:00.1234567');
      expect(parsed, isNotNull);
      expect(parsed!.millisecond, 123);
    });

    test('rejects garbage and accepts epoch milliseconds', () {
      expect(parseServerDateTime('not a date'), isNull);
      expect(parseServerDateTime(''), isNull);
      expect(parseServerDateTime(null), isNull);
      expect(
        parseServerDateTime(DateTime(2026, 1, 2).millisecondsSinceEpoch),
        DateTime(2026, 1, 2),
      );
    });
  });

  group('UserBenefitCard', () {
    test('parses the server payload', () {
      final card = UserBenefitCard.fromJson({
        'cardId': 'c1',
        'cardName': 'Pro card',
        'userId': 'u1',
        'enabled': true,
        'baseUrl': 'https://www.agent-os.net/agentos-server',
      });

      expect(card.cardId, 'c1');
      expect(card.cardName, 'Pro card');
      expect(card.enabled, isTrue);
      expect(card.baseUrl, 'https://www.agent-os.net/agentos-server');
    });

    test('the name falls back to the id and a blank base url becomes null', () {
      final card = UserBenefitCard.fromJson({
        'cardId': 'c1',
        'cardName': '  ',
        'baseUrl': ' ',
      });

      expect(card.cardName, 'c1');
      expect(card.baseUrl, isNull);
    });

    test('only an explicit true counts as enabled', () {
      expect(UserBenefitCard.fromJson({'cardId': 'c'}).enabled, isFalse);
      expect(UserBenefitCard.fromJson({'cardId': 'c', 'enabled': 'true'}).enabled, isFalse);
      expect(UserBenefitCard.fromJson({'cardId': 'c', 'enabled': true}).enabled, isTrue);
    });
  });

  group('BenefitCardApiKey', () {
    test('parses the server payload', () {
      final key = BenefitCardApiKey.fromJson({
        'id': 'k1',
        'name': '星星人的好朋友',
        'totalAmount': '200',
        'usedAmount': '8.4549636',
        'createTime': '2026-11-25T17:57:12.123456',
        'updateTime': '2026-11-25 18:07:00',
        'maskedApiKey': 'aos_mk_******SJmQZs',
      });

      expect(key.id, 'k1');
      expect(key.name, '星星人的好朋友');
      expect(key.totalFen, '200');
      expect(key.usedFen, '8.4549636');
      expect(key.maskedApiKey, 'aos_mk_******SJmQZs');
      expect(key.createdAt, DateTime(2026, 11, 25, 17, 57, 12, 123));
      expect(key.lastUsedAt, DateTime(2026, 11, 25, 18, 7));
    });

    test('missing fields fall back to neutral values', () {
      final key = BenefitCardApiKey.fromJson({'id': 'k2'});

      expect(key.name, 'k2', reason: 'the id stands in for a missing name');
      expect(key.maskedApiKey, isNull);
      expect(key.usedFen, '0');
      expect(key.totalFen, '0');
      expect(key.createdAt, isNull);
      expect(key.lastUsedAt, isNull);
      expect(key.remainingPercentage, 0, reason: 'without quota there is nothing left');
    });

    test('an empty masked key counts as none', () {
      expect(BenefitCardApiKey.fromJson({'id': 'k', 'maskedApiKey': '  '}).maskedApiKey, isNull);
    });

    BenefitCardApiKey keyWith(String used, String total) =>
        BenefitCardApiKey(id: 'k', name: 'k', usedFen: used, totalFen: total);

    test('the remaining percentage is what is left of the quota, 100 for an unused key', () {
      expect(keyWith('0', '100').remainingPercentage, 100);
      expect(keyWith('25', '100').remainingPercentage, 75);
      expect(keyWith('50', '100').remainingPercentage, 50);
      expect(keyWith('100', '100').remainingPercentage, 0);
    });

    test('a tiny spend still leaves a fraction below 100', () {
      expect(keyWith('10.836', '50000').remainingPercentage, closeTo(99.978328, 1e-9));
    });

    test('round amounts hit round percentages exactly', () {
      // 1 - 80 / 100 would be 0.19999999999999996, which falls on the wrong side of 20.
      expect(keyWith('80', '100').remainingPercentage, 20);
      expect(keyWith('50', '100').remainingPercentage, 50);
    });

    test('overspending leaves nothing, never a negative share', () {
      expect(keyWith('250', '100').remainingPercentage, 0);
    });

    test('a key without quota has nothing left, used or not', () {
      expect(keyWith('0', '0').remainingPercentage, 0);
      expect(keyWith('0.5', '0').remainingPercentage, 0);
    });

    test('amounts that are not finite numbers leave the quota full', () {
      expect(keyWith('abc', '100').remainingPercentage, 100);
      expect(keyWith('Infinity', 'Infinity').remainingPercentage, 100);
    });

    group('is untouched', () {
      BenefitCardApiKey withTimes(DateTime? created, DateTime? updated) => BenefitCardApiKey(
        id: 'k',
        name: 'k',
        usedFen: '0',
        totalFen: '100',
        createdAt: created,
        lastUsedAt: updated,
      );

      final created = DateTime(2026, 11, 25, 17, 46, 5, 120);

      test('when the update time is the creation time', () {
        expect(withTimes(created, created).isUntouched, isTrue);
        expect(withTimes(created, DateTime(2026, 11, 25, 17, 46, 5, 120)).isUntouched, isTrue);
      });

      test('when the two stamps of a new key are a moment apart', () {
        expect(withTimes(created, created.add(const Duration(milliseconds: 1))).isUntouched, isTrue);
        expect(withTimes(created, created.add(const Duration(milliseconds: 999))).isUntouched, isTrue);
      });

      test('not once the key was updated later', () {
        expect(withTimes(created, created.add(const Duration(seconds: 1))).isUntouched, isFalse);
        expect(withTimes(created, DateTime(2026, 11, 25, 18, 7)).isUntouched, isFalse);
      });

      test('when there is no update time at all', () {
        expect(withTimes(created, null).isUntouched, isTrue);
        expect(withTimes(null, null).isUntouched, isTrue);
      });

      test('not when only the creation time is missing', () {
        expect(withTimes(null, DateTime(2026, 11, 25, 18, 7)).isUntouched, isFalse);
      });

      test('for a payload whose two times are equal', () {
        final key = BenefitCardApiKey.fromJson({
          'id': 'k',
          'createTime': '2026-11-25T17:46:05.120456',
          'updateTime': '2026-11-25T17:46:05.120987',
        });
        expect(key.isUntouched, isTrue);
      });
    });
  });

  group('BenefitCardModel', () {
    test('shows vendor and name, falling back to the id', () {
      final full = BenefitCardModel.fromJson({
        'modelId': 'bc_1',
        'modelName': 'gpt-5',
        'modelProvider': 'OpenAI',
      });
      expect(full.displayName, 'OpenAI · gpt-5');

      expect(
        BenefitCardModel.fromJson({'modelId': 'bc_1', 'modelName': 'gpt-5'}).displayName,
        'gpt-5',
      );
      expect(BenefitCardModel.fromJson({'modelId': 'bc_1'}).displayName, 'bc_1');
    });
  });

  group('SavingsSummary', () {
    test('parses the three periods as decimal strings', () {
      final summary = SavingsSummary.fromJson({
        'todaySavings': '12.5',
        'weekSavings': '100',
        'monthSavings': '0.000001',
      });

      expect(summary.todayFen, '12.5');
      expect(summary.weekFen, '100');
      expect(summary.monthFen, '0.000001');
      expect(summary.isZero, isFalse);
    });

    test('missing values are zero', () {
      final summary = SavingsSummary.fromJson({});

      expect(summary.todayFen, '0');
      expect(summary.isZero, isTrue);
      expect(SavingsSummary.zero.isZero, isTrue);
    });

    test('is not zero as soon as one period has savings', () {
      expect(
        SavingsSummary.fromJson({'monthSavings': '0.01'}).isZero,
        isFalse,
      );
      expect(
        SavingsSummary.fromJson({
          'todaySavings': '0.00',
          'weekSavings': '0',
          'monthSavings': '0.0',
        }).isZero,
        isTrue,
      );
    });
  });

  group('SavingsRecord', () {
    Map<String, dynamic> payload({
      Object? amount,
      Object? quotaAmount,
      Object? originalAmount,
    }) => {
      'modelId': 'm1',
      'modelName': 'GPT Fast',
      'cardName': 'Pro card',
      'occurredAt': DateTime(2026, 11, 18, 9, 30).millisecondsSinceEpoch,
      'amount': amount,
      'quotaAmount': quotaAmount,
      'originalAmount': originalAmount,
    };

    test('the saving is the original price minus balance and quota', () {
      final record = SavingsRecord.fromJson(
        payload(amount: '0.2', quotaAmount: '0.3', originalAmount: '1'),
      );

      expect(record.balanceFen, '0.2');
      expect(record.quotaFen, '0.3');
      expect(record.paidFen, '0.5');
      expect(record.savingsFen, '0.5');
      expect(record.occurredAt, DateTime(2026, 11, 18, 9, 30));
      expect(record.displayModel, 'GPT Fast');
    });

    test('a call fully covered by the plan quota has no balance amount', () {
      final record = SavingsRecord.fromJson(
        payload(quotaAmount: '0.9', originalAmount: '1'),
      );

      expect(record.balanceFen, '0');
      expect(record.paidFen, '0.9');
      expect(record.savingsFen, '0.1');
    });

    test('without an original price the saving is unknown', () {
      final record = SavingsRecord.fromJson(payload(amount: '0.2'));

      expect(record.originalFen, isNull);
      expect(record.savingsFen, isNull);
      expect(record.paidFen, '0.2');
    });

    test('malformed amounts give no figure instead of a wrong one', () {
      final record = SavingsRecord.fromJson(
        payload(amount: 'abc', originalAmount: '1'),
      );

      expect(record.paidFen, isNull);
      expect(record.savingsFen, isNull);
    });

    test('the model label falls back to the id', () {
      final record = SavingsRecord.fromJson({'modelId': 'm1'});

      expect(record.displayModel, 'm1');
      expect(record.cardName, '');
      expect(record.occurredAt, isNull);
    });
  });
}
