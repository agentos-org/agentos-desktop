import 'package:agentos_desktop/apps/opentool/controllers/opentool_controller.dart';
import 'package:agentos_desktop/apps/opentool/widgets/hub_view.dart';
import 'package:agentos_desktop/services/opentool/opentool_daemon_facade.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_client.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_models.dart';
import 'package:agentos_desktop/shared/i18n/app_strings.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:opentool_daemon/opentool_daemon_client.dart'
    show OpenToolServerDto, ServerCapabilitiesDto, ToolDto;

void main() {
  testWidgets('loads Hub categories using the effective app language', (
    tester,
  ) async {
    Get.testMode = true;
    addTearDown(Get.reset);
    final client = _RecordingCategoryClient();
    Get.put(LocaleController(AppLocale.zh));
    Get.put<OpenToolController>(_HubViewTestController(client));

    // Deliberately keep Flutter Localizations in English. The app language
    // controller is the source of truth for GetX-translated interface text.
    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('en', 'US'),
        home: const Scaffold(body: OpenToolHubView()),
      ),
    );
    await tester.pump();

    expect(client.requestedLocale, 'zh-CN');
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('开发工具'), findsOneWidget);

    await Get.delete<OpenToolController>(force: true);
    await Get.delete<LocaleController>(force: true);
  });

  testWidgets('shows completed copy after a Hub pull finishes', (tester) async {
    Get.testMode = true;
    addTearDown(Get.reset);
    final client = _RecordingCategoryClient();
    final controller = _HubViewTestController(client);
    Get.put(LocaleController(AppLocale.zh));
    Get.put<OpenToolController>(controller);
    controller.pullState.value = const OpenToolPullState(
      toolIdentity: 'shui/interaction-demo',
      version: '3.0.0',
      status: OpenToolPullStatus.ready,
      stage: 'ready',
      percent: 100,
    );

    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('zh', 'CN'),
        home: const Scaffold(body: OpenToolHubView()),
      ),
    );
    await tester.pump();

    expect(find.text('已拉取 shui/interaction-demo:3.0.0'), findsOneWidget);
    expect(find.text('正在拉取 shui/interaction-demo:3.0.0'), findsNothing);

    await Get.delete<OpenToolController>(force: true);
    await Get.delete<LocaleController>(force: true);
  });

  testWidgets('shows one contextual action after a Hub pull finishes', (
    tester,
  ) async {
    Get.testMode = true;
    addTearDown(Get.reset);
    final controller = _HubViewTestController(_RecordingCategoryClient());
    Get.put(LocaleController(AppLocale.zh));
    Get.put<OpenToolController>(controller);
    final server = OpenToolServerDto(
      id: 'pulled',
      alias: 'pulled',
      registry: 'https://hub.example',
      namespace: 'litevar',
      version: '1.0.0',
      name: 'file',
      state: 'available',
      capabilities: ServerCapabilitiesDto(canRun: true, canRemove: true),
    );
    controller.servers.add(server);
    controller.pullState.value = OpenToolPullState(
      toolIdentity: 'litevar/file',
      version: '1.0.0',
      status: OpenToolPullStatus.ready,
      stage: 'ready',
      percent: 100,
      server: server,
    );

    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('zh', 'CN'),
        home: const Scaffold(body: OpenToolHubView()),
      ),
    );
    await tester.pump();

    expect(find.text('立即运行'), findsOneWidget);
    expect(find.text('查看 Server'), findsNothing);

    controller.isRunningPulledServer.value = true;
    await tester.pump();
    expect(find.text('正在启动...'), findsOneWidget);

    controller.isRunningPulledServer.value = false;
    controller.tools.add(
      ToolDto(
        id: 'tool-pulled',
        alias: 'tool-pulled',
        host: '127.0.0.1',
        port: 3000,
        status: 'stopped',
        serverId: 'pulled',
      ),
    );
    await tester.pump();
    expect(find.text('查看工具'), findsOneWidget);

    await Get.delete<OpenToolController>(force: true);
    await Get.delete<LocaleController>(force: true);
  });
}

class _HubViewTestController extends OpenToolController {
  _HubViewTestController(OpenToolHubClient client)
    : super(facade: _HubViewTestFacade(), hubClient: client);

  @override
  Uri get hubOrigin => Uri.parse('https://hub.example');
}

class _HubViewTestFacade extends OpenToolDaemonFacade {
  @override
  Future<OpenToolDaemonStatus> probe() async =>
      const OpenToolDaemonStatus(mode: OpenToolDaemonMode.down);
}

class _RecordingCategoryClient extends OpenToolHubClient {
  _RecordingCategoryClient() : super(origin: Uri.parse('https://hub.example'));

  String? requestedLocale;

  @override
  Future<List<OpenToolHubCategory>> listCategories({
    required String locale,
  }) async {
    requestedLocale = locale;
    return const [
      OpenToolHubCategory(
        slug: 'developer-tools',
        name: '开发工具',
        description: '',
        sortOrder: 10,
      ),
    ];
  }
}
