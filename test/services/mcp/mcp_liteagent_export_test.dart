import 'package:agentos_desktop/apps/liteagent/models/agent_model.dart';
import 'package:agentos_desktop/services/mcp/mcp_instance_registry.dart';
import 'package:agentos_desktop/services/mcp/mcp_liteagent_export.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_mcp_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('buildOpenSpec stdio uses Hub cursor snippet without secrets', () {
    const hub = OpenToolHubMcp(
      namespace: 'microsoft',
      name: 'playwright',
      title: 'Playwright',
      description: OpenToolHubMcpDescription(),
      cursorConfigs: OpenToolHubMcpConfigSnippets(
        stdio: '{"mcpServers":{"pw":{"command":"npx","args":["-y","pkg"],"env":{"KEY":"\${env:KEY}"}}}}',
      ),
      packages: [
        OpenToolHubMcpPackage(identifier: '@playwright/mcp', version: '1.0.0'),
      ],
    );
    const instance = McpHubInstance(
      id: 'microsoft--playwright--stdio',
      hubRef: 'microsoft/playwright',
      connectionKind: 'stdio',
      configRevision: 1,
    );
    final spec = McpLiteAgentExport.buildOpenSpec(
      hubDetail: hub,
      instance: instance,
    );
    expect(spec, isNotNull);
    expect(spec!.protocol, Protocol.mcpStdio);
    expect(spec.openSpec, contains(r'${env:KEY}'));
    expect(
      McpLiteAgentExport.openSpecLeaksSecretValues(
        config: spec,
        secretValues: ['super-secret-value'],
      ),
      isFalse,
    );
    final leaky = OpenSpecConfig(
      openSpec: '{"token":"leaked-secret-value"}',
      protocol: Protocol.mcpStdio,
    );
    expect(
      McpLiteAgentExport.openSpecLeaksSecretValues(
        config: leaky,
        secretValues: ['leaked-secret-value'],
      ),
      isTrue,
    );
  });

  test('buildOpenSpec http sets serverUrl and name only', () {
    const hub = OpenToolHubMcp(
      namespace: 'microsoft',
      name: 'learn',
      title: 'Learn',
      description: OpenToolHubMcpDescription(),
      remotes: [
        OpenToolHubMcpRemote(
          type: 'streamable-http',
          url: 'https://learn.microsoft.com/api/mcp',
          auth: 'none',
        ),
      ],
    );
    const instance = McpHubInstance(
      id: 'microsoft--learn--http',
      hubRef: 'microsoft/learn',
      connectionKind: 'http',
      configRevision: 1,
    );
    final spec = McpLiteAgentExport.buildOpenSpec(
      hubDetail: hub,
      instance: instance,
    );
    expect(spec!.protocol, Protocol.mcpHttp);
    expect(spec.serverUrl, 'https://learn.microsoft.com/api/mcp');
    expect(spec.openSpec, '{"name":"microsoft/learn"}');
    expect(spec.apiKey, isNull);
  });
}
