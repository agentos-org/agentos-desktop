/// Data models for the account billing overview (subscription, balance, spending, quota).
///
/// Field names follow the AgentOS commercial server DTOs. Parsing is deliberately tolerant:
/// missing or malformed fields fall back to neutral defaults so a partial response never crashes the UI.
library;

import 'money.dart';

// ---------------------------------------------------------------------------
// Parsing helpers
// ---------------------------------------------------------------------------

int _asInt(Object? value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.isFinite ? value.toInt() : fallback;
  if (value is String) {
    final parsed = num.tryParse(value.trim());
    if (parsed != null && parsed.isFinite) return parsed.toInt();
  }
  return fallback;
}

double? _asDouble(Object? value) {
  if (value is num) return value.isFinite ? value.toDouble() : null;
  if (value is String) {
    final parsed = double.tryParse(value.trim().replaceAll('%', ''));
    if (parsed != null && parsed.isFinite) return parsed;
  }
  return null;
}

String _asString(Object? value, [String fallback = '']) {
  if (value == null) return fallback;
  final text = value.toString().trim();
  return text.isEmpty ? fallback : text;
}

/// Decimal amount (in fen) kept as the original string so no precision is lost.
String _asDecimalString(Object? value) {
  final text = _asString(value);
  return text.isEmpty ? '0' : text;
}

final RegExp _fractionalSeconds = RegExp(
  r'^(\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2})\.(\d+)(.*)$',
);

/// Parses a server date-time into the local time zone.
///
/// The server may send more than six fractional digits, which `DateTime.parse` rejects on some
/// platforms; they are normalized to milliseconds first. Strings without a zone are read as local
/// time, which matches how the web console interprets them.
DateTime? parseServerDateTime(Object? raw) {
  if (raw is num) {
    return DateTime.fromMillisecondsSinceEpoch(raw.toInt());
  }
  if (raw is! String) return null;
  final text = raw.trim();
  if (text.isEmpty) return null;

  var normalized = text;
  final match = _fractionalSeconds.firstMatch(text);
  if (match != null) {
    final millis = match.group(2)!.padRight(3, '0').substring(0, 3);
    normalized = '${match.group(1)}.$millis${match.group(3)}';
  }
  return DateTime.tryParse(normalized)?.toLocal();
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

// ---------------------------------------------------------------------------
// Balance and spending
// ---------------------------------------------------------------------------

/// Account balance. Amounts are in fen (1/100 yuan).
class UserBalance {
  /// Current balance in fen.
  final int balanceFen;

  /// Remaining gifted balance in fen (included in [balanceFen]).
  final int giftBalanceFen;

  /// Whether the paid subscription renews automatically from the balance.
  final bool autoRenew;

  /// Amount waiting to be settled, a decimal string in fen.
  final String pendingFen;

  const UserBalance({
    required this.balanceFen,
    required this.giftBalanceFen,
    required this.autoRenew,
    required this.pendingFen,
  });

  factory UserBalance.fromJson(Map<String, dynamic> json) {
    return UserBalance(
      balanceFen: _asInt(json['balance']),
      giftBalanceFen: _asInt(json['giftBalance']),
      autoRenew: json['autoRenew'] == true,
      pendingFen: _asDecimalString(json['pendingAmount']),
    );
  }

  UserBalance copyWith({bool? autoRenew}) {
    return UserBalance(
      balanceFen: balanceFen,
      giftBalanceFen: giftBalanceFen,
      autoRenew: autoRenew ?? this.autoRenew,
      pendingFen: pendingFen,
    );
  }
}

/// Spending totals. Amounts are decimal strings in fen.
class UsageSummary {
  final String todayFen;
  final String recent7DaysFen;

  const UsageSummary({required this.todayFen, required this.recent7DaysFen});

  factory UsageSummary.fromJson(Map<String, dynamic> json) {
    return UsageSummary(
      todayFen: _asDecimalString(json['todayAmount']),
      recent7DaysFen: _asDecimalString(json['recent7DaysAmount']),
    );
  }
}

/// One spending record. [amountFen] is a decimal string in fen.
class UsageRecord {
  final String modelId;
  final String modelName;
  final String cardName;
  final DateTime? occurredAt;
  final String amountFen;

  const UsageRecord({
    required this.modelId,
    required this.modelName,
    required this.cardName,
    required this.occurredAt,
    required this.amountFen,
  });

  /// Model label for display; falls back to the model id.
  String get displayModel => modelName.isNotEmpty ? modelName : modelId;

  factory UsageRecord.fromJson(Map<String, dynamic> json) {
    return UsageRecord(
      modelId: _asString(json['modelId']),
      modelName: _asString(json['modelName']),
      cardName: _asString(json['cardName']),
      occurredAt: parseServerDateTime(json['occurredAt']),
      amountFen: _asDecimalString(json['amount']),
    );
  }
}

/// A page of results (server `PageResult`).
class PagedResult<T> {
  final List<T> items;
  final int pageNum;
  final int pageSize;
  final int total;
  final int totalPages;

  const PagedResult({
    required this.items,
    required this.pageNum,
    required this.pageSize,
    required this.total,
    required this.totalPages,
  });

  /// Parses `{pageNum, pageSize, totalSize, totalPages, contentData}`.
  factory PagedResult.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) parseItem, {
    required int fallbackPageNum,
    required int fallbackPageSize,
  }) {
    final rawItems = json['contentData'];
    final items = <T>[
      if (rawItems is List)
        for (final item in rawItems)
          if (_asMap(item) case final map?) parseItem(map),
    ];
    final pageSize = _asInt(json['pageSize'], fallbackPageSize);
    final total = _asInt(json['totalSize']);
    final totalPages = json['totalPages'] != null
        ? _asInt(json['totalPages'])
        : (pageSize > 0 ? (total + pageSize - 1) ~/ pageSize : 0);
    return PagedResult<T>(
      items: items.take(fallbackPageSize).toList(growable: false),
      pageNum: _asInt(json['pageNum'], fallbackPageNum),
      pageSize: pageSize,
      total: total,
      totalPages: totalPages,
    );
  }
}

// ---------------------------------------------------------------------------
// Pay as you go
// ---------------------------------------------------------------------------

/// Pay-as-you-go billing strategy. [off] means the feature is disabled.
enum PayAsYouGoStrategy {
  off('OFF'),

  /// Enabled for the current quota cycle only.
  temporary('TEMPORARY'),

  /// Enabled every time the quota runs out while the plan is active.
  persistent('PERSISTENT'),

  /// Skips plan quota; everything is billed by actual usage.
  priority('PRIORITY'),

  /// Models in the plan use the plan quota first; models outside the plan, and any usage after the quota
  /// runs out, are billed by actual usage.
  mixed('MIXED');

  /// Value used by the server API.
  final String wireName;

  const PayAsYouGoStrategy(this.wireName);

  bool get isEnabled => this != off;

  /// Strategies the user can pick when turning the feature on.
  static const List<PayAsYouGoStrategy> selectable = [
    temporary,
    persistent,
    priority,
    mixed,
  ];

  /// Strategy preselected when enabling: the least impactful one.
  static const PayAsYouGoStrategy defaultSelection = temporary;

  /// Unknown or missing values map to [off].
  static PayAsYouGoStrategy parse(Object? raw) {
    final text = raw?.toString().trim().toUpperCase();
    for (final value in values) {
      if (value.wireName == text) return value;
    }
    return off;
  }
}

class PayAsYouGoPolicy {
  final PayAsYouGoStrategy strategy;

  /// Whether the strategy is currently in effect. `temporary` stays pending until quota is blocked.
  final bool active;

  /// False when the platform has no pay-as-you-go model configured; the switch must stay disabled.
  final bool available;

  const PayAsYouGoPolicy({
    required this.strategy,
    required this.active,
    required this.available,
  });

  factory PayAsYouGoPolicy.fromJson(Map<String, dynamic> json) {
    return PayAsYouGoPolicy(
      strategy: PayAsYouGoStrategy.parse(json['strategy']),
      active: json['active'] == true,
      available: json['available'] == true,
    );
  }

  PayAsYouGoPolicy copyWith({PayAsYouGoStrategy? strategy, bool? active}) {
    return PayAsYouGoPolicy(
      strategy: strategy ?? this.strategy,
      active: active ?? this.active,
      available: available,
    );
  }
}

// ---------------------------------------------------------------------------
// Subscription
// ---------------------------------------------------------------------------

enum SubscriptionPlanType { free, paid }

enum BillingCycle { monthly, yearly }

enum SubscriptionStatus { active, pending, expired }

/// The plan the account is currently on.
class CurrentSubscription {
  final String planId;
  final String nameZh;
  final String nameEn;
  final SubscriptionPlanType planType;
  final BillingCycle? billingCycle;

  /// Plan price in fen (paid plans only).
  final int? priceFen;

  /// Public plans can be renewed by the user; non-public paid plans are assigned by an admin.
  final bool isPublic;
  final DateTime? startTime;
  final DateTime? endTime;

  const CurrentSubscription({
    required this.planId,
    required this.nameZh,
    required this.nameEn,
    required this.planType,
    this.billingCycle,
    this.priceFen,
    this.isPublic = true,
    this.startTime,
    this.endTime,
  });

  /// Account without any subscription record is treated as the free plan.
  const CurrentSubscription.free()
      : planId = 'free',
        nameZh = '',
        nameEn = '',
        planType = SubscriptionPlanType.free,
        billingCycle = null,
        priceFen = 0,
        isPublic = true,
        startTime = null,
        endTime = null;

  factory CurrentSubscription.fromJson(Map<String, dynamic> json) {
    final cycle = switch (_asString(json['billingCycle']).toUpperCase()) {
      'MONTHLY' => BillingCycle.monthly,
      'YEARLY' => BillingCycle.yearly,
      _ => null,
    };
    final rawPrice = json['priceAmount'];
    return CurrentSubscription(
      planId: _asString(json['id']),
      nameZh: _asString(json['nameZh']),
      nameEn: _asString(json['nameEn']),
      planType: _asString(json['planType']).toUpperCase() == 'PAID'
          ? SubscriptionPlanType.paid
          : SubscriptionPlanType.free,
      billingCycle: cycle,
      priceFen: rawPrice == null ? null : _asInt(rawPrice),
      isPublic: json['isPublic'] == true,
      startTime: parseServerDateTime(json['startTime']),
      endTime: parseServerDateTime(json['endTime']),
    );
  }

  bool get isPaid => planType == SubscriptionPlanType.paid;

  /// Paid plans that are not public are assigned by an administrator and cannot auto-renew.
  bool get isAdminAssigned => isPaid && !isPublic;

  /// Localized plan name, or null when the server provided no name (caller shows a default).
  String? displayName({required bool preferChinese}) {
    final first = preferChinese ? nameZh : nameEn;
    final second = preferChinese ? nameEn : nameZh;
    if (first.isNotEmpty) return first;
    if (second.isNotEmpty) return second;
    return null;
  }

  /// Lifecycle status at [now]. Free plans are always active.
  SubscriptionStatus statusAt(DateTime now) {
    if (!isPaid) return SubscriptionStatus.active;
    final end = endTime;
    if (end != null && end.isBefore(now)) return SubscriptionStatus.expired;
    final start = startTime;
    if (start != null && start.isAfter(now)) return SubscriptionStatus.pending;
    return SubscriptionStatus.active;
  }
}

// ---------------------------------------------------------------------------
// Quota
// ---------------------------------------------------------------------------

/// Quota cycle length.
enum UsageWindowKind {
  fiveHours('5h'),
  sevenDays('7d');

  final String wireName;

  const UsageWindowKind(this.wireName);
}

/// Remaining quota of one cycle.
class UsageWindow {
  final UsageWindowKind kind;

  /// Remaining quota, clamped to 0..100.
  final double remainingPercentage;

  /// Next reset time; null when the cycle has not started yet.
  final DateTime? resetAt;

  const UsageWindow({
    required this.kind,
    required this.remainingPercentage,
    required this.resetAt,
  });

  bool get isExhausted => remainingPercentage <= 0;
}

/// Quota of one plan (the current plan; older servers also listed fallback plans).
class PlanUsage {
  final String? planId;
  final String nameZh;
  final String nameEn;

  /// Windows in fixed order: 5 hours first, then 7 days.
  final List<UsageWindow> windows;

  const PlanUsage({
    required this.planId,
    required this.nameZh,
    required this.nameEn,
    required this.windows,
  });

  factory PlanUsage.fromJson(Map<String, dynamic> json) {
    final usage = _asMap(json['usage']);
    final windows = <UsageWindow>[];
    if (usage != null) {
      for (final kind in UsageWindowKind.values) {
        final raw = _asMap(usage[kind.wireName]);
        if (raw == null) continue;
        final percent = _asDouble(raw['remainingPercentage']);
        if (percent == null) continue;
        windows.add(
          UsageWindow(
            kind: kind,
            remainingPercentage: percent.clamp(0, 100).toDouble(),
            resetAt: parseServerDateTime(raw['resetAt']),
          ),
        );
      }
    }
    final planId = _asString(json['planId']);
    return PlanUsage(
      planId: planId.isEmpty ? null : planId,
      nameZh: _asString(json['nameZh']),
      nameEn: _asString(json['nameEn']),
      windows: List.unmodifiable(windows),
    );
  }
}

/// Display rules for a set of quota windows, matching the web console.
extension UsageWindowsDisplay on List<UsageWindow> {
  bool get _sevenDaysExhausted => any(
        (w) => w.kind == UsageWindowKind.sevenDays && w.isExhausted,
      );

  /// The "used up" badge is shown once: on the 7-day row when that cycle is exhausted
  /// (it also blocks the 5-hour cycle), otherwise on whichever cycle is exhausted.
  bool showsExhaustedBadge(UsageWindow window) {
    if (!window.isExhausted) return false;
    if (_sevenDaysExhausted) return window.kind == UsageWindowKind.sevenDays;
    return true;
  }

  /// When the 7-day cycle is exhausted only its reset time matters; otherwise every cycle shows its own.
  bool showsResetHint(UsageWindow window) {
    if (window.resetAt == null) return false;
    if (_sevenDaysExhausted) return window.kind == UsageWindowKind.sevenDays;
    return true;
  }

  /// Whether [window] cannot be used right now only because the 7-day cycle is exhausted.
  ///
  /// The 5-hour cycle keeps its own remaining quota (it may even be untouched and full), but an
  /// exhausted 7-day cycle blocks it, so the UI should present it as unavailable rather than usable.
  /// The 7-day cycle itself is never blocked by another cycle.
  bool isBlockedBySevenDays(UsageWindow window) =>
      window.kind == UsageWindowKind.fiveHours && _sevenDaysExhausted;
}

// ---------------------------------------------------------------------------
// Benefit cards and savings
// ---------------------------------------------------------------------------

/// A benefit card the user holds.
///
/// The server lists only enabled cards; [enabled] is parsed anyway so a card that is not enabled
/// is never presented as usable.
class UserBenefitCard {
  final String cardId;

  /// Card name; falls back to [cardId] when the server sent none.
  final String cardName;
  final bool enabled;

  /// Base URL of the card's model API as the server sent it, or null when absent.
  ///
  /// It is a relative path when the server has no public address configured, so use
  /// `resolveBenefitCardBaseUrl` before showing it.
  final String? baseUrl;

  const UserBenefitCard({
    required this.cardId,
    required this.cardName,
    required this.enabled,
    this.baseUrl,
  });

  factory UserBenefitCard.fromJson(Map<String, dynamic> json) {
    final cardId = _asString(json['cardId']);
    final baseUrl = _asString(json['baseUrl']);
    return UserBenefitCard(
      cardId: cardId,
      cardName: _asString(json['cardName'], cardId),
      enabled: json['enabled'] == true,
      baseUrl: baseUrl.isEmpty ? null : baseUrl,
    );
  }
}

/// An API key of a benefit card, with the quota it may spend. Amounts are in fen.
///
/// Only a masked preview of the key is ever listed; the full key is shown once, when it is created.
class BenefitCardApiKey {
  final String id;

  /// Name given by the user; falls back to [id] when the server sent none.
  final String name;

  /// Masked preview such as `aos_mk_******9PYxOs`, or null when the server sent none.
  final String? maskedApiKey;

  /// Spent so far, a decimal string in fen (may have a fraction and may exceed [totalFen]).
  final String usedFen;

  /// Total quota, an integer string in fen.
  final String totalFen;
  final DateTime? createdAt;

  /// The server's update time: the last time the key spent money or was changed. A key that was
  /// never touched has the same time as [createdAt], see [isUntouched].
  final DateTime? lastUsedAt;

  const BenefitCardApiKey({
    required this.id,
    required this.name,
    required this.usedFen,
    required this.totalFen,
    this.maskedApiKey,
    this.createdAt,
    this.lastUsedAt,
  });

  factory BenefitCardApiKey.fromJson(Map<String, dynamic> json) {
    final id = _asString(json['id']);
    final masked = _asString(json['maskedApiKey']);
    return BenefitCardApiKey(
      id: id,
      name: _asString(json['name'], id),
      maskedApiKey: masked.isEmpty ? null : masked,
      usedFen: _asDecimalString(json['usedAmount']),
      totalFen: _asDecimalString(json['totalAmount']),
      createdAt: parseServerDateTime(json['createTime']),
      lastUsedAt: parseServerDateTime(json['updateTime']),
    );
  }

  /// Share of the quota that is left, in percent (0..100) like the quota of a plan: a key that was
  /// never used is at 100 and one that overspent at 0. A key without quota has nothing left;
  /// amounts that are not numbers count as unused.
  ///
  /// Multiplies before dividing so that round amounts hit round percentages exactly (80 spent of
  /// 100 leaves exactly 20, not 19.999999999999996).
  double get remainingPercentage {
    final used = double.tryParse(usedFen) ?? 0;
    final total = double.tryParse(totalFen) ?? 0;
    if (total <= 0) return 0;
    if (!used.isFinite || !total.isFinite) return 100;
    return ((total - used) * 100 / total).clamp(0.0, 100.0).toDouble();
  }

  /// Whether nothing has happened to the key since it was created, i.e. its update time is its
  /// creation time. The server stamps a new key with two separate clock reads, so a gap of less
  /// than a second still counts as the same time.
  bool get isUntouched {
    final updated = lastUsedAt;
    if (updated == null) return true;
    final created = createdAt;
    if (created == null) return false;
    return updated.difference(created).abs() < const Duration(seconds: 1);
  }
}

/// A model the user can call with a benefit card.
class BenefitCardModel {
  /// Binding id of the model on the card (not the id of the underlying model).
  final String modelId;
  final String modelName;

  /// Vendor name as sent by the server, e.g. `OpenAI`.
  final String provider;

  const BenefitCardModel({
    required this.modelId,
    required this.modelName,
    required this.provider,
  });

  factory BenefitCardModel.fromJson(Map<String, dynamic> json) {
    return BenefitCardModel(
      modelId: _asString(json['modelId']),
      modelName: _asString(json['modelName']),
      provider: _asString(json['modelProvider']),
    );
  }

  /// `Vendor · model name`, or the binding id when the server sent neither.
  String get displayName {
    final parts = [provider, modelName].where((part) => part.isNotEmpty);
    return parts.isEmpty ? modelId : parts.join(' · ');
  }
}

/// What the benefit cards saved the user, per period. Amounts are decimal strings in fen.
class SavingsSummary {
  final String todayFen;

  /// Natural week, starting on Monday.
  final String weekFen;

  /// Natural month.
  final String monthFen;

  const SavingsSummary({
    required this.todayFen,
    required this.weekFen,
    required this.monthFen,
  });

  static const SavingsSummary zero = SavingsSummary(
    todayFen: '0',
    weekFen: '0',
    monthFen: '0',
  );

  factory SavingsSummary.fromJson(Map<String, dynamic> json) {
    return SavingsSummary(
      todayFen: _asDecimalString(json['todaySavings']),
      weekFen: _asDecimalString(json['weekSavings']),
      monthFen: _asDecimalString(json['monthSavings']),
    );
  }

  /// True when nothing has been saved in any period.
  bool get isZero =>
      isZeroDecimalString(todayFen) &&
      isZeroDecimalString(weekFen) &&
      isZeroDecimalString(monthFen);
}

/// One charged call that went through a benefit card. Amounts are decimal strings in fen.
class SavingsRecord {
  final String modelId;
  final String modelName;
  final String cardName;
  final DateTime? occurredAt;

  /// Charged to the balance; `0` when the plan quota covered the whole call.
  final String balanceFen;

  /// Charged to the plan quota; `0` when none was used.
  final String quotaFen;

  /// Price before the card discount; null when the server did not record it.
  final String? originalFen;

  const SavingsRecord({
    required this.modelId,
    required this.modelName,
    required this.cardName,
    required this.occurredAt,
    required this.balanceFen,
    required this.quotaFen,
    required this.originalFen,
  });

  factory SavingsRecord.fromJson(Map<String, dynamic> json) {
    final original = _asString(json['originalAmount']);
    return SavingsRecord(
      modelId: _asString(json['modelId']),
      modelName: _asString(json['modelName']),
      cardName: _asString(json['cardName']),
      occurredAt: parseServerDateTime(json['occurredAt']),
      balanceFen: _asDecimalString(json['amount']),
      quotaFen: _asDecimalString(json['quotaAmount']),
      originalFen: original.isEmpty ? null : original,
    );
  }

  /// Model label for display; falls back to the model id.
  String get displayModel => modelName.isNotEmpty ? modelName : modelId;

  /// What the user actually paid: balance plus plan quota. Null when an amount is malformed.
  String? get paidFen => sumDecimalStrings([balanceFen, quotaFen]);

  /// Original price minus [paidFen]. Null when the original price is unknown or an amount is
  /// malformed, so the UI shows a dash instead of a misleading number.
  String? get savingsFen {
    final original = originalFen;
    final paid = paidFen;
    if (original == null || paid == null) return null;
    return subtractDecimalStrings(original, paid);
  }
}
