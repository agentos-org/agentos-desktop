import 'package:agentos_api/agentos_api.dart' show LlmModelBillingType;
import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/model_group_widgets.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/remote_models_view.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/model_task_chip.dart';
import 'package:agentos_runtime/agentos_runtime.dart' show Modality, ModelTask;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Skip the heavyweight initialization of [ModelManagerController] (system info / Hive / download recovery, etc.)
/// and the network refresh the page triggers on open (it would clear the seeded models).
class _TestModelManagerController extends ModelManagerController {
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> refreshRemoteModels() async {}
}

ModelInfo _model(
  String id, {
  ModelTask task = ModelTask.chat,
  bool isDisabled = false,
  // The alias defaults to the name; empty keeps each model name on screen once.
  String alias = '',
  String description = '',
  LlmModelBillingType? billingType,
  String? cardName,
  String? planNameZh,
  String? planNameEn,
  List<Modality> inputModalities = const [Modality.text],
}) =>
    ModelInfo(
      id: id,
      name: '$id-name',
      alias: alias,
      inputModalities: inputModalities,
      billingType: billingType,
      cardName: cardName,
      planNameZh: planNameZh,
      planNameEn: planNameEn,
      description: description,
      size: '',
      parameters: '',
      task: task,
      isRemote: true,
      isDisabled: isDisabled,
    );

/// A plan model of the server list.
ModelInfo _plan(String id, {ModelTask task = ModelTask.chat, String? planNameZh, String? planNameEn}) => _model(
      id,
      task: task,
      billingType: LlmModelBillingType.inPlan,
      planNameZh: planNameZh,
      planNameEn: planNameEn,
    );

/// A pay-as-you-go model of the server list.
ModelInfo _payg(String id) => _model(id, billingType: LlmModelBillingType.payAsYouGo);

/// A model served through the benefit card of the given name.
ModelInfo _card(
  String id, {
  String? cardName = 'Card A',
  bool isDisabled = false,
  String alias = '',
  String description = '',
}) =>
    _model(
      id,
      billingType: LlmModelBillingType.benefitCard,
      cardName: cardName,
      isDisabled: isDisabled,
      alias: alias,
      description: description,
    );

/// A user on a plan who also holds one card and has pay as you go switched on.
List<ModelInfo> _billingModels() => [
      _plan('plan-gpt'),
      _plan('embed-1', task: ModelTask.embedding),
      _card('card-1', isDisabled: true),
      _card('card-2'),
      _payg('payg-1'),
    ];

Future<ModelManagerController> _pumpView(
  WidgetTester tester, {
  required List<ModelInfo> models,
  Locale locale = const Locale('zh', 'CN'),
  Size size = const Size(1400, 2400),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final controller = Get.put<ModelManagerController>(_TestModelManagerController());
  controller.remoteModels.value = models;

  await tester.pumpWidget(
    GetMaterialApp(
      translations: AppTranslations(),
      locale: locale,
      home: const Scaffold(body: RemoteModelsView()),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

Finder _switchesOf(String groupKey) => find.descendant(
      of: find.byKey(ValueKey('platform-group-$groupKey')),
      matching: find.byType(Switch),
    );

Finder _inGroup(String groupKey, Finder matching) => find.descendant(
      of: find.byKey(ValueKey('platform-group-$groupKey')),
      matching: matching,
    );

/// The header of the group with the given key.
Finder _headerOf(String groupKey) => _inGroup(groupKey, find.byType(ModelGroupHeader));

/// The title of a group, inside its header.
Finder _titleOf(String groupKey, String title) =>
    find.descendant(of: _headerOf(groupKey), matching: find.text(title));

/// A label on a model row, not the title of a group header that says the same words.
Finder _pill(String label) => find.descendant(of: find.byType(ModelGroupRow), matching: find.text(label));

void main() {
  setUp(() {
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets('shows the billing groups first, then one group per benefit card', (tester) async {
    await _pumpView(tester, models: _billingModels());

    expect(_titleOf('plan', '套餐'), findsOneWidget);
    expect(_titleOf('pay-as-you-go', '按量计费'), findsOneWidget);
    expect(find.text('Card A'), findsOneWidget);
    // The old general group is gone.
    expect(find.text('通用'), findsNothing);
    // The named card is marked as a benefit card.
    expect(find.text('权益卡'), findsOneWidget);

    expect(find.text('已订阅套餐包含的模型，消耗套餐额度'), findsOneWidget);
    expect(find.text('需开启按量计费，按实际用量从账户余额扣费'), findsOneWidget);
    expect(find.text('折扣价计费，费用全部从账户余额扣除，不消耗套餐额度'), findsOneWidget);

    // Plan, pay as you go, then the benefit cards.
    final planY = tester.getTopLeft(_headerOf('plan')).dy;
    final paygY = tester.getTopLeft(_headerOf('pay-as-you-go')).dy;
    final cardY = tester.getTopLeft(find.text('Card A')).dy;
    expect(planY, lessThan(paygY));
    expect(paygY, lessThan(cardY));
  });

  testWidgets('the free, plan and pay-as-you-go models each get a group, in that order', (tester) async {
    await _pumpView(
      tester,
      models: [
        _payg('payg-1'),
        _plan('plan-1'),
        _model('free-1', billingType: LlmModelBillingType.free),
        _model('free-2', billingType: LlmModelBillingType.free),
      ],
    );

    expect(find.byType(ModelGroupHeader), findsNWidgets(3));
    expect(_titleOf('free', '免费'), findsOneWidget);
    expect(_titleOf('plan', '套餐'), findsOneWidget);
    expect(_titleOf('pay-as-you-go', '按量计费'), findsOneWidget);
    expect(find.text('免费套餐提供的模型，无需订阅即可使用'), findsOneWidget);

    expect(_inGroup('free', find.text('free-1-name')), findsOneWidget);
    expect(_inGroup('free', find.text('free-2-name')), findsOneWidget);
    expect(_inGroup('plan', find.text('plan-1-name')), findsOneWidget);
    expect(_inGroup('pay-as-you-go', find.text('payg-1-name')), findsOneWidget);

    final freeY = tester.getTopLeft(_headerOf('free')).dy;
    final planY = tester.getTopLeft(_headerOf('plan')).dy;
    final paygY = tester.getTopLeft(_headerOf('pay-as-you-go')).dy;
    expect(freeY, lessThan(planY));
    expect(planY, lessThan(paygY));

    expect(find.text('2/2 已启用'), findsOneWidget);
    expect(find.text('1/1 已启用'), findsNWidgets(2));
  });

  testWidgets('a group without models has no header', (tester) async {
    await _pumpView(
      tester,
      models: [_model('free-1', billingType: LlmModelBillingType.free), _payg('payg-1')],
    );

    expect(find.byType(ModelGroupHeader), findsNWidgets(2));
    expect(_headerOf('free'), findsOneWidget);
    expect(_headerOf('pay-as-you-go'), findsOneWidget);
    expect(find.byKey(const ValueKey('platform-group-plan')), findsNothing);
    expect(find.text('套餐'), findsNothing);
    expect(find.text('已订阅套餐包含的模型，消耗套餐额度'), findsNothing);
  });

  testWidgets('a group that empties out disappears and one that fills up appears', (tester) async {
    final controller = await _pumpView(
      tester,
      models: [_plan('plan-1'), _payg('payg-1')],
    );
    expect(_headerOf('plan'), findsOneWidget);
    expect(find.byKey(const ValueKey('platform-group-free')), findsNothing);

    controller.remoteModels.value = [
      _model('free-1', billingType: LlmModelBillingType.free),
      _payg('payg-1'),
    ];
    await tester.pumpAndSettle();

    expect(_headerOf('free'), findsOneWidget);
    expect(_headerOf('pay-as-you-go'), findsOneWidget);
    expect(find.byKey(const ValueKey('platform-group-plan')), findsNothing);
  });

  testWidgets('a single billing group keeps its header', (tester) async {
    await _pumpView(
      tester,
      models: [_model('free-1', billingType: LlmModelBillingType.free)],
    );

    expect(_headerOf('free'), findsOneWidget);
    expect(_titleOf('free', '免费'), findsOneWidget);
    expect(find.text('1/1 已启用'), findsOneWidget);
  });

  testWidgets('the plan group header shows the plan name instead of the description', (tester) async {
    await _pumpView(
      tester,
      models: [
        _plan('plan-gpt', planNameZh: '专业版', planNameEn: 'Pro'),
        _plan('embed-1', task: ModelTask.embedding, planNameZh: '专业版', planNameEn: 'Pro'),
        _model('free-gpt', billingType: LlmModelBillingType.free, planNameZh: '免费版', planNameEn: 'Free'),
        _payg('payg-1'),
      ],
    );

    expect(find.descendant(of: _headerOf('plan'), matching: find.text('专业版')), findsOneWidget);
    expect(find.text('已订阅套餐包含的模型，消耗套餐额度'), findsNothing);
    // The other groups keep their description, and the plan name of the free models is not shown.
    expect(find.text('免费套餐提供的模型，无需订阅即可使用'), findsOneWidget);
    expect(find.text('需开启按量计费，按实际用量从账户余额扣费'), findsOneWidget);
    expect(find.text('免费版'), findsNothing);
  });

  testWidgets('the plan name in the group header follows the language of the page', (tester) async {
    await _pumpView(
      tester,
      models: [_plan('plan-gpt', planNameZh: '专业版', planNameEn: 'Pro')],
      locale: const Locale('en', 'US'),
    );

    expect(find.descendant(of: _headerOf('plan'), matching: find.text('Pro')), findsOneWidget);
    expect(find.text('专业版'), findsNothing);
    expect(find.text('Models included in your subscription plan; they use your plan quota'), findsNothing);
  });

  testWidgets('a plan group of models on different plans names each plan once', (tester) async {
    await _pumpView(
      tester,
      models: [
        _plan('plan-1', planNameZh: '专业版'),
        _plan('plan-2', planNameZh: '旗舰版'),
        _plan('plan-3', planNameZh: '专业版'),
      ],
    );

    expect(find.descendant(of: _headerOf('plan'), matching: find.text('专业版 / 旗舰版')), findsOneWidget);
  });

  testWidgets('a plan group whose models have no plan name keeps the description', (tester) async {
    await _pumpView(tester, models: [_plan('plan-gpt'), _payg('payg-1')]);

    expect(find.text('已订阅套餐包含的模型，消耗套餐额度'), findsOneWidget);
  });

  testWidgets('models of an unknown billing type get an other group after the billing groups', (tester) async {
    await _pumpView(
      tester,
      models: [_model('unknown-1'), _plan('plan-1'), _card('card-1')],
    );

    expect(_titleOf('other', '其他'), findsOneWidget);
    expect(_inGroup('other', find.text('unknown-1-name')), findsOneWidget);
    expect(tester.getTopLeft(_headerOf('plan')).dy, lessThan(tester.getTopLeft(_headerOf('other')).dy));
    expect(tester.getTopLeft(_headerOf('other')).dy, lessThan(tester.getTopLeft(find.text('Card A')).dy));
  });

  testWidgets('every group is derived from the models, with one group per card name', (tester) async {
    await _pumpView(
      tester,
      models: [
        _plan('plan-gpt'),
        _card('card-1', cardName: 'Card B'),
        _card('card-2', cardName: 'Card A'),
        _card('card-3', cardName: 'Card B'),
      ],
    );

    expect(find.text('Card A'), findsOneWidget);
    expect(find.text('Card B'), findsOneWidget);
    expect(_inGroup('benefit-card:Card B', find.text('card-1-name')), findsOneWidget);
    expect(_inGroup('benefit-card:Card B', find.text('card-3-name')), findsOneWidget);
    expect(_inGroup('benefit-card:Card A', find.text('card-2-name')), findsOneWidget);
    // Card A is listed before Card B.
    expect(tester.getTopLeft(find.text('Card A')).dy, lessThan(tester.getTopLeft(find.text('Card B')).dy));
  });

  testWidgets('a model row carries no billing tag, the group header is the only place that names the billing', (tester) async {
    await _pumpView(
      tester,
      models: [
        _plan('plan-gpt', planNameZh: '专业版', planNameEn: 'Pro'),
        _plan('embed-1', task: ModelTask.embedding),
        _model('free-gpt', billingType: LlmModelBillingType.free),
        _payg('payg-1'),
        _card('card-1'),
      ],
    );

    // Every model is on the page...
    for (final name in ['plan-gpt-name', 'embed-1-name', 'free-gpt-name', 'payg-1-name', 'card-1-name']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    // ...none of its rows says free / plan / pay as you go, while each group title still does, once.
    for (final label in ['免费', '套餐', '按量计费']) {
      expect(_pill(label), findsNothing, reason: label);
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // The plan name was the tooltip of the tag; with the tag gone there is none.
    expect(find.byWidgetPredicate((w) => w is Tooltip && w.message == '专业版'), findsNothing);
  });

  testWidgets('attribute tags are the same ModalityChips as the model library', (tester) async {
    await _pumpView(
      tester,
      models: [
        _model(
          'vision',
          billingType: LlmModelBillingType.inPlan,
          inputModalities: [Modality.text, Modality.image],
        ),
        _plan('embed-1', task: ModelTask.embedding),
      ],
    );

    // Two chips for the chat model (text and image); the embedding model shows none.
    expect(find.byType(ModalityChip), findsNWidgets(2));
    expect(
      tester.getCenter(find.byType(ModalityChip).first).dy,
      closeTo(tester.getCenter(find.text('vision-name')).dy, 4),
    );
  });

  testWidgets('a model without a known billing type has no tag', (tester) async {
    await _pumpView(
      tester,
      models: [_model('m1'), _model('m2')],
    );

    expect(find.text('免费'), findsNothing);
    expect(find.text('套餐'), findsNothing);
    expect(find.text('按量计费'), findsNothing);
  });

  testWidgets('the group titles are localized and the rows carry no tag in English either', (tester) async {
    await _pumpView(
      tester,
      models: [
        _model('free-gpt', billingType: LlmModelBillingType.free),
        _plan('plan-gpt', planNameZh: '专业版', planNameEn: 'Pro'),
        _payg('payg-1'),
      ],
      locale: const Locale('en', 'US'),
    );

    expect(_titleOf('free', 'Free'), findsOneWidget);
    expect(_titleOf('plan', 'Plan'), findsOneWidget);
    expect(_titleOf('pay-as-you-go', 'Pay as you go'), findsOneWidget);
    for (final label in ['Free', 'Plan', 'Pay as you go']) {
      expect(_pill(label), findsNothing, reason: label);
    }
    expect(find.byWidgetPredicate((w) => w is Tooltip && w.message == 'Pro'), findsNothing);
  });

  testWidgets('a benefit card model is shown with its plain name and alias', (tester) async {
    await _pumpView(
      tester,
      models: [
        _plan('plan-gpt'),
        _card('card-1', alias: 'card-1-name'),
      ],
    );

    // Title and alias line are both plain; the card is not mixed into the model name.
    expect(find.text('card-1-name'), findsNWidgets(2));
    expect(find.text('plan-gpt-name'), findsOneWidget);
    expect(find.textContaining('Card A/'), findsNothing);
  });

  testWidgets('shows the models under their own group with the enabled count', (tester) async {
    await _pumpView(tester, models: _billingModels());

    // Card A: 1/2 (one is disabled), plan: 2/2, pay as you go: 1/1
    expect(find.text('1/2 已启用'), findsOneWidget);
    expect(find.text('2/2 已启用'), findsOneWidget);
    expect(find.text('1/1 已启用'), findsOneWidget);

    for (final name in [
      'plan-gpt-name',
      'embed-1-name',
      'card-1-name',
      'card-2-name',
      'payg-1-name',
    ]) {
      expect(find.text(name), findsOneWidget, reason: name);
    }

    // Expanded: only the models' own switches, the headers have none.
    expect(find.byType(Switch), findsNWidgets(5));
    expect(_switchesOf('benefit-card:Card A'), findsNWidgets(2));
  });

  testWidgets('the same model billed through two cards shows up in both groups', (tester) async {
    await _pumpView(
      tester,
      models: [_card('card-1'), _card('card-5', cardName: 'Card B')],
    );

    expect(find.text('Card A'), findsOneWidget);
    expect(find.text('Card B'), findsOneWidget);
    expect(find.text('card-1-name'), findsOneWidget);
    expect(find.text('card-5-name'), findsOneWidget);
  });

  testWidgets('tapping a header collapses only that group', (tester) async {
    final controller = await _pumpView(tester, models: _billingModels());

    await tester.tap(find.text('Card A'));
    await tester.pumpAndSettle();

    expect(controller.isPlatformGroupCollapsed('benefit-card:Card A'), isTrue);
    expect(find.text('card-1-name'), findsNothing);
    expect(find.text('card-2-name'), findsNothing);
    expect(find.text('plan-gpt-name'), findsOneWidget);
    expect(find.text('payg-1-name'), findsOneWidget);
    // The header and its count stay visible.
    expect(find.text('Card A'), findsOneWidget);
    expect(find.text('1/2 已启用'), findsOneWidget);

    await tester.tap(find.text('Card A'));
    await tester.pumpAndSettle();

    expect(controller.isPlatformGroupCollapsed('benefit-card:Card A'), isFalse);
    expect(find.text('card-1-name'), findsOneWidget);
  });

  testWidgets('a group header shows no hover tint and no splash', (tester) async {
    await _pumpView(tester, models: _billingModels());

    // How the effects themselves behave is covered with the header on its own (model_group_widgets_test);
    // here it is enough that every header of this page switched them off.
    final inkWells = tester.widgetList<InkWell>(find.descendant(
      of: find.byType(ModelGroupHeader),
      matching: find.byType(InkWell),
    ));
    expect(inkWells, hasLength(greaterThan(1)));
    for (final inkWell in inkWells) {
      expect(inkWell.splashFactory, NoSplash.splashFactory);
      for (final state in [WidgetState.hovered, WidgetState.pressed, WidgetState.focused]) {
        expect(inkWell.overlayColor?.resolve({state}), Colors.transparent, reason: '$state');
      }
    }
  });

  testWidgets('a group animates open and closed instead of cutting its models', (tester) async {
    await _pumpView(tester, models: _billingModels());

    final shell = _inGroup('benefit-card:Card A', find.byType(ModelGroupBodyShell));
    final full = tester.getSize(shell).height;

    await tester.tap(find.text('Card A'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));

    // Half way through collapsing: the models are still there, in a container that has shrunk.
    expect(find.text('card-1-name'), findsOneWidget);
    expect(tester.getSize(shell).height, lessThan(full));

    await tester.pumpAndSettle();
    expect(find.text('card-1-name'), findsNothing);
    expect(shell, findsNothing);

    await tester.tap(find.text('Card A'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));

    // Half way through expanding.
    expect(find.text('card-1-name'), findsOneWidget);
    expect(tester.getSize(shell).height, lessThan(full));

    await tester.pumpAndSettle();
    expect(tester.getSize(shell).height, full);
    // The other groups never moved on their own.
    expect(find.text('plan-gpt-name'), findsOneWidget);
  });

  testWidgets('the header switch only shows when collapsed and switches the whole group', (tester) async {
    final controller = await _pumpView(tester, models: _billingModels());

    expect(_switchesOf('benefit-card:Card A'), findsNWidgets(2));

    await tester.tap(find.text('Card A'));
    await tester.pumpAndSettle();

    // Collapsed: the header switch replaces the models' switches; it is on while any model is enabled.
    expect(_switchesOf('benefit-card:Card A'), findsOneWidget);
    expect(tester.widget<Switch>(_switchesOf('benefit-card:Card A')).value, isTrue);

    await tester.tap(_switchesOf('benefit-card:Card A'));
    await tester.pumpAndSettle();

    expect(find.text('0/2 已启用'), findsOneWidget);
    expect(tester.widget<Switch>(_switchesOf('benefit-card:Card A')).value, isFalse);
    expect(controller.remoteModels.where((m) => m.isBenefitCard).every((m) => m.isDisabled), isTrue);
    // Other groups are untouched.
    expect(controller.remoteModels.firstWhere((m) => m.id == 'payg-1').isDisabled, isFalse);
    expect(controller.remoteModels.firstWhere((m) => m.id == 'plan-gpt').isDisabled, isFalse);

    // All disabled: switching on enables the whole group again.
    await tester.tap(_switchesOf('benefit-card:Card A'));
    await tester.pumpAndSettle();

    expect(find.descendant(of: _headerOf('benefit-card:Card A'), matching: find.text('2/2 已启用')), findsOneWidget);
    expect(controller.platformModelsOfGroup('benefit-card:Card A').every((m) => !m.isDisabled), isTrue);
  });

  testWidgets("a model's own switch updates the group count", (tester) async {
    final controller = await _pumpView(tester, models: _billingModels());

    // Chat models first: plan-gpt, then the embedding model.
    expect(_switchesOf('plan'), findsNWidgets(2));
    expect(_switchesOf('pay-as-you-go'), findsNWidgets(1));
    await tester.tap(_switchesOf('plan').at(1));
    await tester.pumpAndSettle();

    expect(controller.remoteModels.firstWhere((m) => m.id == 'embed-1').isDisabled, isTrue);
    expect(find.text('1/2 已启用'), findsNWidgets(2)); // plan and Card A
    expect(find.text('1/1 已启用'), findsOneWidget); // pay as you go is untouched

    await tester.tap(_switchesOf('pay-as-you-go'));
    await tester.pumpAndSettle();

    expect(controller.remoteModels.firstWhere((m) => m.id == 'payg-1').isDisabled, isTrue);
    expect(find.text('0/1 已启用'), findsOneWidget);
  });

  testWidgets('benefit card models without a card name share one generic benefit card group', (tester) async {
    await _pumpView(
      tester,
      models: [_plan('plan-gpt'), _card('card-1', cardName: null), _card('card-2', cardName: '  ')],
    );

    expect(_titleOf('plan', '套餐'), findsOneWidget);
    // Titled as a benefit card, without a second "benefit card" tag next to it.
    expect(find.text('权益卡'), findsOneWidget);
    expect(find.text('按量计费'), findsNothing);
    expect(_inGroup('benefit-card', find.text('card-1-name')), findsOneWidget);
    expect(_inGroup('benefit-card', find.text('card-2-name')), findsOneWidget);
  });

  testWidgets('without any billing type the page keeps the flat layout', (tester) async {
    await _pumpView(
      tester,
      models: [_model('m1'), _model('m2', task: ModelTask.embedding)],
    );

    expect(find.text('m1-name'), findsOneWidget);
    expect(find.text('m2-name'), findsOneWidget);
    expect(find.byType(ModelGroupHeader), findsNothing);
    expect(find.text('其他'), findsNothing);
    expect(find.text('权益卡'), findsNothing);
    expect(find.textContaining('已启用'), findsNothing);
    // Each model keeps its own switch.
    expect(find.byType(Switch), findsNWidgets(2));
  });

  testWidgets('without any benefit card model the billing groups still have their headers', (tester) async {
    await _pumpView(
      tester,
      models: [
        _plan('plan-gpt'),
        _plan('embed-1', task: ModelTask.embedding),
        _payg('payg-1'),
      ],
    );

    expect(find.byType(ModelGroupHeader), findsNWidgets(2));
    expect(_titleOf('plan', '套餐'), findsOneWidget);
    expect(_titleOf('pay-as-you-go', '按量计费'), findsOneWidget);
    expect(find.text('权益卡'), findsNothing);
    expect(find.text('2/2 已启用'), findsOneWidget);
    expect(find.text('1/1 已启用'), findsOneWidget);
    expect(find.text('plan-gpt-name'), findsOneWidget);
    expect(find.text('embed-1-name'), findsOneWidget);
    expect(find.text('payg-1-name'), findsOneWidget);
    // Each model keeps its own switch.
    expect(find.byType(Switch), findsNWidgets(3));
  });

  testWidgets('a benefit card model arriving later regroups the page', (tester) async {
    final controller = await _pumpView(
      tester,
      models: [_plan('plan-gpt'), _payg('payg-1')],
    );
    expect(find.text('Card A'), findsNothing);

    controller.remoteModels.value = [
      _plan('plan-gpt'),
      _payg('payg-1'),
      _card('card-1'),
    ];
    await tester.pumpAndSettle();

    expect(find.text('Card A'), findsOneWidget);
    expect(_titleOf('pay-as-you-go', '按量计费'), findsOneWidget);
  });

  testWidgets('uses the English titles', (tester) async {
    await _pumpView(
      tester,
      models: _billingModels(),
      locale: const Locale('en', 'US'),
    );

    expect(find.text('General'), findsNothing);
    expect(_titleOf('plan', 'Plan'), findsOneWidget);
    expect(_titleOf('pay-as-you-go', 'Pay as you go'), findsOneWidget);
    expect(find.text('Card A'), findsOneWidget);
    expect(find.text('Benefit card'), findsOneWidget);
    expect(find.text('1/2 enabled'), findsOneWidget);
  });

  group('task sub-headers', () {
    // The task name comes from the runtime's own translations, which the app registers at startup but a
    // widget test does not, so compare against the same lookup instead of a literal.
    String label(ModelTask task, int count) =>
        'modelTaskSectionTitle'.trParams({'task': task.localizedDisplayName, 'count': '$count'});

    testWidgets('a group of several tasks names them, a card group of chat models does not', (tester) async {
      await _pumpView(tester, models: _billingModels());

      // Plan group: one chat model (plan-gpt) and one embedding model.
      expect(_inGroup('plan', find.text(label(ModelTask.chat, 1))), findsOneWidget);
      expect(_inGroup('plan', find.text(label(ModelTask.embedding, 1))), findsOneWidget);
      // Pay as you go and Card A only have chat models: nothing to tell apart.
      expect(_inGroup('pay-as-you-go', find.byType(ModelTaskSectionLabel)), findsNothing);
      expect(_inGroup('benefit-card:Card A', find.byType(ModelTaskSectionLabel)), findsNothing);
      expect(find.byType(ModelTaskSectionLabel), findsNWidgets(2));
    });

    testWidgets('a flat group of a single non-chat task still names it', (tester) async {
      await _pumpView(
        tester,
        models: [_model('m1', task: ModelTask.embedding)],
      );

      expect(find.text(label(ModelTask.embedding, 1)), findsOneWidget);
    });

    testWidgets('a flat group of chat models only has none', (tester) async {
      await _pumpView(
        tester,
        models: [_model('m1'), _model('m2')],
      );

      expect(find.byType(ModelTaskSectionLabel), findsNothing);
      expect(find.text('m1-name'), findsOneWidget);
      expect(find.text('m2-name'), findsOneWidget);
    });
  });

  testWidgets('a model note is not on the row, it shows once the mouse rests on the name', (tester) async {
    const note = 'Fast and cheap, good for everyday chat';
    await _pumpView(
      tester,
      models: [
        _model('plan-gpt', billingType: LlmModelBillingType.inPlan, description: note),
        _card('card-1', description: 'A card model note'),
        _plan('plan-plain'),
      ],
    );

    expect(find.text(note), findsNothing);
    expect(find.text('A card model note'), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1390, 2390));
    addTearDown(mouse.removePointer);

    await mouse.moveTo(tester.getCenter(find.text('plan-gpt-name')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(note), findsNothing);

    await tester.pump(kModelDescriptionTooltipDelay);
    await tester.pumpAndSettle();
    expect(find.text(note), findsOneWidget);

    // Every group shows its notes the same way, and a model without one shows none.
    await mouse.moveTo(tester.getCenter(find.text('card-1-name')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.pump(kModelDescriptionTooltipDelay);
    await tester.pumpAndSettle();
    expect(find.text(note), findsNothing);
    expect(find.text('A card model note'), findsOneWidget);

    await mouse.moveTo(tester.getCenter(find.text('plan-plain-name')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.pump(kModelDescriptionTooltipDelay * 2);
    await tester.pumpAndSettle();
    expect(find.text('A card model note'), findsNothing);
  });

  testWidgets('the group header stays pinned while its models scroll by', (tester) async {
    await _pumpView(
      tester,
      models: [
        for (var i = 0; i < 12; i++) _plan('plan-m$i'),
        _card('card-1'),
      ],
      size: const Size(760, 500),
    );

    final listTop = tester.getTopLeft(find.byType(CustomScrollView)).dy;
    double headerOffset() => tester.getTopLeft(_titleOf('plan', '套餐')).dy - listTop;

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();

    // The first models have scrolled out of the list, the header is still at its top.
    expect(tester.getTopLeft(find.text('plan-m0-name')).dy, lessThan(listTop));
    expect(headerOffset(), inInclusiveRange(0, kModelGroupHeaderExtent));
  });

  for (final locale in const [Locale('en', 'US'), Locale('zh', 'CN')]) {
    testWidgets('fits a narrow window without overflow (${locale.languageCode})', (tester) async {
      await _pumpView(
        tester,
        models: _billingModels(),
        locale: locale,
        size: const Size(760, 2400),
      );

      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Card A'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  }
}
