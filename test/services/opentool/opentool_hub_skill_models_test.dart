import 'package:agentos_desktop/services/opentool/opentool_hub_skill_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses localized descriptions and version install metadata', () {
    final skill = OpenToolHubSkill.fromJson({
      'namespace': 'opentool',
      'name': 'hub-release-check',
      'title': 'Hub Release Check',
      'description': {'en': 'EN', 'zh-CN': '中文'},
      'skillName': 'hub-release-check',
      'versions': [
        {
          'version': '1.0.0',
          'sha256': 'abc',
          'source': {
            'url': 'https://example.com',
            'license': 'MIT',
            'version': '1.0.0',
          },
          'markdown': '# Hello',
          'downloadUrl':
              '/v1/skills/opentool/hub-release-check/versions/1.0.0/download',
          'installCommand': "npx skills@1.7.6 add 'https://hub.example/'",
          'installArgv': [
            'npx',
            'skills@1.7.6',
            'add',
            'https://hub.example/',
            '--yes',
          ],
        },
      ],
    });

    expect(skill.description.localized(useZhCn: true), '中文');
    expect(skill.description.localized(useZhCn: false), 'EN');
    final release = skill.versions.single;
    expect(release.hasInstallArgv, isTrue);
    expect(release.installCommand, isNotEmpty);
  });

  test('treats missing installArgv as no one-click install', () {
    final skill = OpenToolHubSkill.fromJson({
      'namespace': 'opentool',
      'name': 'demo',
      'title': 'Demo',
      'description': {'en': ''},
      'skillName': 'demo',
      'versions': [
        {
          'version': '1.0.0',
          'sha256': 'abc',
          'source': {},
          'downloadUrl': '/download',
          'installCommand': "npx skills@1.7.6 add 'https://hub.example/'",
        },
      ],
    });

    final release = skill.versions.single;
    expect(release.hasInstallArgv, isFalse);
    expect(release.installCommand, isNotEmpty);
    expect(release.downloadUrl, isNotEmpty);
  });

  test('omits install commands when Hub provides no verification', () {
    final skill = OpenToolHubSkill.fromJson({
      'namespace': 'opentool',
      'name': 'demo',
      'title': 'Demo',
      'description': {'en': ''},
      'skillName': 'demo',
      'versions': [
        {
          'version': '1.0.0',
          'sha256': 'abc',
          'source': {},
          'downloadUrl': '/download',
        },
      ],
    });

    final release = skill.versions.single;
    expect(release.installCommand, isEmpty);
    expect(release.hasInstallArgv, isFalse);
  });
}
