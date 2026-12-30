import 'dart:convert';
import 'dart:io';

import 'package:agentos_desktop/apps/opentool/controllers/opentool_controller.dart';
import 'package:agentos_desktop/services/mcp/mcp_instance_registry.dart';
import 'package:agentos_desktop/services/mcp/mcp_instance_secrets.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_mcp_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  Directory? tempDir;

  setUp(() async {
    Get.testMode = true;
    tempDir = await Directory.systemTemp.createTemp('mcp-register');
    McpInstanceRegistry.settingsPathOverride =
        '${tempDir!.path}${Platform.pathSeparator}opentool_settings.json';
    McpInstanceSecrets.backendOverride = McpInstanceSecretsMemoryBackend();
  });

  tearDown(() async {
    Get.reset();
    McpInstanceRegistry.settingsPathOverride = null;
    McpInstanceSecrets.backendOverride = null;
    await tempDir?.delete(recursive: true);
    tempDir = null;
  });

  test(
    'registerSelectedMcpToLocal saves revision without secret values in JSON',
    () async {
      final controller = OpenToolMcpRegisterTestController();
      Get.put<OpenToolController>(controller);
      controller.selectedMcp.value = const OpenToolHubMcp(
        namespace: 'microsoft',
        name: 'learn',
        title: 'Learn',
        description: OpenToolHubMcpDescription(),
        configRevision: 3,
        remotes: [
          OpenToolHubMcpRemote(
            type: 'streamable-http',
            url: 'https://learn.microsoft.com/api/mcp',
            auth: 'none',
          ),
        ],
      );
      controller.mcpRegisterKind.value = 'http';

      final success = await controller.registerSelectedMcpToLocal();

      expect(success, isTrue);
      expect(controller.mcpLocalInstances, hasLength(1));
      expect(controller.mcpLocalInstances.single.configRevision, 3);

      final decoded = jsonDecode(
        await File(McpInstanceRegistry.settingsPathOverride!).readAsString(),
      ) as Map<String, dynamic>;
      expect(decoded['hubMcpInstances'], isA<List>());
      expect(decoded.toString(), isNot(contains('api-key-value')));
    },
  );
}

class OpenToolMcpRegisterTestController extends OpenToolController {
  @override
  void onInit() {}
}
