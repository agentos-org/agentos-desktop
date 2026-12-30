import 'dart:io';

import 'package:agentos_desktop/apps/opentool/controllers/opentool_controller.dart';
import 'package:agentos_desktop/services/mcp/mcp_instance_registry.dart';
import 'package:agentos_desktop/services/mcp/mcp_instance_secrets.dart';
import 'package:agentos_desktop/apps/opentool/widgets/mcp_list_view.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_mcp_models.dart';
import 'package:agentos_desktop/shared/i18n/app_strings.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Directory? tempDir;

  setUp(() async {
    Get.testMode = true;
    Get.put(LocaleController(AppLocale.zh));
    tempDir = await Directory.systemTemp.createTemp('mcp-view-test');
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

  testWidgets('shows copy buttons for verified Cursor and Codex configs', (
    tester,
  ) async {
    final controller = _McpViewTestController();
    Get.put<OpenToolController>(controller);
    controller.mcps.add(
      OpenToolHubMcpSummary(
        namespace: 'microsoft',
        name: 'learn',
        title: 'Microsoft Learn',
        description: OpenToolHubMcpDescription(en: 'Docs MCP'),
      ),
    );
    controller.selectedMcp.value = OpenToolHubMcp(
      namespace: 'microsoft',
      name: 'learn',
      title: 'Microsoft Learn',
      description: OpenToolHubMcpDescription(en: 'Docs MCP'),
      configRevision: 1,
      remotes: [
        const OpenToolHubMcpRemote(
          type: 'streamable-http',
          url: 'https://learn.microsoft.com/api/mcp',
          auth: 'none',
        ),
      ],
      cursorConfigs: const OpenToolHubMcpConfigSnippets(
        http: '{"mcpServers":{}}',
      ),
      codexConfigs: const OpenToolHubMcpConfigSnippets(
        http: 'url = "https://learn.microsoft.com/api/mcp"',
      ),
    );

    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('zh', 'CN'),
        home: const Scaffold(
          body: SizedBox.expand(child: OpenToolMcpListView()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('复制 Cursor 配置'), findsOneWidget);
    expect(find.text('复制 Codex 配置'), findsOneWidget);

    await tester.tap(find.text('复制 Cursor 配置'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows add-to-local for http without required secrets', (
    tester,
  ) async {
    final controller = _McpViewTestController();
    Get.put<OpenToolController>(controller);
    controller.mcps.add(
      OpenToolHubMcpSummary(
        namespace: 'microsoft',
        name: 'learn',
        title: 'Learn',
        description: const OpenToolHubMcpDescription(en: 'x'),
      ),
    );
    controller.selectedMcp.value = OpenToolHubMcp(
      namespace: 'microsoft',
      name: 'learn',
      title: 'Learn',
      description: const OpenToolHubMcpDescription(en: 'x'),
      configRevision: 1,
      remotes: const [
        OpenToolHubMcpRemote(
          type: 'streamable-http',
          url: 'https://learn.microsoft.com/api/mcp',
          auth: 'none',
        ),
      ],
    );
    controller.mcpRegisterKind.value = 'http';

    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('zh', 'CN'),
        home: const Scaffold(
          body: SizedBox.expand(child: OpenToolMcpListView()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('添加到本机'), findsWidgets);
  });

  testWidgets(
    'local instance shows revision stale hint and probe/export actions',
    (tester) async {
      final controller = _McpViewTestController();
      Get.put<OpenToolController>(controller);
      controller.mcps.add(
        OpenToolHubMcpSummary(
          namespace: 'microsoft',
          name: 'learn',
          title: 'Learn',
          description: const OpenToolHubMcpDescription(en: 'x'),
        ),
      );
      controller.selectedMcp.value = OpenToolHubMcp(
        namespace: 'microsoft',
        name: 'learn',
        title: 'Learn',
        description: const OpenToolHubMcpDescription(en: 'x'),
        configRevision: 3,
        remotes: const [
          OpenToolHubMcpRemote(
            type: 'streamable-http',
            url: 'https://learn.microsoft.com/api/mcp',
            auth: 'none',
          ),
        ],
      );
      controller.mcpLocalInstances.assignAll([
        const McpHubInstance(
          id: 'microsoft--learn--http',
          hubRef: 'microsoft/learn',
          connectionKind: 'http',
          configRevision: 1,
        ),
      ]);

      await tester.pumpWidget(
        GetMaterialApp(
          translations: AppTranslations(),
          locale: const Locale('zh', 'CN'),
          home: const Scaffold(
            body: SizedBox.expand(child: OpenToolMcpListView()),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Hub 配置已更新'), findsWidgets);
      expect(find.text('连接/测试'), findsOneWidget);
      expect(find.text('写入 Agent 配置'), findsOneWidget);
    },
  );

  testWidgets('closing detail clears selection', (tester) async {
    final controller = _McpViewTestController();
    Get.put<OpenToolController>(controller);
    controller.mcps.add(
      OpenToolHubMcpSummary(
        namespace: 'microsoft',
        name: 'learn',
        title: 'Learn',
        description: const OpenToolHubMcpDescription(en: 'x'),
      ),
    );
    controller.selectedMcp.value = OpenToolHubMcp(
      namespace: 'microsoft',
      name: 'learn',
      title: 'Learn',
      description: const OpenToolHubMcpDescription(en: 'x'),
      configRevision: 1,
    );

    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('zh', 'CN'),
        home: const Scaffold(
          body: SizedBox.expand(child: OpenToolMcpListView()),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();

    expect(controller.selectedMcp.value, isNull);
  });
}

class _McpViewTestController extends OpenToolController {
  @override
  bool get hubEnabled => true;

  @override
  void onInit() {}

  @override
  void ensureMcpsLoaded() {}
}
