import 'package:agentos_desktop/apps/opentool/controllers/opentool_controller.dart';
import 'package:agentos_desktop/apps/opentool/widgets/skill_list_view.dart';
import 'package:agentos_desktop/services/opentool/opentool_hub_skill_models.dart';
import 'package:agentos_desktop/shared/i18n/app_strings.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  setUp(() {
    Get.testMode = true;
    Get.put(LocaleController(AppLocale.zh));
  });

  tearDown(Get.reset);

  testWidgets(
    'shows copy and zip without one-click install when installArgv missing',
    (tester) async {
      final controller = _SkillViewTestController();
      Get.put<OpenToolController>(controller);
      controller.skills.add(
        OpenToolHubSkillSummary(
          namespace: 'opentool',
          name: 'demo',
          title: 'Demo Skill',
          description: OpenToolHubSkillDescription(en: 'Demo'),
        ),
      );
      controller.selectedSkill.value = OpenToolHubSkill(
        namespace: 'opentool',
        name: 'demo',
        title: 'Demo Skill',
        description: OpenToolHubSkillDescription(en: 'Demo'),
        skillName: 'demo',
        versions: [
          OpenToolHubSkillRelease(
            version: '1.0.0',
            sha256: 'abc',
            source: OpenToolHubSkillSource(),
            downloadUrl: '/download',
            installCommand: "npx skills@1.7.6 add 'https://hub.example/'",
          ),
        ],
      );
      controller.selectedSkillVersion.value = '1.0.0';

      await tester.pumpWidget(
        GetMaterialApp(
          translations: AppTranslations(),
          locale: const Locale('zh', 'CN'),
          home: const Scaffold(
            body: SizedBox.expand(child: OpenToolSkillListView()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('安装 Skill'), findsNothing);
      expect(find.text('下载 Skill ZIP'), findsOneWidget);
      expect(find.text('Cursor 安装命令'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows install button when Hub provides installArgv', (
    tester,
  ) async {
    final controller = _SkillViewTestController();
    Get.put<OpenToolController>(controller);
    controller.skills.add(
      OpenToolHubSkillSummary(
        namespace: 'opentool',
        name: 'demo',
        title: 'Demo Skill',
        description: OpenToolHubSkillDescription(en: 'Demo'),
      ),
    );
    controller.selectedSkill.value = OpenToolHubSkill(
      namespace: 'opentool',
      name: 'demo',
      title: 'Demo Skill',
      description: OpenToolHubSkillDescription(en: 'Demo'),
      skillName: 'demo',
      versions: [
        OpenToolHubSkillRelease(
          version: '1.0.0',
          sha256: 'abc',
          source: OpenToolHubSkillSource(),
          downloadUrl: '/download',
          installArgv: const [
            'npx',
            'skills@1.7.6',
            'add',
            'https://hub.example/',
          ],
        ),
      ],
    );
    controller.selectedSkillVersion.value = '1.0.0';

    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('zh', 'CN'),
        home: const Scaffold(
          body: SizedBox.expand(child: OpenToolSkillListView()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('安装 Skill'), findsOneWidget);
  });

  testWidgets('closes skill details from the panel header', (tester) async {
    final controller = _SkillViewTestController();
    Get.put<OpenToolController>(controller);
    controller.skills.add(
      OpenToolHubSkillSummary(
        namespace: 'opentool',
        name: 'demo',
        title: 'Demo Skill',
        description: OpenToolHubSkillDescription(en: 'Demo'),
      ),
    );
    controller.selectedSkill.value = OpenToolHubSkill(
      namespace: 'opentool',
      name: 'demo',
      title: 'Demo Skill',
      description: OpenToolHubSkillDescription(en: 'Demo'),
      skillName: 'demo',
      versions: const [
        OpenToolHubSkillRelease(
          version: '1.0.0',
          sha256: 'abc',
          source: OpenToolHubSkillSource(),
        ),
      ],
    );
    controller.selectedSkillVersion.value = '1.0.0';

    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('zh', 'CN'),
        home: const Scaffold(
          body: SizedBox.expand(child: OpenToolSkillListView()),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();

    expect(controller.selectedSkill.value, isNull);
  });
}

class _SkillViewTestController extends OpenToolController {
  @override
  bool get hubEnabled => true;

  @override
  void onInit() {}

  @override
  void ensureSkillsLoaded() {}
}
