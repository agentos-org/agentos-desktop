import 'finance_models.dart';

/// Thrown when the connected server does not provide billing features.
///
/// Self-hosted servers run the open-source edition, which has no subscription or balance API
/// (the server answers HTTP 404). The UI hides the billing section in that case.
class FinanceUnsupportedException implements Exception {
  const FinanceUnsupportedException();

  @override
  String toString() => 'Billing is not supported by this server';
}

/// Access to the account billing data of the logged-in user.
///
/// Implementations throw [FinanceUnsupportedException] when the server has no billing API, and
/// any other exception for transport or business errors.
abstract class FinanceRepository {
  /// Current plan, or null when the account has no subscription record (free user).
  Future<CurrentSubscription?> fetchCurrentSubscription();

  Future<UserBalance> fetchBalance();

  Future<UsageSummary> fetchUsageSummary();

  /// Quota of the plan the user is on. The current server returns just that plan; older servers
  /// returned a list with the current plan first, followed by fallback plans.
  Future<List<PlanUsage>> fetchPlanUsages();

  Future<PayAsYouGoPolicy> fetchPayAsYouGo();

  Future<void> setAutoRenew(bool enabled);

  /// Changes the pay-as-you-go strategy; [PayAsYouGoStrategy.off] disables it.
  Future<PayAsYouGoPolicy> setPayAsYouGoStrategy(PayAsYouGoStrategy strategy);

  /// Spending records within `[startDate, endDate]` (inclusive, `yyyy-MM-dd`).
  Future<PagedResult<UsageRecord>> fetchUsageRecords({
    required String startDate,
    required String endDate,
    required int pageNum,
    required int pageSize,
  });

  /// Benefit cards the user holds (the server lists only the enabled ones).
  Future<List<UserBenefitCard>> fetchBenefitCards();

  /// Models the user can call with the benefit card [cardId].
  ///
  /// Throws a business error when the card is not enabled for the user.
  Future<List<BenefitCardModel>> fetchBenefitCardModels(String cardId);

  /// API keys of the benefit card [cardId], newest first, with a masked preview of each key.
  ///
  /// Throws [FinanceUnsupportedException] when the server has no API key endpoints.
  Future<List<BenefitCardApiKey>> fetchBenefitCardApiKeys(String cardId);

  /// Creates an API key named [name] with a total quota of [totalFen] and returns the full key.
  ///
  /// The full key is only returned here, it cannot be read again later.
  Future<String> createBenefitCardApiKey(
    String cardId, {
    required String name,
    required int totalFen,
  });

  /// Renames the API key [keyId] of the benefit card [cardId].
  Future<void> renameBenefitCardApiKey(String cardId, String keyId, String name);

  /// Changes the total quota of the API key by [adjustFen]; a negative value lowers it, but never
  /// below what the key has already spent.
  Future<void> adjustBenefitCardApiKeyQuota(
    String cardId,
    String keyId, {
    required int adjustFen,
  });

  /// Deletes the API key; it can no longer make new requests.
  Future<void> deleteBenefitCardApiKey(String cardId, String keyId);

  /// What the benefit cards saved today, this week and this month.
  Future<SavingsSummary> fetchSavingsSummary();

  /// Calls charged through a benefit card within `[startDate, endDate]` (inclusive,
  /// `yyyy-MM-dd`), with the price before the discount so the saving can be shown.
  Future<PagedResult<SavingsRecord>> fetchSavingsRecords({
    required String startDate,
    required String endDate,
    required int pageNum,
    required int pageSize,
  });
}
