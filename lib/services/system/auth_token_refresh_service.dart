import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../../kernel/event/event_bus.dart';
import '../../kernel/event/events.dart';
import '../../shared/logging/app_logger.dart';
import '../remote/remote_api_service.dart';
import '../remote/token_refresh_result.dart';

/// While logged in, refresh the access_token proactively at a fixed interval (the document suggests refreshing about once per hour).
///
/// A refresh that fails only temporarily (offline, DNS failure, timeout, server error) is retried
/// with a growing delay instead of waiting for the next hourly tick, and never ends the session:
/// only a refresh token the server rejects does (see [TokenRefreshResult.sessionExpired]).
class AuthTokenRefreshService {
  AuthTokenRefreshService._()
    : this._internal(
        refresh: () => RemoteApiService.instance.refreshAccessToken(),
        canRefresh: _canRefreshWithRemoteApi,
        retryDelays: defaultRetryDelays,
      );

  AuthTokenRefreshService._internal({
    required this._refresh,
    required this._canRefresh,
    required this._retryDelays,
  }) : assert(_retryDelays.isNotEmpty);

  /// Builds an instance with injected dependencies, so tests can run without a real session.
  @visibleForTesting
  AuthTokenRefreshService.forTesting({
    required Future<TokenRefreshResult> Function() refresh,
    bool Function()? canRefresh,
    List<Duration> retryDelays = defaultRetryDelays,
  }) : this._internal(
         refresh: refresh,
         canRefresh: canRefresh ?? (() => true),
         retryDelays: retryDelays,
       );

  static final AuthTokenRefreshService instance = AuthTokenRefreshService._();

  static final Logger _logger = AppLogger.authTokenRefresh;

  /// Proactive refresh interval (aligned with oauth2-develop-guide, about 1 hour).
  static const Duration refreshInterval = Duration(hours: 1);

  /// Delays between retries after a temporary failure; the last one repeats until it succeeds.
  static const List<Duration> defaultRetryDelays = [
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  final Future<TokenRefreshResult> Function() _refresh;
  final bool Function() _canRefresh;
  final List<Duration> _retryDelays;

  Timer? _timer;
  Timer? _retryTimer;
  int _retryAttempt = 0;
  StreamSubscription<AuthEvent>? _authSubscription;
  bool _initialized = false;
  bool _tickInProgress = false;

  /// Whether a retry after a temporary failure is waiting to run.
  @visibleForTesting
  bool get hasPendingRetry => _retryTimer?.isActive ?? false;

  /// Whether the hourly refresh timer is running.
  @visibleForTesting
  bool get isRunning => _timer?.isActive ?? false;

  static bool _canRefreshWithRemoteApi() {
    final remoteApi = RemoteApiService.instance;
    if (!remoteApi.isAuthenticated) {
      return false;
    }

    final refreshToken = remoteApi.authClient?.currentToken?.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      _logger.warning('Token auto-refresh skipped: missing refresh_token');
      return false;
    }
    return true;
  }

  /// Register the auth event listener; just call it once after [BootController] starts authentication.
  void initialize() {
    if (_initialized) {
      return;
    }
    _initialized = true;

    _authSubscription = eventBus.on<AuthEvent>().listen((event) {
      if (event is AuthLoginEvent) {
        start();
      } else if (event is AuthLogoutEvent || event is AuthSessionExpiredEvent) {
        stop();
      }
    });
  }

  /// (Re)starts the hourly refresh. A retry that is already waiting is left alone: it belongs to
  /// the same session.
  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(refreshInterval, (_) {
      unawaited(_tick());
    });
    _logger.info('Token auto-refresh started, interval ${refreshInterval.inHours} hour(s)');
  }

  /// Stops the hourly refresh and cancels any pending retry.
  void stop() {
    _timer?.cancel();
    _timer = null;
    _cancelRetry();
  }

  /// Starts retrying the refresh soon, e.g. after the refresh at app start failed temporarily.
  void scheduleRetry() {
    _retryAttempt = 0;
    _scheduleRetry();
  }

  /// Runs one refresh now (what the hourly timer and the retry timer trigger).
  @visibleForTesting
  Future<void> runRefreshOnce() => _tick();

  Future<void> _tick() async {
    if (_tickInProgress) {
      return;
    }

    if (!_canRefresh()) {
      return;
    }

    _tickInProgress = true;
    try {
      _logger.info('Token auto-refresh triggered...');
      TokenRefreshResult result;
      try {
        result = await _refresh();
      } catch (e) {
        // The refresh should never throw; if it does, treat it as a temporary failure.
        _logger.warning('Token auto-refresh error: $e');
        result = TokenRefreshResult.failedTemporarily;
      }
      switch (result) {
        case TokenRefreshResult.refreshed:
          _cancelRetry();
          _logger.info('Token auto-refresh succeeded');
        case TokenRefreshResult.failedTemporarily:
          _scheduleRetry();
        case TokenRefreshResult.sessionExpired:
          _cancelRetry();
      }
    } finally {
      _tickInProgress = false;
    }
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    final delay = _retryDelays[math.min(_retryAttempt, _retryDelays.length - 1)];
    _retryAttempt++;
    _logger.info('Token refresh failed temporarily, retrying in ${delay.inSeconds}s (attempt $_retryAttempt)');
    _retryTimer = Timer(delay, () {
      unawaited(_tick());
    });
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryAttempt = 0;
  }

  void dispose() {
    stop();
    _authSubscription?.cancel();
    _authSubscription = null;
    _initialized = false;
  }
}
