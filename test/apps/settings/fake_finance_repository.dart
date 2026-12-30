import 'dart:async';

import 'package:agentos_desktop/services/finance/finance_models.dart';
import 'package:agentos_desktop/services/finance/finance_repository.dart';

/// Configurable in-memory [FinanceRepository] for controller and widget tests.
///
/// Every endpoint can be given a custom behaviour; by default each returns the preset data.
class FakeFinanceRepository implements FinanceRepository {
  CurrentSubscription? subscription = const CurrentSubscription(
    planId: 'pro',
    nameZh: '专业版',
    nameEn: 'Pro Monthly',
    planType: SubscriptionPlanType.paid,
    billingCycle: BillingCycle.monthly,
    priceFen: 1000,
  );

  UserBalance balance = const UserBalance(
    balanceFen: 1310,
    giftBalanceFen: 485,
    autoRenew: false,
    pendingFen: '0.84387225',
  );

  UsageSummary summary = const UsageSummary(
    todayFen: '0.514772',
    recent7DaysFen: '507.8502348',
  );

  List<PlanUsage> planUsages = const [
    PlanUsage(
      planId: 'pro',
      nameZh: '专业版',
      nameEn: 'Pro Monthly',
      windows: [
        UsageWindow(
          kind: UsageWindowKind.fiveHours,
          remainingPercentage: 22.78,
          resetAt: null,
        ),
        UsageWindow(
          kind: UsageWindowKind.sevenDays,
          remainingPercentage: 0,
          resetAt: null,
        ),
      ],
    ),
  ];

  PayAsYouGoPolicy payAsYouGo = const PayAsYouGoPolicy(
    strategy: PayAsYouGoStrategy.off,
    active: false,
    available: true,
  );

  /// Page returned by [fetchUsageRecords].
  PagedResult<UsageRecord> records = const PagedResult(
    items: [],
    pageNum: 1,
    pageSize: 8,
    total: 0,
    totalPages: 0,
  );

  /// Benefit cards of the user. Empty by default, which keeps the benefit card section hidden.
  List<UserBenefitCard> benefitCards = const [];

  /// Models per card id for [fetchBenefitCardModels]; a card without an entry has no models.
  Map<String, List<BenefitCardModel>> benefitCardModels = {};

  /// Savings overview. Zero by default, which keeps the benefit card section hidden.
  SavingsSummary savingsSummary = SavingsSummary.zero;

  /// Page returned by [fetchSavingsRecords].
  PagedResult<SavingsRecord> savingsRecords = const PagedResult(
    items: [],
    pageNum: 1,
    pageSize: 8,
    total: 0,
    totalPages: 0,
  );

  /// API keys per card id for [fetchBenefitCardApiKeys], newest first. A card without an entry
  /// has no keys. Creating, renaming, re-quota-ing and deleting a key change this map, so the
  /// reload that follows a change shows it.
  Map<String, List<BenefitCardApiKey>> benefitCardApiKeys = {};

  /// Full key returned by [createBenefitCardApiKey].
  String newApiKey = 'aos_mk_full-new-key';

  /// When set, the matching call throws this error.
  Object? subscriptionError;
  Object? balanceError;
  Object? summaryError;
  Object? planUsagesError;
  Object? payAsYouGoError;
  Object? setAutoRenewError;
  Object? setPayAsYouGoError;
  Object? recordsError;
  Object? benefitCardsError;
  Object? benefitCardModelsError;
  Object? apiKeysError;
  Object? createApiKeyError;
  Object? renameApiKeyError;
  Object? adjustApiKeyQuotaError;
  Object? deleteApiKeyError;
  Object? savingsSummaryError;
  Object? savingsRecordsError;

  /// Optional gate to hold the benefit card model response (to test overlapping loads).
  Future<void> Function()? benefitCardModelsGate;

  /// Optional gate to hold the API key list response (to test overlapping loads).
  Future<void> Function()? apiKeysGate;

  /// Optional gate to hold the API key creation response (to test the busy dialog).
  Future<void> Function()? createApiKeyGate;

  /// Optional gate to hold the benefit card list response (to test overlapping loads).
  Future<void> Function()? benefitCardsGate;

  /// Optional gate to hold the balance response (to test overlapping loads).
  Future<void> Function()? balanceGate;

  int subscriptionCalls = 0;
  int balanceCalls = 0;
  int benefitCardsCalls = 0;
  int savingsSummaryCalls = 0;
  final List<bool> autoRenewRequests = [];
  final List<PayAsYouGoStrategy> payAsYouGoRequests = [];
  final List<({String start, String end, int page, int size})> recordRequests =
      [];
  final List<({String start, String end, int page, int size})>
      savingsRecordRequests = [];
  final List<String> benefitCardModelRequests = [];
  final List<String> apiKeyRequests = [];
  final List<({String cardId, String name, int totalFen})> createdApiKeys = [];
  final List<({String cardId, String keyId, String name})> renamedApiKeys = [];
  final List<({String cardId, String keyId, int adjustFen})> quotaAdjustments = [];
  final List<({String cardId, String keyId})> deletedApiKeys = [];

  @override
  Future<CurrentSubscription?> fetchCurrentSubscription() async {
    subscriptionCalls++;
    if (subscriptionError != null) throw subscriptionError!;
    return subscription;
  }

  @override
  Future<UserBalance> fetchBalance() async {
    balanceCalls++;
    // Snapshot before waiting so a held-back response carries the data of its own request time.
    final snapshot = balance;
    final gate = balanceGate;
    if (gate != null) await gate();
    if (balanceError != null) throw balanceError!;
    return snapshot;
  }

  @override
  Future<UsageSummary> fetchUsageSummary() async {
    if (summaryError != null) throw summaryError!;
    return summary;
  }

  @override
  Future<List<PlanUsage>> fetchPlanUsages() async {
    if (planUsagesError != null) throw planUsagesError!;
    return planUsages;
  }

  @override
  Future<PayAsYouGoPolicy> fetchPayAsYouGo() async {
    if (payAsYouGoError != null) throw payAsYouGoError!;
    return payAsYouGo;
  }

  @override
  Future<void> setAutoRenew(bool enabled) async {
    autoRenewRequests.add(enabled);
    if (setAutoRenewError != null) throw setAutoRenewError!;
    balance = balance.copyWith(autoRenew: enabled);
  }

  @override
  Future<PayAsYouGoPolicy> setPayAsYouGoStrategy(
    PayAsYouGoStrategy strategy,
  ) async {
    payAsYouGoRequests.add(strategy);
    if (setPayAsYouGoError != null) throw setPayAsYouGoError!;
    payAsYouGo = payAsYouGo.copyWith(strategy: strategy);
    return payAsYouGo;
  }

  @override
  Future<PagedResult<UsageRecord>> fetchUsageRecords({
    required String startDate,
    required String endDate,
    required int pageNum,
    required int pageSize,
  }) async {
    recordRequests.add(
      (start: startDate, end: endDate, page: pageNum, size: pageSize),
    );
    if (recordsError != null) throw recordsError!;
    return records;
  }

  @override
  Future<List<UserBenefitCard>> fetchBenefitCards() async {
    benefitCardsCalls++;
    // Snapshot before waiting so a held-back response carries the data of its own request time.
    final snapshot = benefitCards;
    final gate = benefitCardsGate;
    if (gate != null) await gate();
    if (benefitCardsError != null) throw benefitCardsError!;
    return snapshot;
  }

  @override
  Future<List<BenefitCardModel>> fetchBenefitCardModels(String cardId) async {
    benefitCardModelRequests.add(cardId);
    final snapshot = benefitCardModels[cardId] ?? const <BenefitCardModel>[];
    final gate = benefitCardModelsGate;
    if (gate != null) await gate();
    if (benefitCardModelsError != null) throw benefitCardModelsError!;
    return snapshot;
  }

  @override
  Future<List<BenefitCardApiKey>> fetchBenefitCardApiKeys(String cardId) async {
    apiKeyRequests.add(cardId);
    // Snapshot before waiting so a held-back response carries the data of its own request time.
    final snapshot = List<BenefitCardApiKey>.of(
      benefitCardApiKeys[cardId] ?? const <BenefitCardApiKey>[],
    );
    final gate = apiKeysGate;
    if (gate != null) await gate();
    if (apiKeysError != null) throw apiKeysError!;
    return snapshot;
  }

  @override
  Future<String> createBenefitCardApiKey(
    String cardId, {
    required String name,
    required int totalFen,
  }) async {
    createdApiKeys.add((cardId: cardId, name: name, totalFen: totalFen));
    final gate = createApiKeyGate;
    if (gate != null) await gate();
    if (createApiKeyError != null) throw createApiKeyError!;
    benefitCardApiKeys[cardId] = [
      BenefitCardApiKey(
        id: 'k_new_${createdApiKeys.length}',
        name: name,
        maskedApiKey: 'aos_mk_******${newApiKey.substring(newApiKey.length - 6)}',
        usedFen: '0',
        totalFen: '$totalFen',
        createdAt: DateTime(2026, 11, 27, 9, 30),
        lastUsedAt: DateTime(2026, 11, 27, 9, 30),
      ),
      ...?benefitCardApiKeys[cardId],
    ];
    return newApiKey;
  }

  @override
  Future<void> renameBenefitCardApiKey(String cardId, String keyId, String name) async {
    renamedApiKeys.add((cardId: cardId, keyId: keyId, name: name));
    if (renameApiKeyError != null) throw renameApiKeyError!;
    _updateKey(
      cardId,
      keyId,
      (key) => BenefitCardApiKey(
        id: key.id,
        name: name,
        maskedApiKey: key.maskedApiKey,
        usedFen: key.usedFen,
        totalFen: key.totalFen,
        createdAt: key.createdAt,
        lastUsedAt: key.lastUsedAt,
      ),
    );
  }

  @override
  Future<void> adjustBenefitCardApiKeyQuota(
    String cardId,
    String keyId, {
    required int adjustFen,
  }) async {
    quotaAdjustments.add((cardId: cardId, keyId: keyId, adjustFen: adjustFen));
    if (adjustApiKeyQuotaError != null) throw adjustApiKeyQuotaError!;
    _updateKey(
      cardId,
      keyId,
      (key) => BenefitCardApiKey(
        id: key.id,
        name: key.name,
        maskedApiKey: key.maskedApiKey,
        usedFen: key.usedFen,
        totalFen: '${BigInt.parse(key.totalFen) + BigInt.from(adjustFen)}',
        createdAt: key.createdAt,
        lastUsedAt: key.lastUsedAt,
      ),
    );
  }

  @override
  Future<void> deleteBenefitCardApiKey(String cardId, String keyId) async {
    deletedApiKeys.add((cardId: cardId, keyId: keyId));
    if (deleteApiKeyError != null) throw deleteApiKeyError!;
    benefitCardApiKeys[cardId] = [
      for (final key in benefitCardApiKeys[cardId] ?? const <BenefitCardApiKey>[])
        if (key.id != keyId) key,
    ];
  }

  void _updateKey(
    String cardId,
    String keyId,
    BenefitCardApiKey Function(BenefitCardApiKey key) change,
  ) {
    benefitCardApiKeys[cardId] = [
      for (final key in benefitCardApiKeys[cardId] ?? const <BenefitCardApiKey>[])
        key.id == keyId ? change(key) : key,
    ];
  }

  @override
  Future<SavingsSummary> fetchSavingsSummary() async {
    savingsSummaryCalls++;
    if (savingsSummaryError != null) throw savingsSummaryError!;
    return savingsSummary;
  }

  @override
  Future<PagedResult<SavingsRecord>> fetchSavingsRecords({
    required String startDate,
    required String endDate,
    required int pageNum,
    required int pageSize,
  }) async {
    savingsRecordRequests.add(
      (start: startDate, end: endDate, page: pageNum, size: pageSize),
    );
    if (savingsRecordsError != null) throw savingsRecordsError!;
    return savingsRecords;
  }
}
