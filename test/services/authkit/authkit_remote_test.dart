import 'dart:convert';

import 'package:agentos_api/agentos_api.dart' show AuthKitErrorCodes;
import 'package:agentos_desktop/services/authkit/authkit_models.dart';
import 'package:agentos_desktop/services/authkit/authkit_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('ServerAuthKitRemote', () {
    test('fetchRequest unwraps envelope and parses scope descriptions', () async {
      final remote = ServerAuthKitRemote(
        baseUrlProvider: () => 'https://auth.example.com/agentos-server',
        accessTokenProvider: () => 'desktop-token',
        client: MockClient((request) async {
          expect(
            request.url.toString(),
            'https://auth.example.com/agentos-server/api/v1/third/oauth2/app-authorization-requests/ar_1',
          );
          expect(request.headers['authorization'], 'Bearer desktop-token');

          return http.Response(
            jsonEncode({
              'code': 200,
              'msg': '操作成功',
              'data': {
                'requestId': 'ar_1',
                'clientId': 'third-web-app',
                'appName': 'Third App',
                'scopes': ['openid', 'profile'],
                'scopeDescriptions': {
                  'openid': '验证身份',
                },
                'expiresIn': 180,
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      final details = await remote.fetchRequest('ar_1');

      expect(details.clientId, 'third-web-app');
      expect(details.appName, 'Third App');
      expect(details.scopeDescriptions['openid'], '验证身份');
      expect(details.expiresAt, isNotNull);
    });

    test('submitDecision uses approved query parameter and callbackUri', () async {
      final remote = ServerAuthKitRemote(
        baseUrlProvider: () => 'https://auth.example.com/agentos-server/',
        accessTokenProvider: () => 'desktop-token',
        client: MockClient((request) async {
          expect(request.method, 'POST');
          expect(
            request.url.toString(),
            'https://auth.example.com/agentos-server/api/v1/third/oauth2/app-authorization-requests/ar_2/decision?approved=true',
          );
          expect(request.body, isEmpty);

          return http.Response(
            jsonEncode({
              'code': 200,
              'msg': '操作成功',
              'data': {
                'approved': true,
                'callbackUri':
                    'https://third.example.com/oauth/callback?code=abc&state=st',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      final submission = await remote.submitDecision(
        requestId: 'ar_2',
        approved: true,
      );

      expect(
        submission.callbackUrl,
        'https://third.example.com/oauth/callback?code=abc&state=st',
      );
    });

    test('listGrants unwraps envelope list', () async {
      final remote = ServerAuthKitRemote(
        baseUrlProvider: () => 'https://auth.example.com/agentos-server',
        accessTokenProvider: () => 'desktop-token',
        client: MockClient((request) async {
          expect(
            request.url.path,
            '/agentos-server/api/v1/third/oauth2/app-grants',
          );
          return http.Response(
            jsonEncode({
              'code': 200,
              'data': [
                {
                  'clientId': 'third-web-app',
                  'appName': 'Third App',
                  'bundleId': 'com.example.third',
                  'grantedAt': '2026-08-18T10:00:00Z',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      final grants = await remote.listGrants();

      expect(grants, hasLength(1));
      expect(grants.first.clientId, 'third-web-app');
      expect(grants.first.appName, 'Third App');
    });

    test('revokeGrant calls DELETE app-grants path', () async {
      final remote = ServerAuthKitRemote(
        baseUrlProvider: () => 'https://auth.example.com/agentos-server',
        accessTokenProvider: () => 'desktop-token',
        client: MockClient((request) async {
          expect(request.method, 'DELETE');
          expect(
            request.url.path,
            '/agentos-server/api/v1/third/oauth2/app-grants/third-web-app',
          );
          return http.Response(
            jsonEncode({'code': 200, 'data': null}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      await remote.revokeGrant('third-web-app');
    });

    test('maps 404 to authorization_not_found', () async {
      final remote = ServerAuthKitRemote(
        baseUrlProvider: () => 'https://auth.example.com/agentos-server',
        accessTokenProvider: () => 'desktop-token',
        client: MockClient((_) async => http.Response('not found', 404)),
      );

      expect(
        () => remote.fetchRequest('missing'),
        throwsA(
          predicate<AuthKitException>(
            (e) => e.code == AuthKitErrorCodes.authorizationNotFound,
          ),
        ),
      );
    });
  });
}
