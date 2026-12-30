import 'package:flutter/foundation.dart';

import '../../../services/finance/finance_models.dart';
import '../../../services/finance/finance_repository.dart';
import '../../../services/remote/remote_api_exception.dart';

/// The models a benefit card offers, loaded when the user opens the card.
class BenefitCardModelsState {
  /// A request is running; [models] still holds the previous result, if any.
  final bool loading;
  final List<BenefitCardModel> models;

  /// Message of the last failed request; null when it succeeded or is still running.
  final String? error;

  const BenefitCardModelsState({
    this.loading = false,
    this.models = const [],
    this.error,
  });
}

/// The API keys of a benefit card: loaded together with the cards and again after every change.
class BenefitCardApiKeysState {
  /// A request is running; [keys] still holds the previous result, if any.
  final bool loading;
  final List<BenefitCardApiKey> keys;

  /// Message of the last failed request; null when it succeeded or is still running.
  final String? error;

  /// The server has no API key endpoints (older commercial edition), so nothing is shown.
  final bool unsupported;

  const BenefitCardApiKeysState({
    this.loading = false,
    this.keys = const [],
    this.error,
    this.unsupported = false,
  });
}

/// State holder for the benefit card section of the account page.
///
/// Loads the user's benefit cards and the savings overview in parallel and independently of the
/// billing overview ([FinanceController]): a failure here never hides the balance or the plan. The
/// models of a card are loaded on demand. The API keys of every enabled card are loaded right after
/// the cards, and creating, renaming, re-quota-ing or deleting a key reloads that card's keys.
class BenefitCardController extends ChangeNotifier {
  final FinanceRepository _repository;

  BenefitCardController(this._repository);

  bool _disposed = false;
  bool _hasLoaded = false;
  bool _isLoading = false;

  /// Incremented per load so a slow, outdated response can never overwrite newer data.
  int _loadToken = 0;

  /// Null until the card list has been loaded successfully once.
  List<UserBenefitCard>? _cards;
  String? _cardsError;

  /// Null until the savings overview has been loaded successfully once.
  SavingsSummary? _savings;
  bool _savingsFailed = false;

  final Map<String, BenefitCardModelsState> _models = {};
  final Map<String, int> _modelsTokens = {};
  final Map<String, BenefitCardApiKeysState> _apiKeys = {};
  final Map<String, int> _apiKeysTokens = {};

  /// True once the first load has finished, whatever its outcome.
  bool get hasLoaded => _hasLoaded;

  /// True while [load] is running.
  bool get isLoading => _isLoading;

  List<UserBenefitCard> get cards => _cards ?? const [];

  /// Message when the card list could not be loaded and there is nothing older to show.
  String? get cardsError => _cardsError;

  /// Null until the savings overview has been loaded once.
  SavingsSummary? get savings => _savings;

  /// True when the last attempt to load the savings overview failed.
  bool get savingsFailed => _savingsFailed;

  /// Whether the section is worth showing: nothing is shown while loading, and nothing for users
  /// without cards and without savings. A failure is shown so it can be retried.
  bool get isVisible {
    if (!_hasLoaded) return false;
    if (_cardsError != null || _savingsFailed) return true;
    if (cards.isNotEmpty) return true;
    final savings = _savings;
    return savings != null && !savings.isZero;
  }

  /// Models of [cardId] as last requested, or null when they were never requested.
  BenefitCardModelsState? modelsOf(String cardId) => _models[cardId];

  /// API keys of [cardId] as last requested, or null when they were never requested (cards that
  /// are not enabled are never requested).
  BenefitCardApiKeysState? apiKeysOf(String cardId) => _apiKeys[cardId];

  /// Loads (or reloads) the cards and the savings overview. Safe to call repeatedly; only the
  /// latest call applies.
  ///
  /// A server without these endpoints (open-source edition, older commercial edition) counts as
  /// "no cards and nothing saved". A failure keeps what was loaded before; only when nothing was
  /// ever loaded it is reported.
  Future<void> load() async {
    final token = ++_loadToken;
    _isLoading = true;
    _notify();

    final (cardsOutcome, savingsOutcome) = await (
      _capture(_repository.fetchBenefitCards),
      _capture(_repository.fetchSavingsSummary),
    ).wait;

    if (_disposed || token != _loadToken) return;
    _isLoading = false;
    _hasLoaded = true;

    // Not signed in (any more): drop everything that belongs to the account.
    final authError = _firstAuthenticationFailure([
      cardsOutcome.error,
      savingsOutcome.error,
    ]);
    if (authError != null) {
      _clear();
      _cardsError = describeRemoteError(authError);
      _notify();
      return;
    }

    final cardsError = cardsOutcome.error;
    if (cardsError == null) {
      _cards = cardsOutcome.value ?? const [];
      _cardsError = null;
    } else if (cardsError is FinanceUnsupportedException) {
      _cards = const [];
      _cardsError = null;
    } else if (_cards == null) {
      _cardsError = describeRemoteError(cardsError);
    }

    final savingsError = savingsOutcome.error;
    if (savingsError == null) {
      _savings = savingsOutcome.value ?? SavingsSummary.zero;
      _savingsFailed = false;
    } else if (savingsError is FinanceUnsupportedException) {
      _savings = SavingsSummary.zero;
      _savingsFailed = false;
    } else {
      _savingsFailed = true;
    }

    final knownIds = {for (final card in cards) card.cardId};
    _models.removeWhere((id, _) => !knownIds.contains(id));
    _modelsTokens.removeWhere((id, _) => !knownIds.contains(id));
    _apiKeys.removeWhere((id, _) => !knownIds.contains(id));
    _apiKeysTokens.removeWhere((id, _) => !knownIds.contains(id));
    _notify();

    // The cards are already on screen; their keys follow, each with its own loading state.
    await Future.wait([
      for (final card in cards)
        if (card.enabled) loadApiKeys(card.cardId),
    ]);
  }

  /// Loads the models of [cardId]. The previous list stays visible while it reloads or when the
  /// reload fails.
  Future<void> loadModels(String cardId) async {
    final token = (_modelsTokens[cardId] ?? 0) + 1;
    _modelsTokens[cardId] = token;
    final previous = _models[cardId]?.models ?? const <BenefitCardModel>[];
    _models[cardId] = BenefitCardModelsState(loading: true, models: previous);
    _notify();

    try {
      final models = await _repository.fetchBenefitCardModels(cardId);
      if (_disposed || _modelsTokens[cardId] != token) return;
      _models[cardId] = BenefitCardModelsState(models: models);
    } catch (e) {
      if (_disposed || _modelsTokens[cardId] != token) return;
      _models[cardId] = BenefitCardModelsState(
        models: previous,
        error: describeRemoteError(e),
      );
    }
    _notify();
  }

  /// Loads (or reloads) the API keys of [cardId]. The previous list stays visible while it
  /// reloads or when the reload fails; a server without the endpoints marks the card
  /// [BenefitCardApiKeysState.unsupported] instead of reporting an error.
  Future<void> loadApiKeys(String cardId) async {
    final token = (_apiKeysTokens[cardId] ?? 0) + 1;
    _apiKeysTokens[cardId] = token;
    final previous = _apiKeys[cardId]?.keys ?? const <BenefitCardApiKey>[];
    _apiKeys[cardId] = BenefitCardApiKeysState(loading: true, keys: previous);
    _notify();

    try {
      final keys = await _repository.fetchBenefitCardApiKeys(cardId);
      if (_disposed || _apiKeysTokens[cardId] != token) return;
      _apiKeys[cardId] = BenefitCardApiKeysState(keys: keys);
    } on FinanceUnsupportedException {
      if (_disposed || _apiKeysTokens[cardId] != token) return;
      _apiKeys[cardId] = const BenefitCardApiKeysState(unsupported: true);
    } catch (e) {
      if (_disposed || _apiKeysTokens[cardId] != token) return;
      _apiKeys[cardId] = BenefitCardApiKeysState(
        keys: previous,
        error: describeRemoteError(e),
      );
    }
    _notify();
  }

  /// Creates an API key on [cardId] with [totalFen] of quota.
  ///
  /// Returns the full key (it cannot be read again later), or the server's message when it
  /// refused. The key list is reloaded after a success.
  Future<({String? apiKey, String? error})> createApiKey(
    String cardId, {
    required String name,
    required int totalFen,
  }) async {
    final String apiKey;
    try {
      apiKey = await _repository.createBenefitCardApiKey(
        cardId,
        name: name,
        totalFen: totalFen,
      );
    } catch (e) {
      return (apiKey: null, error: describeRemoteError(e));
    }
    await loadApiKeys(cardId);
    return (apiKey: apiKey, error: null);
  }

  /// Renames an API key. Returns the server's message when it refused, null on success.
  Future<String?> renameApiKey(String cardId, String keyId, String name) {
    return _changeApiKey(
      cardId,
      () => _repository.renameBenefitCardApiKey(cardId, keyId, name),
    );
  }

  /// Changes the total quota of an API key by [adjustFen]. Returns the server's message when it
  /// refused, null on success.
  Future<String?> adjustApiKeyQuota(
    String cardId,
    String keyId, {
    required int adjustFen,
  }) {
    return _changeApiKey(
      cardId,
      () => _repository.adjustBenefitCardApiKeyQuota(
        cardId,
        keyId,
        adjustFen: adjustFen,
      ),
    );
  }

  /// Deletes an API key. Returns the server's message when it refused, null on success.
  Future<String?> deleteApiKey(String cardId, String keyId) {
    return _changeApiKey(
      cardId,
      () => _repository.deleteBenefitCardApiKey(cardId, keyId),
    );
  }

  /// Runs [change]; after a success the keys of [cardId] are reloaded.
  Future<String?> _changeApiKey(
    String cardId,
    Future<void> Function() change,
  ) async {
    try {
      await change();
    } catch (e) {
      return describeRemoteError(e);
    }
    await loadApiKeys(cardId);
    return null;
  }

  static Object? _firstAuthenticationFailure(List<Object?> errors) {
    for (final error in errors) {
      if (error != null && isAuthenticationFailure(error)) return error;
    }
    return null;
  }

  Future<({T? value, Object? error})> _capture<T>(
    Future<T> Function() request,
  ) async {
    try {
      return (value: await request(), error: null);
    } catch (e) {
      return (value: null, error: e);
    }
  }

  void _clear() {
    _cards = null;
    _cardsError = null;
    _savings = null;
    _savingsFailed = false;
    _models.clear();
    _modelsTokens.clear();
    _apiKeys.clear();
    _apiKeysTokens.clear();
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
