import 'package:agentos_desktop/services/mcp/mcp_probe_result.dart';
import 'package:agentos_desktop/services/mcp/mcp_supervisor.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_mcp_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    McpSupervisor.debugProbeOverride = null;
  });

  test('buildNpxInstallArgv uses single @ version arg', () {
    const pkg = OpenToolHubMcpPackage(
      identifier: '@playwright/mcp',
      version: '1.0.0',
      args: ['--headless'],
    );
    expect(McpSupervisor.buildNpxInstallArgv(pkg), [
      'npx',
      '-y',
      '@playwright/mcp@1.0.0',
      '--headless',
    ]);
  });

  test('probe uses debug override without IO', () async {
    McpSupervisor.debugProbeOverride =
        ({required record, required hubDetail}) async {
          return const McpProbeResult.connected(toolNames: ['alpha', 'beta']);
        };
    final supervisor = McpSupervisor();
    final result = await supervisor.probe(
      instance: const McpHubInstanceRecord(
        id: 'microsoft--learn--http',
        hubRef: 'microsoft/learn',
        connectionKind: 'http',
        configRevision: 1,
      ),
      hubDetail: const OpenToolHubMcp(
        namespace: 'microsoft',
        name: 'learn',
        title: 'Learn',
        description: OpenToolHubMcpDescription(),
      ),
    );
    expect(result.toolNames, ['alpha', 'beta']);
  });
}
