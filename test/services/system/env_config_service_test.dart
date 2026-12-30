import 'package:agentos_desktop/services/system/env_config_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('validates Hub origins and requires HTTPS off loopback', () {
    expect(
      EnvConfigService.validateHubOrigin('http://127.0.0.1:8080').toString(),
      'http://127.0.0.1:8080',
    );
    expect(
      EnvConfigService.validateHubOrigin('https://HUB.EXAMPLE:443/').toString(),
      'https://hub.example',
    );
    expect(EnvConfigService.validateHubOrigin('http://hub.example'), isNull);
    expect(
      EnvConfigService.validateHubOrigin('https://user@hub.example'),
      isNull,
    );
    expect(
      EnvConfigService.validateHubOrigin('https://hub.example/v1'),
      isNull,
    );
  });
}
