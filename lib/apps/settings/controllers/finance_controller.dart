import 'package:flutter/foundation.dart';

import '../../../kernel/event/event_bus.dart';
import '../../../kernel/event/events.dart';
import '../../../services/finance/finance_models.dart';
import '../../../services/finance/finance_repository.dart';
import '../../../services/remote/remote_api_exception.dart';

/// Load state of the billing overview.
enum FinanceLoadState {
  /// Nothing requested yet.
  idle,

  /// First load in progress (no data to show yet).
  loading,

  /// Data available (a background refresh may still be running, see [FinanceController.isRefreshing]).
  ready,

  /// The connected server has no billing API (self-hosted, open-source edition).
  unsupported,

  /// Loading failed and there is nothing to show; see [FinanceController.errorMessage].
  error,
}

/// Result holder so independent requests can run in parallel and fail independently.
class _Outcome<T> {
  final T? value;
  final Object? error;

  const _Outcome.success(this.value) : error = null;
  const _Outcome.failure(this.error) : value = null;

  bool get failed => error != null;
}

/// State holder for the account billing overview shown on the account page.
///
/// Loads subscription, balance, spending summary, quota and pay-as-you-go policy in parallel.
/// Only the subscription and balance are essential; the rest degrade to "—" or hidden rows.
class FinanceController extends ChangeNotifier {
  final FinanceRepository _repository;

  FinanceController(this._repository);

  FinanceLoadState _state = FinanceLoadState.idle;
  String? _errorMessage;
  String? _refreshError;
  bool _isRefreshing = false;
  bool _hasPartialFailure = false;
  bool _autoRenewBusy = false;
  bool _payAsYouGoBusy = false;
  bool _disposed = false;

  /// Incremented per load so a slow, outdated response can never overwrite newer data.
  int _loadToken = 0;

  CurrentSubscription? _subscription;
  UserBalance? _balance;
  UsageSummary? _usageSummary;
  List<PlanUsage> _planUsages = const [];
  PayAsYouGoPolicy? _payAsYouGo;

  FinanceLoadState get state => _state;

  /// Message for [FinanceLoadState.error].
  String? get errorMessage => _errorMessage;

  /// Message of the last failed background refresh while older data is still shown.
  String? get refreshError => _refreshError;

  /// True while data is being reloaded and old data is still on screen.
  bool get isRefreshing => _isRefreshing;

  /// True when a non-essential request (spending, quota, pay-as-you-go) failed.
  bool get hasPartialFailure => _hasPartialFailure;

  bool get autoRenewBusy => _autoRenewBusy;
  bool get payAsYouGoBusy => _payAsYouGoBusy;

  /// Current plan; accounts without a subscription record are on the free plan.
  CurrentSubscription get subscription =>
      _subscription ?? const CurrentSubscription.free();

  UserBalance? get balance => _balance;
  UsageSummary? get usageSummary => _usageSummary;

  /// The plan whose quota is listed first (the current plan).
  PlanUsage? get currentPlanUsage {
    if (_planUsages.isEmpty) return null;
    final planId = subscription.planId;
    for (final usage in _planUsages) {
      if (usage.planId != null && usage.planId == planId) return usage;
    }
    return _planUsages.first;
  }

  /// Other plans with quota data. Only older servers return more than the current plan (their
  /// fallback plans); the current server never does, so this is empty there.
  List<PlanUsage> get fallbackPlanUsages {
    final current = currentPlanUsage;
    return [
      for (final usage in _planUsages)
        if (!identical(usage, current)) usage,
    ];
  }

  PayAsYouGoPolicy? get payAsYouGo => _payAsYouGo;

  /// Loads (or reloads) everything. Safe to call repeatedly; only the latest call applies.
  Future<void> load() async {
    final token = ++_loadToken;
    final hadData = _state == FinanceLoadState.ready;
    if (hadData) {
      _isRefreshing = true;
      _refreshError = null;
    } else {
      _state = FinanceLoadState.loading;
      _errorMessage = null;
    }
    _notify();

    final (subOutcome, balOutcome, summaryOutcome, usageOutcome, policyOutcome) =
        await (
      _capture(_repository.fetchCurrentSubscription),
      _capture(_repository.fetchBalance),
      _capture(_repository.fetchUsageSummary),
      _capture(_repository.fetchPlanUsages),
      _capture(_repository.fetchPayAsYouGo),
    ).wait;

    if (_disposed || token != _loadToken) return;
    _isRefreshing = false;

    // Not signed in (any more): everything on screen belongs to an account that can no longer
    // be reached, so drop it instead of showing old balances next to an error.
    final authError = _firstAuthenticationFailure([
      subOutcome.error,
      balOutcome.error,
      summaryOutcome.error,
      usageOutcome.error,
      policyOutcome.error,
    ]);
    if (authError != null) {
      _clearData();
      _state = FinanceLoadState.error;
      _errorMessage = describeRemoteError(authError);
      _notify();
      return;
    }

    if (subOutcome.error is FinanceUnsupportedException ||
        balOutcome.error is FinanceUnsupportedException) {
      _state = FinanceLoadState.unsupported;
      _clearData();
      _notify();
      return;
    }

    final essentialError = subOutcome.error ?? balOutcome.error;
    if (essentialError != null) {
      final message = describeRemoteError(essentialError);
      if (hadData) {
        // Keep showing the previous data and surface the failure inline.
        _refreshError = message;
      } else {
        _state = FinanceLoadState.error;
        _errorMessage = message;
      }
      _notify();
      return;
    }

    _subscription = subOutcome.value;
    _balance = balOutcome.value;
    if (!summaryOutcome.failed) _usageSummary = summaryOutcome.value;
    if (!usageOutcome.failed) _planUsages = usageOutcome.value ?? const [];
    if (!policyOutcome.failed) _payAsYouGo = policyOutcome.value;
    _hasPartialFailure = summaryOutcome.failed ||
        usageOutcome.failed ||
        policyOutcome.failed;
    _state = FinanceLoadState.ready;
    _errorMessage = null;
    _notify();
  }

  /// Turns subscription auto-renew on or off with an optimistic update.
  ///
  /// Returns an error message when the server rejected the change (the switch is rolled back),
  /// or null on success.
  Future<String?> setAutoRenew(bool enabled) async {
    final current = _balance;
    if (current == null || _autoRenewBusy) return null;
    final previous = current.autoRenew;
    if (previous == enabled) return null;

    _autoRenewBusy = true;
    _balance = current.copyWith(autoRenew: enabled);
    _notify();
    try {
      await _repository.setAutoRenew(enabled);
      return null;
    } catch (e) {
      final latest = _balance;
      if (latest != null) _balance = latest.copyWith(autoRenew: previous);
      return describeRemoteError(e);
    } finally {
      _autoRenewBusy = false;
      _notify();
    }
  }

  /// Applies a pay-as-you-go strategy ([PayAsYouGoStrategy.off] disables it).
  ///
  /// Returns an error message on failure, or null on success. Once the server has saved the
  /// strategy a [PayAsYouGoChangedEvent] is emitted, because the system models it returns depend on
  /// it; nothing is emitted on failure or when another request is already running.
  Future<String?> setPayAsYouGo(PayAsYouGoStrategy strategy) async {
    if (_payAsYouGoBusy) return null;
    _payAsYouGoBusy = true;
    _notify();
    try {
      _payAsYouGo = await _repository.setPayAsYouGoStrategy(strategy);
      eventBus.emit<BillingEvent>(PayAsYouGoChangedEvent());
      return null;
    } catch (e) {
      return describeRemoteError(e);
    } finally {
      _payAsYouGoBusy = false;
      _notify();
    }
  }

  static Object? _firstAuthenticationFailure(List<Object?> errors) {
    for (final error in errors) {
      if (error != null && isAuthenticationFailure(error)) return error;
    }
    return null;
  }

  Future<_Outcome<T>> _capture<T>(Future<T> Function() request) async {
    try {
      return _Outcome<T>.success(await request());
    } catch (e) {
      return _Outcome<T>.failure(e);
    }
  }

  void _clearData() {
    _subscription = null;
    _balance = null;
    _usageSummary = null;
    _planUsages = const [];
    _payAsYouGo = null;
    _hasPartialFailure = false;
    _refreshError = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
