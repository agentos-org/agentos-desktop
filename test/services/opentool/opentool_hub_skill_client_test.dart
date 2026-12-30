import 'dart:convert';
import 'dart:typed_data';

import 'package:agentos_desktop/services/opentool/opentool_hub_client.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_skill_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('loads the skill catalog with optional search', () async {
    final transport = _RecordingClient(
      body: {
        'items': [
          {
            'namespace': 'opentool',
            'name': 'hub-release-check',
            'title': 'Hub Release Check',
            'description': {'en': 'Release checks', 'zh-CN': '发布检查'},
            'author': 'OpenTool',
            'sourceUrl': 'https://example.com/skill',
          },
        ],
      },
    );
    final client = OpenToolHubSkillClient(
      origin: Uri.parse('https://hub.example'),
      client: transport,
    );

    final result = await client.listSkills(query: 'release');

    expect(transport.lastUri?.path, '/v1/skills');
    expect(transport.lastUri?.queryParameters, {'q': 'release'});
    expect(result.single.identity, 'opentool/hub-release-check');
    expect(result.single.description.en, 'Release checks');
    expect(result.single.description.zhCn, '发布检查');
  });

  test('loads skill detail with versions and install metadata', () async {
    final transport = _RecordingClient(
      body: {
        'namespace': 'opentool',
        'name': 'hub-release-check',
        'title': 'Hub Release Check',
        'description': {'en': 'Release checks'},
        'skillName': 'hub-release-check',
        'versions': [
          {
            'version': '1.0.0',
            'sha256': 'abc123',
            'source': {
              'url': 'https://example.com',
              'license': 'MIT',
              'version': '1.0.0',
            },
            'markdown': '# Skill',
            'hasScripts': true,
            'compatibility': 'cursor',
            'downloadUrl':
                '/v1/skills/opentool/hub-release-check/versions/1.0.0/download',
            'installCommand': "npx skills@1.7.6 add 'https://hub.example/...'",
            'installArgv': [
              'npx',
              'skills@1.7.6',
              'add',
              'https://hub.example/download',
              '--agent',
              'cursor',
              '--skill',
              'hub-release-check',
              '--copy',
              '--yes',
            ],
            'installVerification': {
              'lastVerifiedAt': '2026-01-01T00:00:00Z',
              'cursorVersion': '2.0.0',
              'platform': 'windows',
              'installerVersion': '1.7.6',
              'nonInteractiveArgs': ['--yes'],
            },
          },
        ],
      },
    );
    final client = OpenToolHubSkillClient(
      origin: Uri.parse('https://hub.example'),
      client: transport,
    );

    final skill = await client.getSkill('opentool', 'hub-release-check');

    expect(transport.lastUri?.path, '/v1/skills/opentool/hub-release-check');
    expect(skill.skillName, 'hub-release-check');
    final release = skill.versions.single;
    expect(release.hasScripts, isTrue);
    expect(release.hasInstallArgv, isTrue);
    expect(release.installArgv.last, '--yes');
    expect(release.installVerification?.nonInteractiveArgs, ['--yes']);
  });

  test('downloads skill zip bytes from a hub-relative path', () async {
    final transport = _RecordingClient(
      body: Uint8List.fromList([0x50, 0x4b, 0x03, 0x04]),
      contentType: 'application/zip',
    );
    final client = OpenToolHubSkillClient(
      origin: Uri.parse('https://hub.example'),
      client: transport,
    );

    final bytes = await client.downloadSkill(
      '/v1/skills/opentool/hub-release-check/versions/1.0.0/download',
    );

    expect(
      transport.lastUri?.toString(),
      'https://hub.example/v1/skills/opentool/hub-release-check/versions/1.0.0/download',
    );
    expect(bytes, [0x50, 0x4b, 0x03, 0x04]);
  });

  test('rejects invalid detail references before a request', () async {
    final transport = _RecordingClient(body: <String, Object>{});
    final client = OpenToolHubSkillClient(
      origin: Uri.parse('https://hub.example'),
      client: transport,
    );

    await expectLater(
      client.getSkill('../escape', 'hub-release-check'),
      throwsA(isA<OpenToolHubException>()),
    );
    expect(transport.lastUri, isNull);
  });
}

class _RecordingClient extends http.BaseClient {
  _RecordingClient({required this.body, this.contentType = 'application/json'});

  final Object body;
  final String contentType;
  Uri? lastUri;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    lastUri = request.url;
    final bytes = body is Uint8List
        ? body as Uint8List
        : Uint8List.fromList(utf8.encode(jsonEncode(body)));
    return http.StreamedResponse(
      Stream.value(bytes),
      200,
      headers: {'content-type': contentType},
    );
  }
}
