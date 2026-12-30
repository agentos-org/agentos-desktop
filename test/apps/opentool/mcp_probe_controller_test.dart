import 'package:agentos_desktop/apps/opentool/controllers/opentool_controller.dart';
import 'package:agentos_desktop/services/mcp/mcp_instance_registry.dart';
import 'package:agentos_desktop/services/mcp/mcp_probe_result.dart';
import 'package:agentos_desktop/services/mcp/mcp_supervisor.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_mcp_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  setUp(() {
    Get.testMode = true;
    McpSupervisor.debugProbeOverride = null;
  });

  tearDown(() {
    Get.reset();
    McpSupervisor.debugProbeOverride = null;
  });

  test('probeMcpInstance stores connected tool count in UI state', () async {
    final controller = OpenToolMcpProbeTestController();
    Get.put<OpenToolController>(controller);
    controller.mcpLocalInstances.assignAll([
      const McpHubInstance(
        id: 'microsoft--learn--http',
        hubRef: 'microsoft/learn',
        connectionKind: 'http',
        configRevision: 2,
      ),
    ]);
    controller.selectedMcp.value = const OpenToolHubMcp(
      namespace: 'microsoft',
      name: 'learn',
      title: 'Learn',
      description: OpenToolHubMcpDescription(),
      configRevision: 2,
      remotes: [
        OpenToolHubMcpRemote(
          type: 'streamable-http',
          url: 'https://example.com/mcp',
          auth: 'none',
        ),
      ],
    );

    McpSupervisor.debugProbeOverride =
        ({required record, required hubDetail}) async {
          return const McpProbeResult.connected(toolNames: ['one', 'two']);
        };

    final ok = await controller.probeMcpInstance('microsoft--learn--http');

    expect(ok, isTrue);
    final state = controller.mcpProbeStateFor('microsoft--learn--http');
    expect(state.status, McpProbeStatus.connected);
    expect(state.toolNames, ['one', 'two']);
  });
}

class OpenToolMcpProbeTestController extends OpenToolController {
  @override
  void onInit() {}
}
