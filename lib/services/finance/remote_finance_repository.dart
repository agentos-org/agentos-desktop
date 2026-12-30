import '../remote/model/base_response.dart';
import '../remote/remote_api_exception.dart';
import '../remote/remote_api_service.dart';
import 'finance_models.dart';
import 'finance_repository.dart';

/// Business code returned by the server when the account has no subscription record.
const _noSubscriptionCode = 20001;

/// Parses the `data` of `GET /api/v1/subscription-plans/current/usage`.
///
/// The current server returns a single plan object (the plan the user is on). Older servers
/// returned a list with the current plan first, followed by fallback plans; both shapes are
/// accepted so the quota section keeps working while the server is being upgraded. Entries that
/// are not objects are skipped, and any other shape yields an empty list.
List<PlanUsage> _parsePlanUsages(dynamic json) {
  if (json is Map) {
    return [PlanUsage.fromJson(Map<String, dynamic>.from(json))];
  }
  if (json is List) {
    return [
      for (final item in json)
        if (item is Map) PlanUsage.fromJson(Map<String, dynamic>.from(item)),
    ];
  }
  return const [];
}

/// Parses the objects of a JSON array; entries that are not objects are skipped and any other
/// shape yields an empty list.
List<T> _parseObjects<T>(
  dynamic json,
  T Function(Map<String, dynamic>) parse,
) {
  if (json is! List) return const [];
  return [
    for (final item in json)
      if (item is Map) parse(Map<String, dynamic>.from(item)),
  ];
}

/// Signature of [RemoteApiService.get], injectable for tests.
typedef FinanceApiGet = Future<BaseResponse<T>> Function<T>(
  String path, {
  Map<String, String>? queryParameters,
  T Function(dynamic)? fromJsonT,
});

/// Signature of [RemoteApiService.put], injectable for tests.
typedef FinanceApiPut = Future<BaseResponse<T>> Function<T>(
  String path, {
  Map<String, dynamic>? body,
  Map<String, String>? queryParameters,
  T Function(dynamic)? fromJsonT,
});

/// Signature of [RemoteApiService.post], injectable for tests.
typedef FinanceApiPost = Future<BaseResponse<T>> Function<T>(
  String path, {
  Map<String, dynamic>? body,
  Map<String, String>? queryParameters,
  T Function(dynamic)? fromJsonT,
});

/// Signature of [RemoteApiService.patch], injectable for tests.
typedef FinanceApiPatch = Future<BaseResponse<T>> Function<T>(
  String path, {
  Map<String, dynamic>? body,
  Map<String, String>? queryParameters,
  T Function(dynamic)? fromJsonT,
});

/// Signature of [RemoteApiService.delete], injectable for tests.
typedef FinanceApiDelete = Future<BaseResponse<T>> Function<T>(
  String path, {
  Map<String, String>? queryParameters,
  T Function(dynamic)? fromJsonT,
});

/// [FinanceRepository] backed by the AgentOS commercial server API.
class RemoteFinanceRepository implements FinanceRepository {
  final FinanceApiGet _apiGet;
  final FinanceApiPut _apiPut;
  final FinanceApiPost _apiPost;
  final FinanceApiPatch _apiPatch;
  final FinanceApiDelete _apiDelete;

  /// Uses the shared [RemoteApiService] unless [get] / [put] / [post] / [patch] / [delete] are
  /// provided.
  RemoteFinanceRepository({
    FinanceApiGet? get,
    FinanceApiPut? put,
    FinanceApiPost? post,
    FinanceApiPatch? patch,
    FinanceApiDelete? delete,
  })  : _apiGet = get ?? RemoteApiService.instance.get,
        _apiPut = put ?? RemoteApiService.instance.put,
        _apiPost = post ?? RemoteApiService.instance.post,
        _apiPatch = patch ?? RemoteApiService.instance.patch,
        _apiDelete = delete ?? RemoteApiService.instance.delete;

  @override
  Future<CurrentSubscription?> fetchCurrentSubscription() async {
    try {
      final data = await _request<CurrentSubscription>(
        '/api/v1/subscription-plans/current',
        (json) => CurrentSubscription.fromJson(_asObject(json)),
        optional: true,
      );
      return data;
    } on RemoteApiException catch (e) {
      if (e.code == _noSubscriptionCode) return null;
      _throwIfUnsupported(e);
      rethrow;
    }
  }

  @override
  Future<UserBalance> fetchBalance() async {
    final data = await _request<UserBalance>(
      '/api/v1/balance',
      (json) => UserBalance.fromJson(_asObject(json)),
      optional: true,
    );
    return data ??
        const UserBalance(
          balanceFen: 0,
          giftBalanceFen: 0,
          autoRenew: false,
          pendingFen: '0',
        );
  }

  @override
  Future<UsageSummary> fetchUsageSummary() async {
    final data = await _request<UsageSummary>(
      '/api/v1/users/current/usage/summary',
      (json) => UsageSummary.fromJson(_asObject(json)),
      optional: true,
    );
    return data ?? const UsageSummary(todayFen: '0', recent7DaysFen: '0');
  }

  @override
  Future<List<PlanUsage>> fetchPlanUsages() async {
    final data = await _request<List<PlanUsage>>(
      '/api/v1/subscription-plans/current/usage',
      _parsePlanUsages,
      optional: true,
    );
    return data ?? const [];
  }

  @override
  Future<PayAsYouGoPolicy> fetchPayAsYouGo() async {
    final data = await _request<PayAsYouGoPolicy>(
      '/api/v1/users/current/pay-as-you-go',
      (json) => PayAsYouGoPolicy.fromJson(_asObject(json)),
      optional: true,
    );
    return data ??
        const PayAsYouGoPolicy(
          strategy: PayAsYouGoStrategy.off,
          active: false,
          available: false,
        );
  }

  @override
  Future<void> setAutoRenew(bool enabled) async {
    final response = await _guard(
      () => _apiPut<dynamic>(
        '/api/v1/balance/auto-renew',
        queryParameters: {'autoRenew': enabled.toString()},
      ),
    );
    _ensureSuccess(response);
  }

  @override
  Future<PayAsYouGoPolicy> setPayAsYouGoStrategy(
    PayAsYouGoStrategy strategy,
  ) async {
    final response = await _guard(
      () => _apiPut<PayAsYouGoPolicy>(
        '/api/v1/users/current/pay-as-you-go',
        body: {'strategy': strategy.wireName},
        fromJsonT: (json) => PayAsYouGoPolicy.fromJson(_asObject(json)),
      ),
    );
    _ensureSuccess(response);
    final policy = response.data;
    if (policy != null) return policy;
    // Server acknowledged without a body: reload to get the effective state.
    return fetchPayAsYouGo();
  }

  @override
  Future<PagedResult<UsageRecord>> fetchUsageRecords({
    required String startDate,
    required String endDate,
    required int pageNum,
    required int pageSize,
  }) async {
    final data = await _request<PagedResult<UsageRecord>>(
      '/api/v1/users/current/usage',
      (json) => PagedResult<UsageRecord>.fromJson(
        _asObject(json),
        UsageRecord.fromJson,
        fallbackPageNum: pageNum,
        fallbackPageSize: pageSize,
      ),
      queryParameters: {
        'startDate': startDate,
        'endDate': endDate,
        'pageNum': pageNum.toString(),
        'pageSize': pageSize.toString(),
      },
      optional: true,
    );
    return data ??
        PagedResult<UsageRecord>(
          items: const [],
          pageNum: pageNum,
          pageSize: pageSize,
          total: 0,
          totalPages: 0,
        );
  }

  @override
  Future<List<UserBenefitCard>> fetchBenefitCards() async {
    final data = await _request<List<UserBenefitCard>>(
      '/api/v1/users/current/benefit-cards',
      (json) => [
        for (final card in _parseObjects(json, UserBenefitCard.fromJson))
          if (card.cardId.isNotEmpty) card,
      ],
      optional: true,
    );
    return data ?? const [];
  }

  @override
  Future<List<BenefitCardModel>> fetchBenefitCardModels(String cardId) async {
    final data = await _request<List<BenefitCardModel>>(
      '/api/v1/users/current/benefit-cards/${Uri.encodeComponent(cardId)}/models',
      (json) => [
        for (final model in _parseObjects(json, BenefitCardModel.fromJson))
          if (model.modelId.isNotEmpty) model,
      ],
      optional: true,
    );
    return data ?? const [];
  }

  /// Path of the API keys of [cardId], optionally followed by [suffix].
  String _apiKeysPath(String cardId, [String suffix = '']) =>
      '/api/v1/users/current/benefit-cards/${Uri.encodeComponent(cardId)}/api-keys$suffix';

  @override
  Future<List<BenefitCardApiKey>> fetchBenefitCardApiKeys(String cardId) async {
    final data = await _request<List<BenefitCardApiKey>>(
      _apiKeysPath(cardId),
      (json) => [
        for (final key in _parseObjects(json, BenefitCardApiKey.fromJson))
          if (key.id.isNotEmpty) key,
      ],
      optional: true,
    );
    return data ?? const [];
  }

  @override
  Future<String> createBenefitCardApiKey(
    String cardId, {
    required String name,
    required int totalFen,
  }) async {
    final response = await _apiPost<String>(
      _apiKeysPath(cardId),
      body: {'name': name, 'totalAmount': totalFen},
      fromJsonT: (json) => json.toString(),
    );
    _ensureApplied(response);
    final apiKey = response.data?.trim() ?? '';
    if (apiKey.isEmpty) {
      throw const RemoteApiException(message: 'Empty response');
    }
    return apiKey;
  }

  @override
  Future<void> renameBenefitCardApiKey(
    String cardId,
    String keyId,
    String name,
  ) async {
    final response = await _apiPatch<dynamic>(
      _apiKeysPath(cardId, '/${Uri.encodeComponent(keyId)}/name'),
      body: {'name': name},
    );
    _ensureApplied(response);
  }

  @override
  Future<void> adjustBenefitCardApiKeyQuota(
    String cardId,
    String keyId, {
    required int adjustFen,
  }) async {
    final response = await _apiPatch<dynamic>(
      _apiKeysPath(cardId, '/${Uri.encodeComponent(keyId)}/quota'),
      body: {'adjustAmount': adjustFen},
    );
    _ensureApplied(response);
  }

  @override
  Future<void> deleteBenefitCardApiKey(String cardId, String keyId) async {
    final response = await _apiDelete<dynamic>(
      _apiKeysPath(cardId, '/${Uri.encodeComponent(keyId)}'),
    );
    _ensureApplied(response);
  }

  @override
  Future<SavingsSummary> fetchSavingsSummary() async {
    final data = await _request<SavingsSummary>(
      '/api/v1/users/current/usage/savings/summary',
      (json) => SavingsSummary.fromJson(_asObject(json)),
      optional: true,
    );
    return data ?? SavingsSummary.zero;
  }

  @override
  Future<PagedResult<SavingsRecord>> fetchSavingsRecords({
    required String startDate,
    required String endDate,
    required int pageNum,
    required int pageSize,
  }) async {
    final data = await _request<PagedResult<SavingsRecord>>(
      '/api/v1/users/current/usage/savings',
      (json) => PagedResult<SavingsRecord>.fromJson(
        _asObject(json),
        SavingsRecord.fromJson,
        fallbackPageNum: pageNum,
        fallbackPageSize: pageSize,
      ),
      queryParameters: {
        'startDate': startDate,
        'endDate': endDate,
        'pageNum': pageNum.toString(),
        'pageSize': pageSize.toString(),
      },
      optional: true,
    );
    return data ??
        PagedResult<SavingsRecord>(
          items: const [],
          pageNum: pageNum,
          pageSize: pageSize,
          total: 0,
          totalPages: 0,
        );
  }

  /// GET helper (see [_apiGet]): unwraps the `R` envelope and maps business failures to [RemoteApiException].
  ///
  /// With [optional] a successful response without `data` yields null instead of an error.
  Future<T?> _request<T>(
    String path,
    T Function(dynamic json) parse, {
    Map<String, String>? queryParameters,
    bool optional = false,
  }) async {
    final response = await _guard(
      () => _apiGet<T>(
        path,
        queryParameters: queryParameters,
        fromJsonT: parse,
      ),
    );
    _ensureSuccess(response);
    final data = response.data;
    if (data == null && !optional) {
      throw const RemoteApiException(message: 'Empty response');
    }
    return data;
  }

  /// Converts HTTP 404 into [FinanceUnsupportedException].
  Future<BaseResponse<T>> _guard<T>(
    Future<BaseResponse<T>> Function() request,
  ) async {
    try {
      return await request();
    } on RemoteApiException catch (e) {
      _throwIfUnsupported(e);
      rethrow;
    }
  }

  void _throwIfUnsupported(RemoteApiException e) {
    if (e.isNotFound) throw const FinanceUnsupportedException();
  }

  /// Business errors arrive as HTTP 200 with a non-success `code`.
  void _ensureSuccess(BaseResponse<dynamic> response) {
    if (response.isSuccess) return;
    if (response.code == 404) throw const FinanceUnsupportedException();
    throw RemoteApiException(
      httpStatus: 200,
      code: response.code,
      message: response.message.isNotEmpty ? response.message : 'Request failed',
    );
  }

  /// Like [_ensureSuccess] for changes the user asked for: a refusal always carries the server's
  /// message, even a 404 ("the key does not exist"), which must not read as "billing is not
  /// supported by this server".
  void _ensureApplied(BaseResponse<dynamic> response) {
    if (response.isSuccess) return;
    throw RemoteApiException(
      httpStatus: 200,
      code: response.code,
      message: response.message.isNotEmpty ? response.message : 'Request failed',
    );
  }

  Map<String, dynamic> _asObject(dynamic json) {
    if (json is Map<String, dynamic>) return json;
    if (json is Map) return Map<String, dynamic>.from(json);
    throw const FormatException('Expected a JSON object');
  }
}
