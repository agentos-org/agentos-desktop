import 'package:agentos_desktop/apps/opentool/controllers/opentool_controller.dart';
import 'package:agentos_desktop/apps/opentool/widgets/hub_view.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_models.dart';
import 'package:agentos_desktop/shared/i18n/app_strings.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:opentool_daemon/opentool_daemon_client.dart'
    show ServerArtifactDto, ServerSourceDto;

void main() {
  setUp(() {
    Get.testMode = true;
    Get.put(LocaleController(AppLocale.zh));
  });

  tearDown(Get.reset);

  testWidgets('shows the selected Hub tool without flex layout errors', (
    tester,
  ) async {
    final controller = Get.put<OpenToolController>(_TestOpenToolController());
    controller.hubTools.add(
      const OpenToolHubTool(
        namespace: 'local',
        name: 'example',
        description: 'Example Hub tool',
        categories: ['test'],
        versions: [OpenToolHubVersion(version: '1.0.0')],
      ),
    );

    await tester.pumpWidget(
      const GetMaterialApp(
        home: Scaffold(body: SizedBox.expand(child: OpenToolHubView())),
      ),
    );

    await tester.tap(find.text('local/example'));
    await tester.pump();

    expect(controller.selectedHubTool.value?.identity, 'local/example');
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows 本地已有 for an exact local Hub artifact', (tester) async {
    final controller = Get.put<OpenToolController>(_TestOpenToolController());
    controller.hubTools.add(
      const OpenToolHubTool(
        registry: 'https://hub.example',
        namespace: 'litevar',
        name: 'example',
        description: 'Example Hub tool',
        categories: ['test'],
        versions: [
          OpenToolHubVersion(
            version: '1.0.0',
            artifacts: [
              OpenToolHubArtifact(
                platform: OpenToolHubPlatform(os: '', arch: '', abi: ''),
                digest: 'sha256:exact',
              ),
            ],
          ),
        ],
      ),
    );
    controller.servers.add(
      OpenToolServerDto(
        id: 'local-example',
        alias: 'local-example',
        registry: 'https://hub.example',
        namespace: 'litevar',
        version: '1.0.0',
        name: 'example',
        source: ServerSourceDto(
          kind: 'hub',
          registry: 'https://hub.example/',
          namespace: 'litevar',
          name: 'example',
          version: '1.0.0',
        ),
        artifact: ServerArtifactDto(digest: 'sha256:exact', referenceCount: 1),
      ),
    );

    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('zh', 'CN'),
        home: const Scaffold(body: SizedBox.expand(child: OpenToolHubView())),
      ),
    );

    await tester.tap(find.text('litevar/example'));
    await tester.pump();

    expect(find.text('本地已有'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.ancestor(of: find.text('本地已有'), matching: find.byType(FilledButton)),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('allows deprecated Hub versions with a clear warning', (
    tester,
  ) async {
    final testController = _TestOpenToolController();
    final controller = Get.put<OpenToolController>(testController);
    controller.hubTools.add(
      const OpenToolHubTool(
        namespace: 'litevar',
        name: 'legacy',
        description: 'Legacy tool',
        versions: [OpenToolHubVersion(version: '0.9.0', status: 'deprecated')],
      ),
    );

    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('zh', 'CN'),
        home: const Scaffold(body: SizedBox.expand(child: OpenToolHubView())),
      ),
    );
    await tester.tap(find.text('litevar/legacy'));
    await tester.pump();

    expect(find.text('拉取'), findsOneWidget);
    expect(find.textContaining('该版本已弃用'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.ancestor(of: find.text('拉取'), matching: find.byType(FilledButton)),
    );
    expect(button.onPressed, isNotNull);
    await tester.tap(find.text('拉取'));
    expect(testController.requestedPullVersion, '0.9.0');
  });
}

class _TestOpenToolController extends OpenToolController {
  String? requestedPullVersion;

  @override
  bool get hubEnabled => true;

  @override
  bool get canPullFromHub => true;

  // Avoid starting daemon timers and network requests in a widget test.
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> selectHubTool(OpenToolHubTool tool) async {
    selectedHubTool.value = tool;
  }

  @override
  Future<bool> pullHubTool(OpenToolHubTool tool, String version) async {
    requestedPullVersion = version;
    return true;
  }
}
