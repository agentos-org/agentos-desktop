import 'package:agentos_desktop/services/opentool/opentool_hub_mcp_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses Microsoft Learn remote MCP detail', () {
    final entry = OpenToolHubMcp.fromJson({
      'namespace': 'microsoft',
      'name': 'learn',
      'title': 'Microsoft Learn',
      'description': {
        'en':
            'Search Microsoft Learn documentation through a remote MCP server.',
        'zh-CN': '通过远程 MCP 服务查询微软官方文档。',
      },
      'author': 'Microsoft',
      'sourceUrl': 'https://learn.microsoft.com/en-us/training/support/mcp',
      'configRevision': 1,
      'remotes': [
        {
          'type': 'streamable-http',
          'url': 'https://learn.microsoft.com/api/mcp',
          'auth': 'none',
          'instructionsUrl':
              'https://learn.microsoft.com/en-us/training/support/mcp',
          'verification': {
            'lastVerifiedAt': '2026-11-09T08:28:35Z',
            'cursorVersion': '3.23.23',
            'platform': 'macOS 26.7 arm64',
            'session': 'local',
            'revision': 1,
            'result': 'Discovered 3 tools',
            'configSha256': 'ddbfb8ebb9db27e1129e3c7ef477be140daf1862bc8fe0f811e16ec9aa231ae4',
          },
        },
      ],
      'cursorConfigs': {
        'http': '{"mcpServers":{"microsoft/learn":{"url":"https://learn.microsoft.com/api/mcp"}}}',
      },
    });

    expect(entry.identity, 'microsoft/learn');
    expect(entry.description.localized(useZhCn: true), contains('微软'));
    expect(entry.configRevision, 1);
    expect(entry.hasHttp, isTrue);
    expect(entry.hasStdio, isFalse);
    expect(entry.httpRemote?.auth, 'none');
    expect(entry.httpRemote?.verification?.revision, 1);
    expect(entry.cursorConfigFor(kind: 'http'), isNotNull);
    expect(entry.codexConfigs.isEmpty, isTrue);
  });

  test('parses Playwright stdio package with args and npm launch arg', () {
    final entry = OpenToolHubMcp.fromJson({
      'namespace': 'microsoft',
      'name': 'playwright',
      'title': 'Playwright MCP',
      'description': {
        'en': 'Run Playwright browser tools',
        'zh-CN': 'Playwright',
      },
      'author': 'Microsoft',
      'sourceUrl': 'https://github.com/microsoft/playwright-mcp',
      'configRevision': 1,
      'packages': [
        {
          'registryType': 'npm',
          'identifier': '@playwright/mcp',
          'version': '0.0.84',
          'transport': {'type': 'stdio'},
          'args': ['--headless', '--isolated'],
          'nodeVersion': '>=18',
          'auth': 'none',
          'instructionsUrl': 'https://github.com/microsoft/playwright-mcp',
        },
      ],
      'cursorConfigs': {'stdio': '{"mcpServers":{"playwright":{}}}'},
      'codexConfigs': {
        'stdio':
            '[mcp_servers."microsoft--playwright--stdio"]\ncommand = "npx"',
      },
    });

    final pkg = entry.stdioPackage!;
    expect(pkg.npmLaunchArg, '@playwright/mcp@0.0.84');
    expect(pkg.args, ['--headless', '--isolated']);
    expect(entry.cursorConfigFor(kind: 'stdio'), isNotNull);
    expect(entry.codexConfigFor(kind: 'stdio'), contains('npx'));
  });

  test('filters invalid list items', () {
    final list = OpenToolHubMcpList.fromJson({
      'items': [
        {
          'namespace': 'microsoft',
          'name': 'learn',
          'title': 'Learn',
          'description': {'en': 'EN', 'zh-CN': '中文'},
        },
        {'namespace': '', 'name': 'skip', 'title': 'x', 'description': {}},
      ],
    });

    expect(list.items, hasLength(1));
    expect(list.items.single.name, 'learn');
  });
}
