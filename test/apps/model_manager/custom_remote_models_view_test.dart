import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/custom_remote_models_view.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/model_group_widgets.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Skip the heavyweight initialization of [ModelManagerController] (system info / Hive / download recovery, etc.).
class _TestModelManagerController extends ModelManagerController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

ModelInfo _model(String id, {String alias = '', String description = ''}) =>
    ModelInfo(
      id: id,
      name: '$id-name',
      alias: alias,
      description: description,
      size: '',
      parameters: '',
      isRemote: true,
      baseUrl: 'https://api.example.com/v1',
    );

Future<void> _pumpView(WidgetTester tester, List<ModelInfo> models) async {
  tester.view.physicalSize = const Size(1400, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final controller = Get.put<ModelManagerController>(
    _TestModelManagerController(),
  );
  controller.customRemoteModels.value = models;

  await tester.pumpWidget(
    GetMaterialApp(
      translations: AppTranslations(),
      locale: const Locale('zh', 'CN'),
      home: const Scaffold(body: CustomRemoteModelsView()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets('shows the alias on the card but not the description', (
    tester,
  ) async {
    await _pumpView(tester, [
      _model('m1', alias: 'my-alias', description: 'Used for drafting emails'),
    ]);

    expect(find.text('m1-name'), findsOneWidget);
    expect(find.text('my-alias'), findsOneWidget);
    expect(find.text('Used for drafting emails'), findsNothing);
  });

  testWidgets(
    'the description shows once the mouse has rested on the name for a while',
    (tester) async {
      const note = 'Used for drafting emails';
      await _pumpView(tester, [
        _model('m1', description: note),
        _model('m2'),
      ]);

      // Only the model that has a description carries a tooltip on its name.
      expect(
        find.ancestor(of: find.text('m1-name'), matching: find.byType(Tooltip)),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: find.text('m2-name'), matching: find.byType(Tooltip)),
        findsNothing,
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1390, 1390));
      addTearDown(mouse.removePointer);

      await mouse.moveTo(tester.getCenter(find.text('m1-name')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(note), findsNothing);

      await tester.pump(kModelDescriptionTooltipDelay);
      await tester.pumpAndSettle();
      expect(find.text(note), findsOneWidget);

      // Moving away takes it down again.
      await mouse.moveTo(const Offset(1390, 1390));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text(note), findsNothing);
    },
  );
}
