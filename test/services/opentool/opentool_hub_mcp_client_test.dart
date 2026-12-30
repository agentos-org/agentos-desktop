import 'dart:convert';
import 'dart:typed_data';

import 'package:agentos_desktop/services/opentool/opentool_hub_client.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_mcp_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('loads the MCP catalog with optional search', () async {
    final transport = _RecordingClient(
      body: {
        'items': [
          {
            'namespace': 'microsoft',
            'name': 'learn',
            'title': 'Microsoft Learn',
            'description': {'en': 'Remote docs MCP', 'zh-CN': '远程文档 MCP'},
            'author': 'Microsoft',
            'sourceUrl':
                'https://learn.microsoft.com/en-us/training/support/mcp',
          },
        ],
      },
    );
    final client = OpenToolHubMcpClient(
      origin: Uri.parse('https://hub.example'),
      client: transport,
    );

    final result = await client.listMcps(query: 'learn');

    expect(transport.lastUri?.path, '/v1/mcp');
    expect(transport.lastUri?.queryParameters, {'q': 'learn'});
    expect(result.single.identity, 'microsoft/learn');
    expect(result.single.description.en, 'Remote docs MCP');
  });

  test('loads MCP detail with configs and connections', () async {
    final transport = _RecordingClient(
      body: {
        'namespace': 'microsoft',
        'name': 'playwright',
        'title': 'Playwright MCP',
        'description': {'en': 'stdio package'},
        'author': 'Microsoft',
        'sourceUrl': 'https://github.com/microsoft/playwright-mcp',
        'configRevision': 2,
        'packages': [
          {
            'registryType': 'npm',
            'identifier': '@playwright/mcp',
            'version': '0.0.84',
            'transport': {'type': 'stdio'},
            'auth': 'none',
            'instructionsUrl': 'https://github.com/microsoft/playwright-mcp',
          },
        ],
        'cursorConfigs': {'stdio': '{"mcpServers":{}}'},
      },
    );
    final client = OpenToolHubMcpClient(
      origin: Uri.parse('https://hub.example'),
      client: transport,
    );

    final mcp = await client.getMcp('microsoft', 'playwright');

    expect(transport.lastUri?.path, '/v1/mcp/microsoft/playwright');
    expect(mcp.configRevision, 2);
    expect(mcp.hasStdio, isTrue);
    expect(mcp.cursorConfigFor(kind: 'stdio'), isNotNull);
  });

  test('maps Hub MCP not found to OpenToolHubException', () async {
    final transport = _RecordingClient(
      statusCode: 404,
      body: {
        'error': {'code': 'MCP_NOT_FOUND', 'message': 'MCP entry not found'},
      },
    );
    final client = OpenToolHubMcpClient(
      origin: Uri.parse('https://hub.example'),
      client: transport,
    );

    await expectLater(
      client.getMcp('microsoft', 'missing'),
      throwsA(
        isA<OpenToolHubException>().having(
          (error) => error.code,
          'code',
          'MCP_NOT_FOUND',
        ),
      ),
    );
  });

  test('rejects invalid detail references before a request', () async {
    final transport = _RecordingClient(body: <String, Object>{});
    final client = OpenToolHubMcpClient(
      origin: Uri.parse('https://hub.example'),
      client: transport,
    );

    await expectLater(
      client.getMcp('../escape', 'learn'),
      throwsA(isA<OpenToolHubException>()),
    );
    expect(transport.lastUri, isNull);
  });
}

class _RecordingClient extends http.BaseClient {
  _RecordingClient({required this.body, this.statusCode = 200});

  final Object body;
  final int statusCode;
  Uri? lastUri;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    lastUri = request.url;
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(body)));
    return http.StreamedResponse(
      Stream.value(bytes),
      statusCode,
      headers: const {'content-type': 'application/json'},
    );
  }
}
