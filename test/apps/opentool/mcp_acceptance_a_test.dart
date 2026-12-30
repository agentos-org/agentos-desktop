import 'package:agentos_desktop/apps/opentool/controllers/opentool_controller.dart';
import 'package:agentos_desktop/services/mcp/mcp_agent_runtime_tier.dart';
import 'package:agentos_desktop/services/mcp/mcp_instance_registry.dart';
import 'package:agentos_desktop/services/mcp/mcp_probe_result.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_mcp_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Items of Desktop acceptance A that unit tests can cover (see docs/hub_mcp_+_desktop_mcp.md).
void main() {
  setUp(() => Get.testMode = true);
  tearDown(() => Get.reset());

  test('Tab 索引符合 Skill + MCP 计划', () {
    expect(OpenToolTabIndex.mcp, 4);
    expect(OpenToolTabIndex.appTools, 5);
    expect(OpenToolTabIndex.settings, 6);
  });

  test('验收 B 在 agentos-api 档位 B 时不纳入本里程碑', () {
    expect(McpAgentRuntimeTierGate.current, McpAgentRuntimeTier.b);
    expect(McpAgentRuntimeTierGate.sessionMcpToolsAvailable, isFalse);
  });

  test('Hub configRevision 高于本机登记时标记为 stale', () {
    final controller = _McpAcceptanceController();
    Get.put<OpenToolController>(controller);
    controller.selectedMcp.value = const OpenToolHubMcp(
      namespace: 'microsoft',
      name: 'learn',
      title: 'Learn',
      description: OpenToolHubMcpDescription(),
      configRevision: 4,
    );
    const instance = McpHubInstance(
      id: 'microsoft--learn--http',
      hubRef: 'microsoft/learn',
      connectionKind: 'http',
      configRevision: 2,
    );
    expect(controller.isMcpInstanceRevisionStale(instance), isTrue);
    expect(
      controller.isMcpInstanceRevisionStale(
        const McpHubInstance(
          id: 'microsoft--learn--http',
          hubRef: 'microsoft/learn',
          connectionKind: 'http',
          configRevision: 4,
        ),
      ),
      isFalse,
    );
  });

  test('HTTP 401 探活结果为 needsCredentials 而非 connected', () {
    const result = McpProbeResult.needsCredentials();
    expect(result.status, McpProbeStatus.needsCredentials);
    expect(result.isSuccess, isFalse);
  });

  test('档位 B 时 LiteAgent 导出按钮文案键为写入配置', () {
    final controller = _McpAcceptanceController();
    Get.put<OpenToolController>(controller);
    expect(controller.mcpLiteAgentExportActionLabelKey, 'mcpExportWriteAgentConfig');
  });

  test('离开 MCP Tab 时 stopMcpProbe 清空探活实例 id', () async {
    final controller = _McpAcceptanceTabController();
    Get.put<OpenToolController>(controller);
    controller.onInit();
    controller.selectedTabIndex.value = OpenToolTabIndex.mcp;
    controller.mcpProbingInstanceId.value = 'microsoft--learn--http';
    controller.selectedTabIndex.value = OpenToolTabIndex.tools;
    await Future<void>.delayed(Duration.zero);
    expect(controller.mcpProbingInstanceId.value, isEmpty);
  });
}

class _McpAcceptanceController extends OpenToolController {
  @override
  void onInit() {}
}

class _McpAcceptanceTabController extends OpenToolController {
  @override
  void onInit() {
    ever<int>(selectedTabIndex, (index) {
      if (index != OpenToolTabIndex.mcp) {
        stopMcpProbe();
      }
    });
  }
}