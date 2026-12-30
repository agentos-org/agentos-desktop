import 'package:agentos_desktop/apps/opentool/controllers/opentool_controller.dart';
import 'package:agentos_desktop/apps/opentool/pages/opentool_page.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  setUp(() {
    Get.testMode = true;
  });

  tearDown(Get.reset);

  testWidgets('always shows the Hub tab', (tester) async {
    await _pumpPage(tester);

    expect(find.text('OpenTool Hub'), findsWidgets);
  });

  testWidgets('orders MCP between Skill and App Tools with the daemon down', (
    tester,
  ) async {
    await _pumpPage(tester);
    final skill = find.text('Skill');
    final mcp = find.text('MCP');
    final appTools = find.text('应用工具');
    expect(tester.getCenter(mcp).dy, greaterThan(tester.getCenter(skill).dy));
    expect(
      tester.getCenter(appTools).dy,
      greaterThan(tester.getCenter(mcp).dy),
    );
    expect(
      tester.getCenter(appTools).dy,
      lessThan(tester.getCenter(find.text('设置')).dy),
    );

    final controller = Get.find<OpenToolController>();
    expect(controller.isDaemonConnected.value, isFalse);
    controller.errorMessage.value = 'Daemon error';
    await tester.tap(appTools);
    await tester.pump();

    expect(find.text('appToolsEmpty'.tr), findsOneWidget);
    expect(find.text('Daemon error'), findsNothing);
  });

  testWidgets('keeps Settings reachable', (tester) async {
    await _pumpPage(tester);

    await tester.tap(find.text('设置'));
    await tester.pump();

    expect(find.text('Restart daemon'), findsOneWidget);
    expect(find.text('Hub origin'), findsOneWidget);
    expect(find.text('Capabilities'), findsNothing);
  });
}

Future<void> _pumpPage(WidgetTester tester) async {
  // The OpenTool sidebar is fixed at 200px; the test uses the Ahem monospace font which makes the title overflow, so ignore that pre-existing layout noise.
  final originalOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    final isOverflow = details.exceptionAsString().contains(
      'A RenderFlex overflowed',
    );
    if (!isOverflow) originalOnError?.call(details);
  };
  addTearDown(() => FlutterError.onError = originalOnError);

  Get.put<OpenToolController>(_NavTestController());
  await tester.pumpWidget(
    GetMaterialApp(
      translations: AppTranslations(),
      locale: const Locale('zh', 'CN'),
      home: const Scaffold(body: SizedBox.expand(child: OpenToolPage())),
    ),
  );
}

class _NavTestController extends OpenToolController {
  @override
  // ignore: must_call_super
  void onInit() {}
}
