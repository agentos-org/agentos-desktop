import 'package:agentos_api/agentos_api.dart' show LlmModelBillingType;
import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/apps/model_manager/models/platform_model_group.dart';
import 'package:agentos_runtime/agentos_runtime.dart' show ModelTask;
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

ModelInfo _model(
  String id, {
  String? name,
  ModelTask task = ModelTask.chat,
  LlmModelBillingType? billingType,
  String? cardName,
  String? planNameZh,
  String? planNameEn,
}) =>
    ModelInfo(
      id: id,
      name: name ?? '$id-name',
      description: '',
      size: '',
      parameters: '',
      task: task,
      isRemote: true,
      billingType: billingType,
      cardName: cardName,
      planNameZh: planNameZh,
      planNameEn: planNameEn,
    );

ModelInfo _card(String id, String? cardName) =>
    _model(id, billingType: LlmModelBillingType.benefitCard, cardName: cardName);

ModelInfo _free(String id) => _model(id, billingType: LlmModelBillingType.free);

ModelInfo _plan(String id, {ModelTask task = ModelTask.chat, String? planNameZh, String? planNameEn}) => _model(
      id,
      task: task,
      billingType: LlmModelBillingType.inPlan,
      planNameZh: planNameZh,
      planNameEn: planNameEn,
    );

ModelInfo _payg(String id) => _model(id, billingType: LlmModelBillingType.payAsYouGo);

List<String> _ids(PlatformModelGroup group) => group.models.map((m) => m.id).toList();

void main() {
  test('no models give no groups', () {
    expect(groupPlatformModels(const []), isEmpty);
  });

  test('models without any billing type (open-source server) stay in one generic group', () {
    final groups = groupPlatformModels([_model('m1'), _model('m2')]);

    expect(groups, hasLength(1));
    expect(groups.single.kind, PlatformModelGroupKind.platform);
    expect(groups.single.key, PlatformModelGroup.platformKey);
    expect(_ids(groups.single), ['m1', 'm2']);
  });

  test('a generic group without billing keeps the order of the server', () {
    final groups = groupPlatformModels([_model('m3'), _model('m1'), _model('m2')]);

    expect(groups.single.kind, PlatformModelGroupKind.platform);
    expect(_ids(groups.single), ['m3', 'm1', 'm2']);
  });

  test('the models are split by billing type into the free, plan and pay-as-you-go groups', () {
    final groups = groupPlatformModels([
      _payg('p1'),
      _free('f1'),
      _plan('i1'),
      _free('f2'),
      _payg('p2'),
      _plan('i2'),
    ]);

    expect(groups.map((g) => g.kind), [
      PlatformModelGroupKind.free,
      PlatformModelGroupKind.plan,
      PlatformModelGroupKind.payAsYouGo,
    ]);
    expect(groups.map((g) => g.key), ['free', 'plan', 'pay-as-you-go']);
    // The models of one billing type keep the order of the server.
    expect(_ids(groups[0]), ['f1', 'f2']);
    expect(_ids(groups[1]), ['i1', 'i2']);
    expect(_ids(groups[2]), ['p1', 'p2']);
    expect(groups.map((g) => g.cardName), everyElement(isNull));
  });

  test('a group without models is left out', () {
    expect(groupPlatformModels([_free('f1'), _payg('p1')]).map((g) => g.key), ['free', 'pay-as-you-go']);
    expect(groupPlatformModels([_plan('i1')]).map((g) => g.key), ['plan']);
    expect(groupPlatformModels([_free('f1'), _plan('i1')]).map((g) => g.key), ['free', 'plan']);
    expect(groupPlatformModels([_payg('p1')]).map((g) => g.key), ['pay-as-you-go']);
  });

  test('a group is never empty and keeps models of every task', () {
    final groups = groupPlatformModels([_plan('i1'), _plan('i2', task: ModelTask.embedding)]);

    expect(groups, hasLength(1));
    expect(groups.single.kind, PlatformModelGroupKind.plan);
    expect(groups.single.models, isNotEmpty);
    expect(_ids(groups.single), ['i1', 'i2']);
  });

  test('one billing type is enough to make the list billing aware, the others go to the other group', () {
    final groups = groupPlatformModels([_model('m1'), _plan('m2')]);

    expect(groups.map((g) => g.key), ['plan', 'other']);
    expect(groups.map((g) => g.kind), [PlatformModelGroupKind.plan, PlatformModelGroupKind.other]);
    expect(_ids(groups[0]), ['m2']);
    expect(_ids(groups[1]), ['m1']);
  });

  test('the billing groups come first, then one group per card', () {
    final groups = groupPlatformModels([
      _card('c1', 'Pro card'),
      _payg('p1'),
      _free('f1'),
      _card('c2', 'alpha card'),
      _plan('i1'),
      _model('u1'),
      _card('c3', 'Pro card'),
    ]);

    expect(groups.map((g) => g.key), [
      'free',
      'plan',
      'pay-as-you-go',
      'other',
      'benefit-card:alpha card',
      'benefit-card:Pro card',
    ]);
    expect(groups.map((g) => g.kind), [
      PlatformModelGroupKind.free,
      PlatformModelGroupKind.plan,
      PlatformModelGroupKind.payAsYouGo,
      PlatformModelGroupKind.other,
      PlatformModelGroupKind.benefitCard,
      PlatformModelGroupKind.benefitCard,
    ]);
    expect(_ids(groups[0]), ['f1']);
    expect(_ids(groups[1]), ['i1']);
    expect(_ids(groups[2]), ['p1']);
    expect(_ids(groups[3]), ['u1']);
    expect(_ids(groups[4]), ['c2']);
    expect(_ids(groups[5]), ['c1', 'c3']);
    expect(groups.map((g) => g.cardName), [null, null, null, null, 'alpha card', 'Pro card']);
  });

  test('grouping does not reorder the given list or the card groups', () {
    final input = [
      _payg('p1'),
      _free('f1'),
      _card('c2', 'Card B'),
      _card('c1', 'Card B'),
    ];

    final groups = groupPlatformModels(input);

    expect(input.map((m) => m.id), ['p1', 'f1', 'c2', 'c1']);
    expect(groups.map((g) => g.key), ['free', 'pay-as-you-go', 'benefit-card:Card B']);
    expect(_ids(groups[2]), ['c2', 'c1']);
  });

  test('cards are told apart by their name only and ordered by it, ignoring case', () {
    final groups = groupPlatformModels([
      _card('c1', 'beta'),
      _card('c2', 'Alpha'),
      _card('c3', 'beta'),
    ]);

    expect(groups.map((g) => g.cardName), ['Alpha', 'beta']);
    expect(groups.map((g) => g.kind), everyElement(PlatformModelGroupKind.benefitCard));
    expect(_ids(groups[1]), ['c1', 'c3']);
  });

  test('the same plain model name in the plan and in a card is listed in both groups', () {
    final groups = groupPlatformModels([
      _model('plan-binding', name: 'gpt', billingType: LlmModelBillingType.inPlan),
      _model('card-binding', name: 'gpt', billingType: LlmModelBillingType.benefitCard, cardName: 'Card A'),
    ]);

    expect(groups.map((g) => g.key), ['plan', 'benefit-card:Card A']);
    expect(groups.map((g) => g.models.single.name), ['gpt', 'gpt']);
    expect(groups.map((g) => g.models.single.id), ['plan-binding', 'card-binding']);
  });

  test('benefit card models without a card name get a group of their own, after the named cards', () {
    final groups = groupPlatformModels([
      _card('c1', null),
      _card('c2', '   '),
      _card('c3', 'Card A'),
      _plan('i1'),
    ]);

    expect(groups.map((g) => g.key), ['plan', 'benefit-card:Card A', 'benefit-card']);
    expect(groups.last.kind, PlatformModelGroupKind.benefitCard);
    expect(groups.last.cardName, isNull);
    expect(_ids(groups.last), ['c1', 'c2']);
  });

  test('a user with benefit card models only has no billing group', () {
    final groups = groupPlatformModels([_card('c1', 'Card A')]);

    expect(groups.map((g) => g.key), ['benefit-card:Card A']);
  });

  group('planName', () {
    tearDown(() => Get.locale = null);

    PlatformModelGroup planGroup(List<ModelInfo> models) =>
        groupPlatformModels(models).firstWhere((g) => g.kind == PlatformModelGroupKind.plan);

    test('is the plan name of the models, in the current language', () {
      final group = planGroup([
        _plan('i1', planNameZh: '专业版', planNameEn: 'Pro'),
        _plan('i2', task: ModelTask.embedding, planNameZh: '专业版', planNameEn: 'Pro'),
      ]);

      Get.locale = const Locale('zh', 'CN');
      expect(group.planName, '专业版');

      Get.locale = const Locale('en', 'US');
      expect(group.planName, 'Pro');
    });

    test('lists different plan names once each, in the order of the models', () {
      Get.locale = const Locale('en', 'US');
      final group = planGroup([
        _plan('i1', planNameEn: 'Pro'),
        _plan('i2', planNameEn: 'Max'),
        _plan('i3', planNameEn: 'Pro'),
        _plan('i4'),
      ]);

      expect(group.planName, 'Pro / Max');
    });

    test('is null when the server named no plan', () {
      expect(planGroup([_plan('i1'), _plan('i2', planNameZh: '  ')]).planName, isNull);
    });

    test('is null for the other kinds of group, even if their models carry a plan name', () {
      Get.locale = const Locale('en', 'US');
      final groups = groupPlatformModels([
        _plan('i1', planNameEn: 'Pro'),
        _model('f1', billingType: LlmModelBillingType.free, planNameEn: 'Free'),
        _payg('p1'),
        _card('c1', 'Card A'),
      ]);

      for (final group in groups.where((g) => g.kind != PlatformModelGroupKind.plan)) {
        expect(group.planName, isNull, reason: group.key);
      }
    });
  });

  test('the groups keep the model objects so enabled state is shared', () {
    final model = _card('c1', 'Card A');
    final groups = groupPlatformModels([model]);

    expect(identical(groups.single.models.single, model), isTrue);
  });
}
