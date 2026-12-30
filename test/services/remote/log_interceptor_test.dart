import 'package:agentos_desktop/services/remote/interceptors/log_interceptor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

void main() {
  late Logger logger;
  late List<String> logged;
  late LogInterceptor interceptor;

  setUp(() {
    logger = Logger.detached('log-interceptor-test')..level = Level.ALL;
    logged = [];
    logger.onRecord.listen((record) => logged.add(record.message));
    interceptor = LogInterceptor(logger: logger);
  });

  RequestInfo requestTo(String path, {String method = 'GET'}) => RequestInfo(
    method: method,
    uri: Uri.parse('https://example.com$path'),
    headers: const {},
  );

  ResponseInfo responseWith(String body) => ResponseInfo(
    statusCode: 200,
    headers: const {},
    body: body,
    duration: const Duration(milliseconds: 5),
  );

  group('onResponse', () {
    test('logs the body of an ordinary response', () async {
      interceptor.onResponse(
        requestTo('/api/v1/users/current/benefit-cards'),
        responseWith('{"data":[{"cardId":"c1"}]}'),
      );
      await Future<void>.delayed(Duration.zero);

      expect(logged.single, contains('"cardId": "c1"'));
    });

    test('keeps a freshly issued API key out of the log', () async {
      interceptor.onResponse(
        requestTo('/api/v1/users/current/benefit-cards/c1/api-keys', method: 'POST'),
        responseWith('{"code":0,"data":"sk-super-secret"}'),
      );
      await Future<void>.delayed(Duration.zero);

      final message = logged.single;
      expect(message, isNot(contains('sk-super-secret')));
      expect(message, contains(LogInterceptor.redactedBodyPlaceholder));
      expect(message, contains('Status: 200'), reason: 'the rest is still logged');
    });

    test('redacts even when the body would be truncated', () async {
      interceptor = LogInterceptor(logger: logger, maxBodyLength: 5);
      interceptor.onResponse(
        requestTo('/api/v1/users/current/benefit-cards/c1/api-keys', method: 'POST'),
        responseWith('{"code":0,"data":"sk-super-secret"}'),
      );
      await Future<void>.delayed(Duration.zero);

      expect(logged.single, isNot(contains('sk-super')));
    });

    test('logs the key list, which only holds masked previews', () async {
      interceptor.onResponse(
        requestTo('/api/v1/users/current/benefit-cards/c1/api-keys'),
        responseWith('{"data":[{"id":"k1","maskedApiKey":"aos_mk_******9PYxOs"}]}'),
      );
      await Future<void>.delayed(Duration.zero);

      expect(logged.single, contains('aos_mk_******9PYxOs'));
      expect(logged.single, isNot(contains(LogInterceptor.redactedBodyPlaceholder)));
    });

    test('logs the response of changing a key as usual', () async {
      interceptor.onResponse(
        requestTo('/api/v1/users/current/benefit-cards/c1/api-keys/k1/name', method: 'PATCH'),
        responseWith('{"code":200,"data":null}'),
      );
      await Future<void>.delayed(Duration.zero);

      expect(logged.single, isNot(contains(LogInterceptor.redactedBodyPlaceholder)));
    });
  });
}
