import 'package:agentos_desktop/services/finance/finance_models.dart';
import 'package:agentos_desktop/services/finance/finance_repository.dart';
import 'package:agentos_desktop/services/finance/remote_finance_repository.dart';
import 'package:agentos_desktop/services/remote/model/base_response.dart';
import 'package:agentos_desktop/services/remote/remote_api_exception.dart';
import 'package:flutter_test/flutter_test.dart';

/// Simulates the transport: returns canned `R` envelopes (parsed exactly like the real service)
/// or throws the prepared error, and records every request.
class _FakeApi {
  final Map<String, Object> responses = {};
  final List<({String method, String path, Map<String, String>? query, Map<String, dynamic>? body})>
      calls = [];

  Future<BaseResponse<T>> _handle<T>(
    String method,
    String path,
    Map<String, String>? query,
    Map<String, dynamic>? body,
    T Function(dynamic)? fromJsonT,
  ) async {
    calls.add((method: method, path: path, query: query, body: body));
    final response = responses['$method $path'];
    if (response == null) throw StateError('unexpected request: $method $path');
    if (response is Exception) throw response;
    return BaseResponse<T>.fromJson(response as Map<String, dynamic>, fromJsonT);
  }

  Future<BaseResponse<T>> get<T>(
    String path, {
    Map<String, String>? queryParameters,
    T Function(dynamic)? fromJsonT,
  }) =>
      _handle('GET', path, queryParameters, null, fromJsonT);

  Future<BaseResponse<T>> put<T>(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    T Function(dynamic)? fromJsonT,
  }) =>
      _handle('PUT', path, queryParameters, body, fromJsonT);

  Future<BaseResponse<T>> post<T>(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    T Function(dynamic)? fromJsonT,
  }) => _handle('POST', path, queryParameters, body, fromJsonT);

  Future<BaseResponse<T>> patch<T>(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    T Function(dynamic)? fromJsonT,
  }) => _handle('PATCH', path, queryParameters, body, fromJsonT);

  Future<BaseResponse<T>> delete<T>(
    String path, {
    Map<String, String>? queryParameters,
    T Function(dynamic)? fromJsonT,
  }) => _handle('DELETE', path, queryParameters, null, fromJsonT);
}

Map<String, dynamic> _ok(Object? data) => {'code': 200, 'msg': 'ok', 'data': data};

void main() {
  late _FakeApi api;
  late RemoteFinanceRepository repository;

  setUp(() {
    api = _FakeApi();
    repository = RemoteFinanceRepository(
      get: api.get,
      put: api.put,
      post: api.post,
      patch: api.patch,
      delete: api.delete,
    );
  });

  group('fetchCurrentSubscription', () {
    test('parses the current plan', () async {
      api.responses['GET /api/v1/subscription-plans/current'] = _ok({
        'id': 'p1',
        'nameZh': '专业版',
        'planType': 'PAID',
        'billingCycle': 'MONTHLY',
        'priceAmount': 1000,
        'isPublic': true,
      });

      final plan = await repository.fetchCurrentSubscription();

      expect(plan!.isPaid, isTrue);
      expect(plan.priceFen, 1000);
    });

    test('business code 20001 means no subscription', () async {
      api.responses['GET /api/v1/subscription-plans/current'] = {
        'code': 20001,
        'msg': 'no subscription',
      };

      expect(await repository.fetchCurrentSubscription(), isNull);
    });

    test('a success without data also means no subscription', () async {
      api.responses['GET /api/v1/subscription-plans/current'] = _ok(null);

      expect(await repository.fetchCurrentSubscription(), isNull);
    });

    test('HTTP 404 means the server has no billing support', () async {
      api.responses['GET /api/v1/subscription-plans/current'] =
          const RemoteApiException(httpStatus: 404, code: 404, message: 'Not Found');

      expect(
        repository.fetchCurrentSubscription(),
        throwsA(isA<FinanceUnsupportedException>()),
      );
    });

    test('other business errors are reported with their message', () async {
      api.responses['GET /api/v1/subscription-plans/current'] = {
        'code': 500,
        'msg': 'internal error',
      };

      await expectLater(
        repository.fetchCurrentSubscription(),
        throwsA(
          isA<RemoteApiException>()
              .having((e) => e.code, 'code', 500)
              .having((e) => e.message, 'message', 'internal error'),
        ),
      );
    });
  });

  group('read endpoints', () {
    test('balance', () async {
      api.responses['GET /api/v1/balance'] = _ok({
        'balance': 1310,
        'giftBalance': 485,
        'autoRenew': true,
        'pendingAmount': '0.5',
      });

      final balance = await repository.fetchBalance();

      expect(balance.balanceFen, 1310);
      expect(balance.autoRenew, isTrue);
      expect(balance.pendingFen, '0.5');
    });

    test('balance without data is zero', () async {
      api.responses['GET /api/v1/balance'] = _ok(null);

      final balance = await repository.fetchBalance();

      expect(balance.balanceFen, 0);
      expect(balance.pendingFen, '0');
    });

    test('usage summary', () async {
      api.responses['GET /api/v1/users/current/usage/summary'] = _ok({
        'todayAmount': '0.51',
        'recent7DaysAmount': '5.5',
      });

      final summary = await repository.fetchUsageSummary();

      expect(summary.todayFen, '0.51');
      expect(summary.recent7DaysFen, '5.5');
    });

    test('plan usage is a single object on the current server', () async {
      api.responses['GET /api/v1/subscription-plans/current/usage'] = _ok({
        'planId': 'pro',
        'nameZh': '专业版',
        'nameEn': 'Pro',
        'usage': {
          '5h': {'remainingPercentage': 22.78, 'resetAt': '2026-11-17T16:34:00'},
          '7d': {'remainingPercentage': 90},
        },
      });

      final usages = await repository.fetchPlanUsages();

      expect(usages, hasLength(1));
      expect(usages.single.planId, 'pro');
      expect(usages.single.nameZh, '专业版');
      expect(usages.single.windows.map((w) => w.kind), [
        UsageWindowKind.fiveHours,
        UsageWindowKind.sevenDays,
      ]);
      expect(usages.single.windows.first.remainingPercentage, 22.78);
    });

    test('plan usage without data is an empty list', () async {
      api.responses['GET /api/v1/subscription-plans/current/usage'] = _ok(null);

      final usages = await repository.fetchPlanUsages();

      expect(usages, isEmpty);
    });

    test('plan usages keep the server order and skip junk entries', () async {
      api.responses['GET /api/v1/subscription-plans/current/usage'] = _ok([
        {
          'planId': 'pro',
          'nameZh': '专业版',
          'usage': {
            '5h': {'remainingPercentage': 22.78, 'resetAt': '2026-11-17T16:34:00'},
          },
        },
        'junk',
        {
          'planId': 'free',
          'usage': {
            '7d': {'remainingPercentage': 90},
          },
        },
      ]);

      final usages = await repository.fetchPlanUsages();

      expect(usages.map((e) => e.planId), ['pro', 'free']);
      expect(usages.first.windows.single.remainingPercentage, 22.78);
    });

    test('pay as you go policy', () async {
      api.responses['GET /api/v1/users/current/pay-as-you-go'] = _ok({
        'strategy': 'TEMPORARY',
        'active': false,
        'available': true,
      });

      final policy = await repository.fetchPayAsYouGo();

      expect(policy.strategy, PayAsYouGoStrategy.temporary);
      expect(policy.available, isTrue);
    });

    test('usage records send the range and paging as query parameters', () async {
      api.responses['GET /api/v1/users/current/usage'] = _ok({
        'pageNum': 2,
        'pageSize': 8,
        'totalSize': 11,
        'totalPages': 2,
        'contentData': [
          {'modelId': 'm', 'modelName': 'Model', 'occurredAt': 1763346600000, 'amount': '0.1'},
        ],
      });

      final page = await repository.fetchUsageRecords(
        startDate: '2026-11-11',
        endDate: '2026-11-17',
        pageNum: 2,
        pageSize: 8,
      );

      expect(api.calls.single.query, {
        'startDate': '2026-11-11',
        'endDate': '2026-11-17',
        'pageNum': '2',
        'pageSize': '8',
      });
      expect(page.totalPages, 2);
      expect(page.items.single.displayModel, 'Model');
    });

    test('usage records without data are an empty page', () async {
      api.responses['GET /api/v1/users/current/usage'] = _ok(null);

      final page = await repository.fetchUsageRecords(
        startDate: 'a',
        endDate: 'b',
        pageNum: 1,
        pageSize: 8,
      );

      expect(page.items, isEmpty);
      expect(page.totalPages, 0);
    });

    test('a 404 on any read endpoint is reported as unsupported', () async {
      api.responses['GET /api/v1/balance'] =
          const RemoteApiException(httpStatus: 404, message: 'Not Found');

      expect(repository.fetchBalance(), throwsA(isA<FinanceUnsupportedException>()));
    });

    test('a 404 inside the envelope is reported as unsupported', () async {
      api.responses['GET /api/v1/balance'] = {'code': 404, 'msg': 'Not Found'};

      expect(repository.fetchBalance(), throwsA(isA<FinanceUnsupportedException>()));
    });
  });

  group('write endpoints', () {
    test('auto renew is sent as a query parameter', () async {
      api.responses['PUT /api/v1/balance/auto-renew'] = _ok(null);

      await repository.setAutoRenew(true);

      expect(api.calls.single.query, {'autoRenew': 'true'});
      expect(api.calls.single.body, isNull);
    });

    test('auto renew business errors surface the server message', () async {
      api.responses['PUT /api/v1/balance/auto-renew'] = {
        'code': 20030,
        'msg': 'assigned plans cannot auto-renew',
      };

      await expectLater(
        repository.setAutoRenew(true),
        throwsA(
          isA<RemoteApiException>()
              .having((e) => e.message, 'message', 'assigned plans cannot auto-renew'),
        ),
      );
    });

    test('the strategy is sent in the body and the new policy returned', () async {
      api.responses['PUT /api/v1/users/current/pay-as-you-go'] = _ok({
        'strategy': 'PERSISTENT',
        'active': true,
        'available': true,
      });

      final policy =
          await repository.setPayAsYouGoStrategy(PayAsYouGoStrategy.persistent);

      expect(api.calls.single.body, {'strategy': 'PERSISTENT'});
      expect(policy.strategy, PayAsYouGoStrategy.persistent);
      expect(policy.active, isTrue);
    });

    test('without a body in the answer the policy is reloaded', () async {
      api.responses['PUT /api/v1/users/current/pay-as-you-go'] = _ok(null);
      api.responses['GET /api/v1/users/current/pay-as-you-go'] = _ok({
        'strategy': 'OFF',
        'available': true,
      });

      final policy = await repository.setPayAsYouGoStrategy(PayAsYouGoStrategy.off);

      expect(api.calls.map((c) => c.method), ['PUT', 'GET']);
      expect(policy.strategy, PayAsYouGoStrategy.off);
    });

    test('a refused strategy change throws', () async {
      api.responses['PUT /api/v1/users/current/pay-as-you-go'] = {
        'code': 20040,
        'msg': 'no pay-as-you-go model',
      };

      await expectLater(
        repository.setPayAsYouGoStrategy(PayAsYouGoStrategy.priority),
        throwsA(isA<RemoteApiException>().having((e) => e.code, 'code', 20040)),
      );
    });
  });

  group('benefit cards', () {
    test('lists the cards and skips junk and entries without an id', () async {
      api.responses['GET /api/v1/users/current/benefit-cards'] = _ok([
        {
          'cardId': 'c1',
          'cardName': 'Pro card',
          'enabled': true,
          'baseUrl': 'https://www.agent-os.net/agentos-server',
        },
        'junk',
        {'cardName': 'no id', 'enabled': true},
        {'cardId': 'c2', 'enabled': false},
      ]);

      final cards = await repository.fetchBenefitCards();

      expect(cards.map((c) => c.cardId), ['c1', 'c2']);
      expect(cards.first.cardName, 'Pro card');
      expect(cards.first.enabled, isTrue);
      expect(cards.first.baseUrl, 'https://www.agent-os.net/agentos-server');
      expect(cards.last.cardName, 'c2', reason: 'falls back to the id');
      expect(cards.last.enabled, isFalse);
    });

    test('a success without data is an empty list', () async {
      api.responses['GET /api/v1/users/current/benefit-cards'] = _ok(null);

      expect(await repository.fetchBenefitCards(), isEmpty);
    });

    test('a 404 means the server has no benefit cards', () async {
      api.responses['GET /api/v1/users/current/benefit-cards'] =
          const RemoteApiException(httpStatus: 404, message: 'Not Found');

      expect(
        repository.fetchBenefitCards(),
        throwsA(isA<FinanceUnsupportedException>()),
      );
    });

    test('models are read from the card and the id is url-encoded', () async {
      api.responses['GET /api/v1/users/current/benefit-cards/a%2Fb%20c/models'] =
          _ok([
        {'modelId': 'bc_1', 'modelName': 'gpt-5', 'modelProvider': 'OpenAI'},
        {'modelName': 'no binding id'},
        'junk',
      ]);

      final models = await repository.fetchBenefitCardModels('a/b c');

      expect(models, hasLength(1));
      expect(models.single.displayName, 'OpenAI · gpt-5');
    });

    test('a card that is not enabled surfaces the server message', () async {
      api.responses['GET /api/v1/users/current/benefit-cards/c1/models'] = {
        'code': 20203,
        'msg': 'benefit card not enabled',
      };

      await expectLater(
        repository.fetchBenefitCardModels('c1'),
        throwsA(
          isA<RemoteApiException>()
              .having((e) => e.code, 'code', 20203)
              .having((e) => e.message, 'message', 'benefit card not enabled'),
        ),
      );
    });

    group('API keys', () {
      const keysPath = '/api/v1/users/current/benefit-cards/c1/api-keys';

      test('are listed from the card with their quota and masked key', () async {
        api.responses['GET $keysPath'] = _ok([
          {
            'id': 'k1',
            'name': 'Default key',
            'totalAmount': '50000',
            'usedAmount': '10.836',
            'createTime': '2026-11-25T17:46:00',
            'updateTime': '2026-11-25T18:07:00',
            'maskedApiKey': 'aos_mk_******0rtB-Q',
          },
          {'name': 'no id'},
          'junk',
        ]);

        final keys = await repository.fetchBenefitCardApiKeys('c1');

        expect(keys, hasLength(1));
        expect(keys.single.name, 'Default key');
        expect(keys.single.usedFen, '10.836');
        expect(keys.single.totalFen, '50000');
        expect(keys.single.maskedApiKey, 'aos_mk_******0rtB-Q');
        expect(api.calls.single.method, 'GET');
      });

      test('the card id is url-encoded', () async {
        api.responses['GET /api/v1/users/current/benefit-cards/a%2Fb%20c/api-keys'] = _ok(
          <Object>[],
        );

        expect(await repository.fetchBenefitCardApiKeys('a/b c'), isEmpty);
      });

      test('a response without data is an empty list', () async {
        api.responses['GET $keysPath'] = _ok(null);

        expect(await repository.fetchBenefitCardApiKeys('c1'), isEmpty);
      });

      test('a 404 on the list means the server has no API key endpoints', () async {
        api.responses['GET $keysPath'] = const RemoteApiException(
          httpStatus: 404,
          message: 'Not Found',
        );

        expect(
          repository.fetchBenefitCardApiKeys('c1'),
          throwsA(isA<FinanceUnsupportedException>()),
        );
      });

      test('creating posts the name and the quota in fen and returns the trimmed key', () async {
        api.responses['POST $keysPath'] = _ok('  aos_mk_full-key  ');

        final key = await repository.createBenefitCardApiKey('c1', name: 'CI key', totalFen: 10800);

        expect(key, 'aos_mk_full-key');
        expect(api.calls.single.method, 'POST');
        expect(api.calls.single.body, {'name': 'CI key', 'totalAmount': 10800});
      });

      test('a create that returns no key is an error', () async {
        api.responses['POST $keysPath'] = _ok(null);

        await expectLater(
          repository.createBenefitCardApiKey('c1', name: 'k', totalFen: 0),
          throwsA(isA<RemoteApiException>()),
        );
      });

      test('a refused create throws with the server message', () async {
        api.responses['POST $keysPath'] = {'code': 400, 'msg': 'user has not bound the card'};

        await expectLater(
          repository.createBenefitCardApiKey('c1', name: 'k', totalFen: 0),
          throwsA(
            isA<RemoteApiException>().having(
              (e) => e.message,
              'message',
              'user has not bound the card',
            ),
          ),
        );
      });

      test('renaming patches the name of the key', () async {
        api.responses['PATCH $keysPath/k%2F1/name'] = _ok(null);

        await repository.renameBenefitCardApiKey('c1', 'k/1', 'New name');

        expect(api.calls.single.method, 'PATCH');
        expect(api.calls.single.path, '$keysPath/k%2F1/name');
        expect(api.calls.single.body, {'name': 'New name'});
      });

      test('adjusting patches the quota change in fen, negative values included', () async {
        api.responses['PATCH $keysPath/k1/quota'] = _ok(null);

        await repository.adjustBenefitCardApiKeyQuota('c1', 'k1', adjustFen: -250);

        expect(api.calls.single.method, 'PATCH');
        expect(api.calls.single.body, {'adjustAmount': -250});
      });

      test('deleting sends a DELETE for the key', () async {
        api.responses['DELETE $keysPath/k1'] = _ok(null);

        await repository.deleteBenefitCardApiKey('c1', 'k1');

        expect(api.calls.single.method, 'DELETE');
        expect(api.calls.single.body, isNull);
      });

      test('a change refused with a 404 reports the server message, not "unsupported"', () async {
        api.responses['DELETE $keysPath/k1'] = const RemoteApiException(
          httpStatus: 404,
          code: 404,
          message: 'API key does not exist',
        );
        api.responses['PATCH $keysPath/k1/name'] = {'code': 404, 'msg': 'API key does not exist'};

        await expectLater(
          repository.deleteBenefitCardApiKey('c1', 'k1'),
          throwsA(
            isA<RemoteApiException>().having((e) => e.message, 'message', 'API key does not exist'),
          ),
        );
        await expectLater(
          repository.renameBenefitCardApiKey('c1', 'k1', 'x'),
          throwsA(
            isA<RemoteApiException>().having((e) => e.message, 'message', 'API key does not exist'),
          ),
        );
      });
    });
  });

  group('savings', () {
    test('summary', () async {
      api.responses['GET /api/v1/users/current/usage/savings/summary'] = _ok({
        'todaySavings': '1.5',
        'weekSavings': '20',
        'monthSavings': '300.25',
      });

      final summary = await repository.fetchSavingsSummary();

      expect(summary.todayFen, '1.5');
      expect(summary.weekFen, '20');
      expect(summary.monthFen, '300.25');
    });

    test('summary without data is zero', () async {
      api.responses['GET /api/v1/users/current/usage/savings/summary'] = _ok(null);

      expect((await repository.fetchSavingsSummary()).isZero, isTrue);
    });

    test('records send the range and paging as query parameters', () async {
      api.responses['GET /api/v1/users/current/usage/savings'] = _ok({
        'pageNum': 1,
        'pageSize': 8,
        'totalSize': 9,
        'totalPages': 2,
        'contentData': [
          {
            'modelId': 'm',
            'modelName': 'Model',
            'cardName': 'Pro card',
            'occurredAt': 1763346600000,
            'amount': '0.2',
            'quotaAmount': '0.3',
            'originalAmount': '1',
          },
        ],
      });

      final page = await repository.fetchSavingsRecords(
        startDate: '2026-11-16',
        endDate: '2026-11-19',
        pageNum: 1,
        pageSize: 8,
      );

      expect(api.calls.single.query, {
        'startDate': '2026-11-16',
        'endDate': '2026-11-19',
        'pageNum': '1',
        'pageSize': '8',
      });
      expect(page.totalPages, 2);
      expect(page.items.single.savingsFen, '0.5');
    });

    test('records without data are an empty page', () async {
      api.responses['GET /api/v1/users/current/usage/savings'] = _ok(null);

      final page = await repository.fetchSavingsRecords(
        startDate: 'a',
        endDate: 'b',
        pageNum: 1,
        pageSize: 8,
      );

      expect(page.items, isEmpty);
      expect(page.totalPages, 0);
    });

    test('a refused range surfaces the server message', () async {
      api.responses['GET /api/v1/users/current/usage/savings'] = {
        'code': 400,
        'msg': 'start date after end date',
      };

      await expectLater(
        repository.fetchSavingsRecords(
          startDate: '2026-11-19',
          endDate: '2026-11-18',
          pageNum: 1,
          pageSize: 8,
        ),
        throwsA(
          isA<RemoteApiException>()
              .having((e) => e.message, 'message', 'start date after end date'),
        ),
      );
    });
  });
}
