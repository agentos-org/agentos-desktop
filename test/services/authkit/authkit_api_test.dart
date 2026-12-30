import 'package:agentos_desktop/services/authkit/authkit_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AuthKitApi.parsePayload', () {
    test('unwraps AgentOS envelope and returns data', () {
      final payload = AuthKitApi.parsePayload({
        'code': 200,
        'msg': '操作成功',
        'data': {
          'requestId': 'ar_1',
          'clientId': 'third-web-app',
        },
      });

      expect(payload['requestId'], 'ar_1');
      expect(payload['clientId'], 'third-web-app');
    });

    test('throws when business code is not success', () {
      expect(
        () => AuthKitApi.parsePayload({
          'code': 500,
          'msg': '内部错误',
          'data': null,
        }),
        throwsA(isA<AuthKitApiException>()),
      );
    });

    test('returns root json when envelope is disabled', () {
      final payload = AuthKitApi.parsePayload(
        {'requestId': 'ar_flat'},
        unwrapEnvelope: false,
      );

      expect(payload['requestId'], 'ar_flat');
    });
  });

  group('AuthKitApi paths', () {
    test('uses third-party oauth prefix', () {
      expect(
        AuthKitApi.requestPath('ar_abc'),
        'api/v1/third/oauth2/app-authorization-requests/ar_abc',
      );
      expect(
        AuthKitApi.decisionPath('ar_abc', approved: true),
        'api/v1/third/oauth2/app-authorization-requests/ar_abc/decision?approved=true',
      );
    });
  });
}
