import 'dart:async';
import 'dart:convert';

import 'package:agentos_auth/agentos_auth.dart';
import 'package:agentos_desktop/kernel/event/event_bus.dart';
import 'package:agentos_desktop/kernel/event/events.dart';
import 'package:agentos_desktop/services/remote/model/base_response.dart';
import 'package:agentos_desktop/services/remote/remote_api_exception.dart';
import 'package:agentos_desktop/services/remote/remote_api_service.dart';
import 'package:agentos_desktop/services/remote/token_refresh_result.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// [AuthClient] whose token refresh is scripted by the test; nothing touches disk or network.
class _FakeAuthClient extends AuthClient {
  _FakeAuthClient();

  AuthToken? token = AuthToken(accessToken: 'access-1', refreshToken: 'refresh-1');
  String? address = 'https://example.test';

  /// Error thrown by the next refresh, when set.
  Object? refreshError;

  /// When set, a refresh waits for it before finishing.
  Completer<void>? refreshGate;

  int refreshCalls = 0;

  @override
  AuthToken? get currentToken => token;

  @override
  String? get currentServerAddress => address;

  @override
  bool get isAuthenticated => token != null && address != null;

  @override
  Future<AuthToken> refreshToken({OAuthConfig config = const OAuthConfig()}) async {
    refreshCalls++;
    final gate = refreshGate;
    if (gate != null) await gate.future;
    final error = refreshError;
    if (error != null) throw error;
    final next = AuthToken(
      accessToken: 'access-${refreshCalls + 1}',
      refreshToken: 'refresh-${refreshCalls + 1}',
    );
    token = next;
    return next;
  }
}

/// Server double: 401 for the first access token, 200 once a refreshed token is sent.
class _Server {
  _Server({this.alwaysUnauthorized = false});

  /// Answers 401 whatever token is sent (a server that rejects even a fresh token).
  final bool alwaysUnauthorized;

  final authorizations = <String?>[];

  Future<http.Response> handle(http.Request request) async {
    final authorization = request.headers['authorization'];
    authorizations.add(authorization);
    if (alwaysUnauthorized || authorization == 'Bearer access-1') {
      return http.Response('{"code":401,"msg":"expired"}', 401);
    }
    return http.Response(
      jsonEncode({'code': 200, 'msg': 'ok', 'data': 'pong'}),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

Future<BaseResponse> _ping(_Server server) {
  return http.runWithClient(
    () => RemoteApiService.instance.get<String>('/ping'),
    () => MockClient(server.handle),
  );
}

void main() {
  late _FakeAuthClient client;
  late List<AuthEvent> events;
  late StreamSubscription<AuthEvent> subscription;

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() {
    client = _FakeAuthClient();
    RemoteApiService.instance.setAuthClient(client);
    events = [];
    subscription = eventBus.on<AuthEvent>().listen(events.add);
  });

  tearDown(() async {
    await subscription.cancel();
    RemoteApiService.instance.clearAuthClient();
  });

  group('401 handling', () {
    test('refreshes the token and retries the request', () async {
      final server = _Server();

      final response = await _ping(server);
      await settle();

      expect(response.data, 'pong');
      expect(client.refreshCalls, 1);
      expect(server.authorizations, ['Bearer access-1', 'Bearer access-2']);
      expect(events.whereType<AuthTokenRefreshedEvent>(), hasLength(1));
      expect(events.whereType<AuthSessionExpiredEvent>(), isEmpty);
    });

    test('a temporary refresh failure keeps the session and says so', () async {
      client.refreshError = const AuthException(
        'Failed host lookup',
        type: AuthErrorType.network,
      );

      await expectLater(
        _ping(_Server()),
        throwsA(
          isA<RemoteApiException>().having(
            (e) => isAuthenticationFailure(e),
            'is an authentication failure',
            isFalse,
          ),
        ),
      );
      await settle();

      expect(RemoteApiService.instance.authClient, same(client));
      expect(RemoteApiService.instance.isAuthenticated, isTrue);
      expect(events.whereType<AuthSessionExpiredEvent>(), isEmpty);
    });

    test('an unexpected refresh error is treated as temporary', () async {
      client.refreshError = StateError('boom');

      await expectLater(_ping(_Server()), throwsA(isA<RemoteApiException>()));
      await settle();

      expect(RemoteApiService.instance.isAuthenticated, isTrue);
      expect(events.whereType<AuthSessionExpiredEvent>(), isEmpty);
    });

    test('a later request recovers once the network is back', () async {
      client.refreshError = const AuthException('offline', type: AuthErrorType.network);
      await expectLater(_ping(_Server()), throwsA(isA<RemoteApiException>()));

      client.refreshError = null;
      final response = await _ping(_Server());

      expect(response.data, 'pong');
      expect(RemoteApiService.instance.isAuthenticated, isTrue);
    });

    test('a refresh token the server rejects ends the session', () async {
      client.refreshError = const AuthException(
        'invalid_grant',
        type: AuthErrorType.rejected,
        statusCode: 400,
        oauthError: 'invalid_grant',
      );

      await expectLater(
        _ping(_Server()),
        throwsA(
          isA<RemoteAuthException>().having(
            (e) => e.reason,
            'reason',
            RemoteAuthFailure.sessionExpired,
          ),
        ),
      );
      await settle();

      expect(RemoteApiService.instance.authClient, isNull);
      expect(RemoteApiService.instance.isAuthenticated, isFalse);
      expect(events.whereType<AuthSessionExpiredEvent>(), hasLength(1));
    });

    test('having no session to refresh ends the session too', () async {
      client.refreshError = const AuthException(
        'no refresh token',
        type: AuthErrorType.noSession,
      );

      await expectLater(_ping(_Server()), throwsA(isA<RemoteAuthException>()));
      await settle();

      expect(RemoteApiService.instance.isAuthenticated, isFalse);
      expect(events.whereType<AuthSessionExpiredEvent>(), hasLength(1));
    });

    test('still 401 after a refresh is an authentication failure', () async {
      await expectLater(
        _ping(_Server(alwaysUnauthorized: true)),
        throwsA(
          isA<RemoteAuthException>().having(
            (e) => e.reason,
            'reason',
            RemoteAuthFailure.unauthorized,
          ),
        ),
      );
      await settle();

      // The login itself is not discarded: the refresh worked.
      expect(RemoteApiService.instance.authClient, same(client));
      expect(events.whereType<AuthSessionExpiredEvent>(), isEmpty);
    });

    test('requests that fail together share a single refresh', () async {
      client.refreshGate = Completer<void>();
      final server = _Server();

      final first = _ping(server);
      final second = _ping(server);
      // Let both requests receive their 401 before the refresh may finish.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(client.refreshCalls, 1);
      client.refreshGate!.complete();

      expect((await first).data, 'pong');
      expect((await second).data, 'pong');
      expect(client.refreshCalls, 1);
    });
  });

  group('without a login', () {
    setUp(() => RemoteApiService.instance.clearAuthClient());

    test('apiBaseUrl reports that nobody is signed in', () {
      expect(
        () => RemoteApiService.instance.apiBaseUrl,
        throwsA(
          isA<RemoteAuthException>().having(
            (e) => e.reason,
            'reason',
            RemoteAuthFailure.notAuthenticated,
          ),
        ),
      );
    });

    test('requests fail as authentication failures', () async {
      await expectLater(
        _ping(_Server()),
        throwsA(predicate((e) => isAuthenticationFailure(e as Object))),
      );
    });

    test('refreshing without a session reports it as expired', () async {
      expect(
        await RemoteApiService.instance.refreshAccessToken(),
        TokenRefreshResult.sessionExpired,
      );
    });
  });

  test('a client without a token does not count as authenticated', () {
    client.token = null;

    expect(RemoteApiService.instance.isAuthenticated, isFalse);
  });
}
