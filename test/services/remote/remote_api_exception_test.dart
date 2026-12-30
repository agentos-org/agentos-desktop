import 'package:agentos_desktop/services/remote/remote_api_exception.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RemoteApiException', () {
    test('parses msg and code from the server error envelope', () {
      final error = RemoteApiException.fromResponseBody(
        httpStatus: 404,
        decodedBody: {'code': 404, 'msg': ' Not found '},
        fallbackMessage: 'fallback',
      );
      expect(error.httpStatus, 404);
      expect(error.code, 404);
      expect(error.message, 'Not found');
      expect(error.isNotFound, isTrue);
      expect(error.toString(), 'Not found');
    });

    test('accepts the legacy message field and numeric codes', () {
      final error = RemoteApiException.fromResponseBody(
        httpStatus: 500,
        decodedBody: {'code': 500.0, 'message': 'boom'},
        fallbackMessage: 'fallback',
      );
      expect(error.code, 500);
      expect(error.message, 'boom');
      expect(error.isNotFound, isFalse);
    });

    test('falls back when the body is not a usable envelope', () {
      for (final body in <Object?>[null, 'text', [1], {'msg': '  '}]) {
        final error = RemoteApiException.fromResponseBody(
          httpStatus: 502,
          decodedBody: body,
          fallbackMessage: 'fallback',
        );
        expect(error.message, 'fallback');
        expect(error.code, isNull);
      }
    });

    test('describeRemoteError strips the Exception prefix', () {
      expect(describeRemoteError(const RemoteApiException(message: 'clean')), 'clean');
      expect(describeRemoteError(Exception('plain')), 'plain');
      expect(describeRemoteError(StateError('state')), 'Bad state: state');
    });
  });

  group('RemoteAuthException', () {
    test('carries the reason and shows only its message', () {
      const error = RemoteAuthException(
        RemoteAuthFailure.sessionExpired,
        'Session expired',
      );

      expect(error.reason, RemoteAuthFailure.sessionExpired);
      expect(error.toString(), 'Session expired');
      expect(describeRemoteError(error), 'Session expired');
    });

    test('only a missing or lost login counts as an authentication failure', () {
      for (final reason in RemoteAuthFailure.values) {
        expect(
          isAuthenticationFailure(RemoteAuthException(reason, 'x')),
          isTrue,
          reason: '$reason',
        );
      }

      // Ordinary request failures must not be mistaken for a lost login.
      expect(isAuthenticationFailure(const RemoteApiException(message: 'x')), isFalse);
      expect(
        isAuthenticationFailure(const RemoteApiException(httpStatus: 500, message: 'x')),
        isFalse,
      );
      expect(isAuthenticationFailure(Exception('offline')), isFalse);
      expect(isAuthenticationFailure(StateError('x')), isFalse);
    });
  });
}
