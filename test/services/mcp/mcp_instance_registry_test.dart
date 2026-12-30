import 'dart:convert';
import 'dart:io';

import 'package:agentos_desktop/services/mcp/mcp_instance_registry.dart';
import 'package:agentos_desktop/services/mcp/mcp_instance_secrets.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_mcp_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('persists instance metadata without secret values in JSON', () async {
    final tempDir = await Directory.systemTemp.createTemp('mcp-registry');
    addTearDown(() async {
      McpInstanceRegistry.settingsPathOverride = null;
      await tempDir.delete(recursive: true);
    });
    McpInstanceRegistry.settingsPathOverride =
        '${tempDir.path}${Platform.pathSeparator}opentool_settings.json';

    final backend = McpInstanceSecretsMemoryBackend();
    McpInstanceSecrets.backendOverride = backend;

    await McpInstanceSecrets.write(
      instanceId: 'microsoft--learn--http',
      secretName: 'LEARN_API_KEY',
      value: 'super-secret',
    );

    await McpInstanceRegistry.upsert(
      hubRef: 'microsoft/learn',
      connectionKind: 'http',
      configRevision: 2,
      secretNames: const ['LEARN_API_KEY'],
    );

    final raw = await File(McpInstanceRegistry.settingsPathOverride!)
        .readAsString();
    expect(raw.contains('super-secret'), isFalse);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final items = decoded['hubMcpInstances'] as List;
    expect(items, hasLength(1));
    expect(items.first['configRevision'], 2);

    final loaded = await McpInstanceRegistry.load();
    expect(loaded.single.secretNames, ['LEARN_API_KEY']);
    expect(
      await McpInstanceSecrets.read(
        instanceId: loaded.single.id,
        secretName: 'LEARN_API_KEY',
      ),
      'super-secret',
    );

    McpInstanceSecrets.backendOverride = null;
  });

  test('requiredSecretNames follows Hub http and stdio manifests', () {
    const learn = OpenToolHubMcp(
      namespace: 'microsoft',
      name: 'learn',
      title: 'Learn',
      description: OpenToolHubMcpDescription(),
      remotes: [
        OpenToolHubMcpRemote(
          auth: 'api-key',
          headerInputs: {'X-Api-Key': 'LEARN_API_KEY'},
        ),
      ],
      packages: [
        OpenToolHubMcpPackage(environmentVariables: ['PLAYWRIGHT_BROWSER']),
      ],
    );

    expect(McpInstanceRegistry.requiredSecretNames(learn, 'http'), [
      'LEARN_API_KEY',
    ]);
    expect(McpInstanceRegistry.requiredSecretNames(learn, 'stdio'), [
      'PLAYWRIGHT_BROWSER',
    ]);
  });
}
