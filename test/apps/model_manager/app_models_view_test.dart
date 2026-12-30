import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/app_models_view.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/model_group_widgets.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/model_task_chip.dart';
import 'package:agentos_runtime/agentos_runtime.dart'
    show AppModelRecord, ModelStore, ModelTask;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Skip the heavyweight initialization of [ModelManagerController] (system info / Hive / download recovery, etc.),
/// keeping only the state and methods related to application models.
class _TestModelManagerController extends ModelManagerController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

AppModelRecord _record(
  String bundleId,
  String id, {
  String? appName,
  String description = '',
  bool isDisabled = false,
  ModelTask task = ModelTask.chat,
}) {
  return AppModelRecord(
    id: id,
    name: '$id-name',
    description: description,
    appBundleId: bundleId,
    appName: appName ?? bundleId,
    isDisabled: isDisabled,
    task: task,
  );
}

Future<ModelManagerController> _pumpView(
  WidgetTester tester,
  List<AppModelRecord> records, {
  Size size = const Size(1400, 2400),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final controller = Get.put<ModelManagerController>(
    _TestModelManagerController(),
  );
  controller.startAppModelsAutoRefresh();
  // External write to ModelStore -> event -> the controller syncs appModels (consistent with the real flow).
  await ModelStore.instance.setAppModels(records);

  await tester.pumpWidget(
    GetMaterialApp(
      translations: AppTranslations(),
      locale: const Locale('zh', 'CN'),
      home: const Scaffold(body: AppModelsView()),
    ),
  );
  await tester.pump();
  return controller;
}

/// Wait for the delete-success notification (Get.snackbar) to disappear automatically, to avoid a leftover Timer.
Future<void> _drainSnackbar(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
}

Future<void> _confirmDeleteDialog(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ElevatedButton, '删除'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    Get.testMode = true;
    await ModelStore.instance.setAppModels(const []);
  });

  tearDown(() async {
    Get.reset();
    await ModelStore.instance.setAppModels(const []);
  });

  testWidgets('按应用分组展示，应用头显示已启用计数', (tester) async {
    await _pumpView(tester, [
      _record('com.a', 'a1', appName: 'App A'),
      _record('com.a', 'a2', appName: 'App A', isDisabled: true),
      _record('com.b', 'b1', appName: 'App B'),
    ]);

    expect(find.text('App A'), findsOneWidget);
    expect(find.text('App B'), findsOneWidget);
    expect(find.text('1/2 已启用'), findsOneWidget);
    expect(find.text('1/1 已启用'), findsOneWidget);
    expect(find.text('a1-name'), findsOneWidget);
    expect(find.text('a2-name'), findsOneWidget);
    expect(find.text('b1-name'), findsOneWidget);
  });

  testWidgets('同名但 bundleId 不同的应用分成两块，并显示 bundleId', (tester) async {
    await _pumpView(tester, [
      _record('com.vendor.one', 'x1', appName: 'Same'),
      _record('com.vendor.two', 'y1', appName: 'Same'),
    ]);

    expect(find.text('Same'), findsNWidgets(2));
    expect(find.text('com.vendor.one'), findsOneWidget);
    expect(find.text('com.vendor.two'), findsOneWidget);
  });

  testWidgets('显示 App 声明的接口和上游，提示旧模型补充协议', (tester) async {
    final controller = await _pumpView(tester, [
      const AppModelRecord(
        id: 'music-id',
        name: 'upstream-music',
        alias: '音乐工作室',
        appBundleId: 'com.music',
        task: ModelTask.music,
        provider: 'stable-audio-3',
        modelEndpoints: ['/v1/music'],
      ),
      const AppModelRecord(
        id: 'dual-id',
        name: 'upstream-dual',
        alias: '双接口模型',
        appBundleId: 'com.dual',
        provider: 'openai_compatible',
        modelEndpoints: ['/v1/chat/completions', '/v1/responses'],
      ),
      _record('com.old', 'old-id'),
    ]);

    expect(find.text('音乐工作室'), findsOneWidget);
    expect(
      find.text('upstream-music · LiteVar OpenMusic · Stable Audio 3 · /v1/music'),
      findsOneWidget,
    );
    expect(
      find.textContaining('/v1/chat/completions, /v1/responses'),
      findsOneWidget,
    );
    expect(find.text('等待 App 声明接口协议'), findsOneWidget);
    expect(
      controller.allRemoteModels.map((model) => model.id),
      unorderedEquals(['music-id', 'dual-id']),
    );
  });

  testWidgets('点击应用头可整块折叠 / 展开，且不影响其他应用', (tester) async {
    final controller = await _pumpView(tester, [
      _record('com.a', 'a1', appName: 'App A'),
      _record('com.b', 'b1', appName: 'App B'),
    ]);

    await tester.tap(find.text('App A'));
    await tester.pumpAndSettle();

    expect(controller.isAppCollapsed('com.a'), isTrue);
    expect(find.text('a1-name'), findsNothing);
    expect(find.text('b1-name'), findsOneWidget);
    // After collapsing, the app header is still there, and the count / switch / delete still work.
    expect(find.text('App A'), findsOneWidget);
    expect(find.text('1/1 已启用'), findsNWidgets(2));

    await tester.tap(find.text('App A'));
    await tester.pumpAndSettle();

    expect(controller.isAppCollapsed('com.a'), isFalse);
    expect(find.text('a1-name'), findsOneWidget);
  });

  testWidgets('应用块展开 / 收起带动画，而不是瞬间切换', (tester) async {
    await _pumpView(tester, [
      _record('com.a', 'a1', appName: 'App A'),
      _record('com.a', 'a2', appName: 'App A'),
      _record('com.b', 'b1', appName: 'App B'),
    ]);

    final shell = find.descendant(
      of: find.byKey(const ValueKey('app-section-com.a')),
      matching: find.byType(ModelGroupBodyShell),
    );
    final full = tester.getSize(shell).height;

    await tester.tap(find.text('App A'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));

    // Half way through collapsing: the models are still there, in a container that has shrunk.
    expect(find.text('a1-name'), findsOneWidget);
    expect(tester.getSize(shell).height, lessThan(full));

    await tester.pumpAndSettle();
    expect(find.text('a1-name'), findsNothing);
    expect(shell, findsNothing);

    await tester.tap(find.text('App A'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));

    // Half way through expanding.
    expect(find.text('a1-name'), findsOneWidget);
    expect(tester.getSize(shell).height, lessThan(full));

    await tester.pumpAndSettle();
    expect(tester.getSize(shell).height, full);
    // The other app is not affected.
    expect(find.text('b1-name'), findsOneWidget);
  });

  testWidgets('应用头开关只在收起时出现，删除按钮常驻', (tester) async {
    await _pumpView(tester, [
      _record('com.a', 'a1', appName: 'App A'),
      _record('com.a', 'a2', appName: 'App A'),
    ]);

    // Expanded: only the two models' own switches; the app header has a delete button (header 1 + models 2).
    expect(find.byType(Switch), findsNWidgets(2));
    expect(find.byTooltip('删除'), findsNWidgets(3));

    await tester.tap(find.text('App A'));
    await tester.pumpAndSettle();

    // Collapsed: only the app header's switch remains; the delete button is still there.
    expect(find.byType(Switch), findsOneWidget);
    expect(find.byTooltip('删除'), findsOneWidget);

    await tester.tap(find.text('App A'));
    await tester.pumpAndSettle();

    expect(find.byType(Switch), findsNWidgets(2));
  });

  testWidgets('应用头开关：有启用模型时整体禁用，全部禁用后再点整体启用', (tester) async {
    final controller = await _pumpView(tester, [
      _record('com.a', 'a1', appName: 'App A'),
      _record('com.a', 'a2', appName: 'App A', isDisabled: true),
      _record('com.b', 'b1', appName: 'App B'),
    ]);

    bool disabled(String id) =>
        controller.appModels.firstWhere((m) => m.id == id).isDisabled;
    // After collapsing App A, the first Switch is App A's app header switch (App B is still expanded and has no header switch).
    Switch headerSwitchOfA() =>
        tester.widget<Switch>(find.byType(Switch).first);

    await tester.tap(find.text('App A'));
    await tester.pumpAndSettle();

    // Partially enabled: the switch shows as on.
    expect(headerSwitchOfA().value, isTrue);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();

    expect(disabled('a1'), isTrue);
    expect(disabled('a2'), isTrue);
    expect(disabled('b1'), isFalse);
    expect(headerSwitchOfA().value, isFalse);
    expect(find.text('0/2 已启用'), findsOneWidget);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();

    expect(disabled('a1'), isFalse);
    expect(disabled('a2'), isFalse);
    expect(disabled('b1'), isFalse);
    expect(headerSwitchOfA().value, isTrue);
    expect(find.text('2/2 已启用'), findsOneWidget);
  });

  testWidgets('应用图标与模型图标中间显示名称字母', (tester) async {
    await _pumpView(tester, [
      _record('com.a', 'a1', appName: 'Demo App'),
      AppModelRecord(
        id: 'q1',
        name: 'qwen3-8b-4bit',
        appBundleId: 'com.a',
        appName: 'Demo App',
      ),
    ]);

    // App name Demo App -> DA; model name qwen3-8b-4bit -> Q; a1-name -> AN.
    expect(find.text('DA'), findsOneWidget);
    expect(find.text('Q'), findsOneWidget);
    expect(find.text('AN'), findsOneWidget);
  });

  testWidgets('单个模型：点删除弹确认框，取消不删，确认后只删这一个', (tester) async {
    final controller = await _pumpView(tester, [
      _record('com.a', 'a1', appName: 'App A'),
      _record('com.a', 'a2', appName: 'App A'),
    ]);

    // The 0th one is the app header's delete button, followed by each model card in order.
    final deleteButtons = find.byTooltip('删除');
    expect(deleteButtons, findsNWidgets(3));

    await tester.tap(deleteButtons.at(1));
    await tester.pumpAndSettle();
    expect(find.text('确认删除模型'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, '取消'));
    await tester.pumpAndSettle();
    expect(controller.appModels.map((m) => m.id), ['a1', 'a2']);

    await tester.tap(deleteButtons.at(1));
    await _confirmDeleteDialog(tester);

    expect(controller.appModels.map((m) => m.id), ['a2']);
    expect(ModelStore.instance.appModels.map((m) => m.id), ['a2']);
    expect(find.text('a1-name'), findsNothing);
    expect(find.text('a2-name'), findsOneWidget);

    await _drainSnackbar(tester);
  });

  testWidgets('整个应用：点应用头删除并确认后，该应用整块消失，其他应用保留', (tester) async {
    final controller = await _pumpView(tester, [
      _record('com.a', 'a1', appName: 'App A'),
      _record('com.a', 'a2', appName: 'App A'),
      _record('com.b', 'b1', appName: 'App B'),
    ]);

    await tester.tap(find.byTooltip('删除').first);
    await tester.pumpAndSettle();
    expect(find.text('确认删除应用的全部模型'), findsOneWidget);
    expect(find.textContaining('App A'), findsWidgets);
    expect(find.textContaining('2 个模型'), findsOneWidget);

    await tester.tap(find.widgetWithText(ElevatedButton, '删除'));
    await tester.pumpAndSettle();

    expect(controller.appModels.map((m) => m.id), ['b1']);
    expect(ModelStore.instance.appModels.map((m) => m.id), ['b1']);
    expect(find.text('App A'), findsNothing);
    expect(find.text('App B'), findsOneWidget);

    await _drainSnackbar(tester);
  });

  testWidgets('删除应用的最后一个模型后显示空状态', (tester) async {
    await _pumpView(tester, [_record('com.a', 'a1', appName: 'App A')]);

    await tester.tap(find.byTooltip('删除').at(1));
    await _confirmDeleteDialog(tester);

    expect(find.text('暂无应用模型'), findsOneWidget);

    await _drainSnackbar(tester);
  });

  testWidgets('只有对话模型的应用不显示任务小节标题，含多种任务的应用才显示', (tester) async {
    await _pumpView(tester, [
      _record('com.a', 'a1', appName: 'App A'),
      _record('com.a', 'a2', appName: 'App A', task: ModelTask.embedding),
      _record('com.b', 'b1', appName: 'App B'),
      _record('com.b', 'b2', appName: 'App B'),
    ]);

    // The task name comes from the runtime's own translations, which the app registers at startup but a
    // widget test does not, so compare against the same lookup instead of a literal.
    String label(ModelTask task, int count) =>
        'modelTaskSectionTitle'.trParams({'task': task.localizedDisplayName, 'count': '$count'});

    // Only App A has two tasks: one sub-header per task, none under App B.
    expect(find.byType(ModelTaskSectionLabel), findsNWidgets(2));
    expect(find.text(label(ModelTask.chat, 1)), findsOneWidget);
    expect(find.text(label(ModelTask.embedding, 1)), findsOneWidget);
    expect(find.text(label(ModelTask.chat, 2)), findsNothing);
    expect(find.text('b1-name'), findsOneWidget);
    expect(find.text('b2-name'), findsOneWidget);
  });

  testWidgets('属性标签与模型库一致：对话模型显示 ModalityChip，嵌入模型不显示', (tester) async {
    await _pumpView(tester, [
      _record('com.a', 'a1', appName: 'App A'),
      _record('com.a', 'a2', appName: 'App A', task: ModelTask.embedding),
    ]);

    // The chat model carries its input modality tag (a chip with text, as in the model library), the
    // embedding model none, and no icon-only stand-in is used.
    expect(find.byType(ModalityChip), findsOneWidget);
    expect(
      tester.getCenter(find.byType(ModalityChip)).dy,
      closeTo(tester.getCenter(find.text('a1-name')).dy, 4),
    );
  });

  testWidgets('备注不直接显示在行内，鼠标在模型名称上停留一段时间后才以提示显示', (tester) async {
    const note = '用于日常写作的备注';
    await _pumpView(tester, [
      _record('com.a', 'a1', appName: 'App A', description: note),
      _record('com.a', 'a2', appName: 'App A'),
    ]);

    expect(find.text(note), findsNothing);
    // Only the model that has a note carries a tooltip on its name.
    expect(
      find.ancestor(of: find.text('a1-name'), matching: find.byType(Tooltip)),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: find.text('a2-name'), matching: find.byType(Tooltip)),
      findsNothing,
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1390, 2390));
    addTearDown(mouse.removePointer);

    await mouse.moveTo(tester.getCenter(find.text('a1-name')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(note), findsNothing);

    await tester.pump(kModelDescriptionTooltipDelay);
    await tester.pumpAndSettle();
    expect(find.text(note), findsOneWidget);

    // The model without a note shows nothing, however long the mouse rests on it.
    await mouse.moveTo(tester.getCenter(find.text('a2-name')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.pump(kModelDescriptionTooltipDelay * 2);
    await tester.pumpAndSettle();
    expect(find.text(note), findsNothing);
  });

  testWidgets('应用头在其模型滚动时保持吸顶', (tester) async {
    await _pumpView(
      tester,
      [
        for (var i = 0; i < 12; i++) _record('com.a', 'a$i', appName: 'App A'),
        _record('com.b', 'b1', appName: 'App B'),
      ],
      size: const Size(1000, 500),
    );

    final listTop = tester.getTopLeft(find.byType(CustomScrollView)).dy;

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();

    // The first models have scrolled out of the list, the app header is still at its top.
    expect(tester.getTopLeft(find.text('a0-name')).dy, lessThan(listTop));
    expect(
      tester.getTopLeft(find.text('App A')).dy - listTop,
      inInclusiveRange(0, kModelGroupHeaderExtent),
    );
  });
}
