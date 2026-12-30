import 'dart:convert';

import 'package:agentos_desktop/services/opentool/opentool_hub_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('loads catalog with the supported query contract', () async {
    final transport = _RecordingClient({
      'items': [
        {
          'namespace': 'litevar',
          'name': 'file',
          'description': 'Files',
          'categories': ['io'],
          'recommendedVersion': '1.2.3',
        },
      ],
      'pagination': {'page': 2, 'pageSize': 10, 'total': 11},
    });
    final client = OpenToolHubClient(
      origin: Uri.parse('http://127.0.0.1:8080'),
      client: transport,
    );

    final result = await client.listTools(
      query: 'file',
      category: 'io',
      os: 'macos',
      arch: 'arm64',
      page: 2,
      pageSize: 10,
    );

    expect(transport.uri?.path, '/v1/tools');
    expect(transport.uri?.queryParameters, {
      'q': 'file',
      'category': 'io',
      'os': 'macos',
      'arch': 'arm64',
      'page': '2',
      'pageSize': '10',
    });
    expect(result.items.single.identity, 'litevar/file');
    expect(result.items.single.latestVersion, '1.2.3');
    expect(result.items.single.category, 'io');
  });

  test('loads the localized category taxonomy in display order', () async {
    final transport = _RecordingClient({
      'items': [
        {
          'slug': 'productivity',
          'name': '效率与协作',
          'description': '任务与协作',
          'sortOrder': 70,
        },
        {
          'slug': 'developer-tools',
          'name': '开发工具',
          'description': '开发自动化',
          'sortOrder': 10,
        },
      ],
    });
    final client = OpenToolHubClient(
      origin: Uri.parse('http://127.0.0.1:8080'),
      client: transport,
    );

    final result = await client.listCategories(locale: 'zh-CN');

    expect(transport.uri?.path, '/v1/categories');
    expect(transport.uri?.queryParameters, {'locale': 'zh-CN'});
    expect(result.map((category) => category.slug), [
      'developer-tools',
      'productivity',
    ]);
    expect(result.first.name, '开发工具');
  });

  test('rejects invalid detail references before a request', () async {
    final transport = _RecordingClient(<String, Object>{});
    final client = OpenToolHubClient(
      origin: Uri.parse('http://127.0.0.1:8080'),
      client: transport,
    );
    await expectLater(
      client.getTool('../escape', 'file'),
      throwsA(isA<OpenToolHubException>()),
    );
    expect(transport.uri, isNull);
  });

  test('keeps artifact digests used to identify local Hub versions', () async {
    final transport = _RecordingClient({
      'registry': 'https://hub.example/',
      'namespace': 'litevar',
      'name': 'file',
      'versions': [
        {
          'version': '1.2.3',
          'status': 'published',
          'releaseNotes': 'Safer file handling',
          'artifacts': [
            {
              'digest': 'sha256:mac',
              'os': 'macos',
              'arch': 'arm64',
              'abi': 'native',
            },
            {'artifactDigest': 'sha256:windows'},
          ],
        },
      ],
    });
    final client = OpenToolHubClient(
      origin: Uri.parse('https://hub.example'),
      client: transport,
    );

    final result = await client.getTool('litevar', 'file');

    expect(result.registry, 'https://hub.example/');
    expect(result.artifactDigestsFor('1.2.3'), {
      'sha256:mac',
      'sha256:windows',
    });
    final version = result.versionFor('1.2.3')!;
    expect(version.isPublished, isTrue);
    expect(version.releaseNotes, 'Safer file handling');
    expect(version.platforms.single.label, 'macos/arm64/native');
  });
}

class _RecordingClient extends http.BaseClient {
  _RecordingClient(this.body);

  final Object body;
  Uri? uri;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    uri = request.url;
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}
