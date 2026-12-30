import 'dart:async';

import 'package:agentos_desktop/services/remote/token_refresh_result.dart';
import 'package:agentos_desktop/services/system/auth_token_refresh_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Short retry delays so the tests can use real timers.
const _delays = [Duration(milliseconds: 20), Duration(milliseconds: 60)];

/// Waits until [condition] holds, failing the test after [timeout].
Future<void> _until(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('condition not met in $timeout');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late AuthTokenRefreshService service;
  late List<TokenRefreshResult> script;
  late List<DateTime> attempts;
  var canRefresh = true;

  /// Refresh double: plays [script] in order, then keeps succeeding.
  Future<TokenRefreshResult> refresh() async {
    attempts.add(DateTime.now());
    return script.isEmpty ? TokenRefreshResult.refreshed : script.removeAt(0);
  }

  setUp(() {
    attempts = [];
    script = [];
    canRefresh = true;
    service = AuthTokenRefreshService.forTesting(
      refresh: refresh,
      canRefresh: () => canRefresh,
      retryDelays: _delays,
    );
  });

  tearDown(() => service.dispose());

  test('a successful refresh schedules nothing', () async {
    await service.runRefreshOnce();

    expect(attempts, hasLength(1));
    expect(service.hasPendingRetry, isFalse);
  });

  test('a temporary failure is retried until it succeeds', () async {
    script = [
      TokenRefreshResult.failedTemporarily,
      TokenRefreshResult.failedTemporarily,
      TokenRefreshResult.refreshed,
    ];

    await service.runRefreshOnce();
    expect(service.hasPendingRetry, isTrue);

    await _until(() => attempts.length == 3);
    await _until(() => !service.hasPendingRetry);

    // The retry delay grows: the second gap is the longer one.
    final firstGap = attempts[1].difference(attempts[0]);
    final secondGap = attempts[2].difference(attempts[1]);
    expect(firstGap, greaterThanOrEqualTo(_delays[0]));
    expect(secondGap, greaterThanOrEqualTo(_delays[1]));

    // Nothing is left over once it worked.
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(attempts, hasLength(3));
  });

  test('the last delay repeats while the failure goes on', () async {
    script = List.filled(4, TokenRefreshResult.failedTemporarily);

    await service.runRefreshOnce();
    await _until(() => attempts.length == 5);

    final gaps = [
      for (var i = 1; i < attempts.length; i++)
        attempts[i].difference(attempts[i - 1]),
    ];
    expect(gaps[0], greaterThanOrEqualTo(_delays[0]));
    for (final gap in gaps.skip(1)) {
      expect(gap, greaterThanOrEqualTo(_delays[1]));
    }
  });

  test('an expired session is not retried', () async {
    script = [TokenRefreshResult.sessionExpired];

    await service.runRefreshOnce();
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(attempts, hasLength(1));
    expect(service.hasPendingRetry, isFalse);
  });

  test('a refresh that throws is treated as a temporary failure', () async {
    var calls = 0;
    service.dispose();
    service = AuthTokenRefreshService.forTesting(
      refresh: () async {
        calls++;
        if (calls == 1) throw StateError('unexpected');
        return TokenRefreshResult.refreshed;
      },
      retryDelays: _delays,
    );

    await service.runRefreshOnce();
    expect(service.hasPendingRetry, isTrue);

    await _until(() => calls == 2);
  });

  test('nothing happens when there is no session to refresh', () async {
    canRefresh = false;

    await service.runRefreshOnce();

    expect(attempts, isEmpty);
    expect(service.hasPendingRetry, isFalse);
  });

  test('stop cancels a pending retry', () async {
    script = [TokenRefreshResult.failedTemporarily];
    await service.runRefreshOnce();
    expect(service.hasPendingRetry, isTrue);

    service.stop();
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(service.hasPendingRetry, isFalse);
    expect(attempts, hasLength(1));
  });

  test('scheduleRetry starts the retry cycle on its own', () async {
    service.scheduleRetry();
    expect(service.hasPendingRetry, isTrue);
    expect(attempts, isEmpty);

    await _until(() => attempts.length == 1);
    expect(service.hasPendingRetry, isFalse);
  });

  test('start keeps a retry that is already waiting', () async {
    script = [TokenRefreshResult.failedTemporarily];
    await service.runRefreshOnce();

    service.start();

    expect(service.isRunning, isTrue);
    expect(service.hasPendingRetry, isTrue);
    await _until(() => attempts.length == 2);
  });

  test('a refresh already in progress is not started twice', () async {
    final gate = Completer<TokenRefreshResult>();
    var calls = 0;
    service.dispose();
    service = AuthTokenRefreshService.forTesting(
      refresh: () {
        calls++;
        return gate.future;
      },
      retryDelays: _delays,
    );

    final first = service.runRefreshOnce();
    final second = service.runRefreshOnce();
    gate.complete(TokenRefreshResult.refreshed);
    await Future.wait([first, second]);

    expect(calls, 1);
  });
}
