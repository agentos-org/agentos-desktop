import 'package:agentos_api/agentos_api.dart' show LlmModelBillingType;
import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/apps/model_manager/models/platform_model_group.dart';
import 'package:agentos_desktop/services/remote/model/remote_model_dto.dart';
import 'package:flutter_test/flutter_test.dart';

/// Skip the heavyweight initialization of [ModelManagerController] (system info / Hive / download recovery, etc.),
/// keeping only the platform model state and methods.
class _TestModelManagerController extends ModelManagerController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

ModelInfo _model(
  String id, {
  LlmModelBillingType? billingType,
  String? cardName,
}) =>
    ModelInfo(
      id: id,
      name: '$id-name',
      description: '',
      size: '',
      parameters: '',
      isRemote: true,
      billingType: billingType,
      cardName: cardName,
    );

ModelInfo _card(String id, String cardName) =>
    _model(id, billingType: LlmModelBillingType.benefitCard, cardName: cardName);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ModelManagerController controller;

  setUp(() {
    controller = _TestModelManagerController();
    controller.remoteModels.value = [
      _model('plan-gpt', billingType: LlmModelBillingType.inPlan),
      _card('card-1', 'Card A'),
      _card('card-2', 'Card A'),
      _card('card-3', 'Card B'),
      _model('payg-1', billingType: LlmModelBillingType.payAsYouGo),
    ];
  });

  tearDown(() {
    // ignore: invalid_use_of_protected_member
    controller.onClose();
  });

  List<String> idsOf(String groupKey) =>
      controller.platformModelsOfGroup(groupKey).map((m) => m.id).toList();

  group('platformModelGroups', () {
    test('are derived from the billing fields of the models alone', () {
      expect(controller.platformModelGroups.map((g) => g.key), [
        'plan',
        'pay-as-you-go',
        'benefit-card:Card A',
        'benefit-card:Card B',
      ]);
      expect(idsOf('plan'), ['plan-gpt']);
      expect(idsOf('pay-as-you-go'), ['payg-1']);
      expect(idsOf('benefit-card:Card A'), ['card-1', 'card-2']);
      expect(idsOf('benefit-card:Card B'), ['card-3']);
      // The user has no free model: there is no free group, not even an empty one.
      expect(idsOf('free'), isEmpty);
    });

    test('follow the models as they change', () {
      controller.remoteModels.removeWhere((m) => m.cardName == 'Card B');

      expect(controller.platformModelGroups.map((g) => g.key), [
        'plan',
        'pay-as-you-go',
        'benefit-card:Card A',
      ]);

      controller.remoteModels.removeWhere((m) => m.billingType == LlmModelBillingType.inPlan);
      controller.remoteModels.add(_model('free-1', billingType: LlmModelBillingType.free));

      expect(controller.platformModelGroups.map((g) => g.key), [
        'free',
        'pay-as-you-go',
        'benefit-card:Card A',
      ]);
    });

    test('clearing the platform models leaves no group', () {
      controller.clearRemoteModels();

      expect(controller.remoteModels, isEmpty);
      expect(controller.platformModelGroups, isEmpty);
    });

    test('group keys stay stable across rebuilds', () {
      final first = controller.platformModelGroups.map((g) => g.key).toList();

      controller.remoteModels.refresh();

      expect(controller.platformModelGroups.map((g) => g.key).toList(), first);
      expect(
        controller.platformModelGroups.map((g) => g.kind).toSet(),
        containsAll([
          PlatformModelGroupKind.benefitCard,
          PlatformModelGroupKind.plan,
          PlatformModelGroupKind.payAsYouGo,
        ]),
      );
    });
  });

  group('collapsing', () {
    test('toggles one group without touching the others', () {
      expect(controller.isPlatformGroupCollapsed('plan'), isFalse);

      controller.togglePlatformGroupCollapsed('plan');

      expect(controller.isPlatformGroupCollapsed('plan'), isTrue);
      expect(controller.isPlatformGroupCollapsed('pay-as-you-go'), isFalse);
      expect(controller.isPlatformGroupCollapsed('benefit-card:Card A'), isFalse);

      controller.togglePlatformGroupCollapsed('plan');

      expect(controller.isPlatformGroupCollapsed('plan'), isFalse);
    });

    test('is independent of the app model collapse state', () {
      controller.togglePlatformGroupCollapsed('plan');

      expect(controller.collapsedAppKeys, isEmpty);
    });
  });

  group('setPlatformModelsDisabledOfGroup', () {
    bool disabled(String id) =>
        controller.remoteModels.firstWhere((m) => m.id == id).isDisabled;

    test('disables only the models of the given group', () async {
      await controller.setPlatformModelsDisabledOfGroup('benefit-card:Card A', true);

      expect(disabled('card-1'), isTrue);
      expect(disabled('card-2'), isTrue);
      expect(disabled('card-3'), isFalse);
      expect(disabled('plan-gpt'), isFalse);
      expect(disabled('payg-1'), isFalse);
    });

    test('the plan and the pay-as-you-go groups are switched on their own', () async {
      await controller.setPlatformModelsDisabledOfGroup('plan', true);

      expect(disabled('plan-gpt'), isTrue);
      expect(disabled('payg-1'), isFalse);
      expect(disabled('card-1'), isFalse);
      expect(disabled('card-3'), isFalse);

      await controller.setPlatformModelsDisabledOfGroup('pay-as-you-go', true);

      expect(disabled('plan-gpt'), isTrue);
      expect(disabled('payg-1'), isTrue);
      expect(disabled('card-1'), isFalse);
      expect(disabled('card-3'), isFalse);
    });

    test('enables them again and keeps an unrelated disabled model as it is', () async {
      controller.remoteModels.firstWhere((m) => m.id == 'card-3').isDisabled = true;
      await controller.setPlatformModelsDisabledOfGroup('benefit-card:Card A', true);

      await controller.setPlatformModelsDisabledOfGroup('benefit-card:Card A', false);

      expect(disabled('card-1'), isFalse);
      expect(disabled('card-2'), isFalse);
      expect(disabled('card-3'), isTrue);
    });

    test('notifies listeners only when something changed', () async {
      var notifications = 0;
      final worker = controller.remoteModels.listen((_) => notifications++);
      addTearDown(worker.cancel);

      await controller.setPlatformModelsDisabledOfGroup('pay-as-you-go', false);
      await Future<void>.delayed(Duration.zero);
      expect(notifications, 0);

      await controller.setPlatformModelsDisabledOfGroup('pay-as-you-go', true);
      await Future<void>.delayed(Duration.zero);
      expect(notifications, 1);
    });

    test('an unknown group changes nothing', () async {
      await controller.setPlatformModelsDisabledOfGroup('benefit-card:zzz', true);

      expect(controller.remoteModels.any((m) => m.isDisabled), isFalse);
      expect(controller.platformModelsOfGroup('benefit-card:zzz'), isEmpty);
    });

    test('the disabled models are left out of the kernel model list', () async {
      await controller.setPlatformModelsDisabledOfGroup('benefit-card:Card A', true);

      expect(
        controller.allRemoteModels.map((m) => m.id),
        ['plan-gpt', 'card-3', 'payg-1'],
      );
    });
  });

  group('buildPlatformModels', () {
    const baseUrl = 'https://example.test/v1';

    /// The list of `GET /modelkit/system/models`; the same model is listed once per way of billing it.
    const dtos = [
      RemoteModelDto(
        id: 'plan-binding',
        name: 'gpt',
        billingType: LlmModelBillingType.inPlan,
        planNameZh: '专业版',
        planNameEn: 'Pro',
      ),
      RemoteModelDto(
        id: 'card-binding',
        name: 'gpt',
        billingType: LlmModelBillingType.benefitCard,
        cardName: 'Card A',
      ),
      RemoteModelDto(
        id: 'payg-binding',
        name: 'gpt',
        billingType: LlmModelBillingType.payAsYouGo,
      ),
      RemoteModelDto(id: 'plain-binding', name: 'gpt'),
    ];

    test('the billing fields come straight from the server list', () {
      final models = {
        for (final m in controller.buildPlatformModels(dtos, baseUrl: baseUrl)) m.id: m,
      };

      expect(models['plan-binding']!.billingType, LlmModelBillingType.inPlan);
      expect(models['plan-binding']!.planNameZh, '专业版');
      expect(models['plan-binding']!.planNameEn, 'Pro');
      expect(models['plan-binding']!.cardName, isNull);

      expect(models['card-binding']!.isBenefitCard, isTrue);
      expect(models['card-binding']!.cardName, 'Card A');

      expect(models['payg-binding']!.billingType, LlmModelBillingType.payAsYouGo);
      expect(models['plain-binding']!.billingType, isNull);
    });

    test('names and aliases are never touched and the base url is applied', () {
      final models = controller.buildPlatformModels(dtos, baseUrl: baseUrl);

      expect(models.map((m) => m.name).toSet(), {'gpt'});
      expect(models.map((m) => m.displayName).toSet(), {'gpt'});
      expect(models.map((m) => m.alias).toSet(), {'gpt'});
      expect(models.every((m) => m.baseUrl == baseUrl), isTrue);
    });

    test('the built models group by their own fields, with no other lookup', () {
      controller.remoteModels.value = controller.buildPlatformModels(dtos, baseUrl: baseUrl);

      expect(controller.platformModelGroups.map((g) => g.key), [
        'plan',
        'pay-as-you-go',
        'other',
        'benefit-card:Card A',
      ]);
      expect(idsOf('plan'), ['plan-binding']);
      expect(idsOf('pay-as-you-go'), ['payg-binding']);
      expect(idsOf('other'), ['plain-binding']);
      expect(idsOf('benefit-card:Card A'), ['card-binding']);
    });

    test('platform refresh and cache preserve endpoints by binding id', () {
      const chat = '/v1/chat/completions';
      const responses = '/v1/responses';
      final models = controller.buildPlatformModels([
        RemoteModelDto.fromJson({
          'id': 'payg-binding',
          'name': 'gpt',
          'alias': 'default-alias',
          'endpointProtocol': chat,
        }),
        RemoteModelDto.fromJson({
          'id': 'card-binding',
          'name': 'gpt',
          'alias': 'card-alias',
          'modelEndpoints': [chat, responses],
          'endpointProtocol': '/v1/messages',
          'billingType': 'benefit card',
          'cardName': 'Card A',
        }),
      ], baseUrl: baseUrl);

      final restored = [
        for (final model in models)
          ModelInfo.fromRemoteRecord(
            model.toRemoteRecord(),
            keepDescription: false,
          ),
      ];
      expect(restored[0].id, 'payg-binding');
      expect(restored[0].modelEndpoints, [chat]);
      expect(restored[1].id, 'card-binding');
      expect(restored[1].modelEndpoints, [chat, responses]);
      expect(restored.map((model) => model.displayName), ['gpt', 'gpt']);
      expect(restored[1].toRemoteJson()['modelEndpoints'], [chat, responses]);
    });

    test('no model of any billing kind has a description, whatever the server sends', () {
      final models = controller.buildPlatformModels([
        for (final billingType in ['in plan', 'free', 'pay as you go', 'benefit card', null])
          RemoteModelDto.fromJson({
            'id': 'binding-$billingType',
            'name': 'gpt',
            'description': 'A note from the server',
            if (billingType != null) 'billingType': billingType,
            if (billingType == 'benefit card') 'cardName': 'Card A',
          }),
      ]);

      expect(models, hasLength(5));
      expect(models.every((m) => m.description.isEmpty && m.descriptionZh.isEmpty), isTrue);
    });

    test('the disabled choice of known models is kept', () {
      controller.remoteModels.value = [
        _card('card-binding', 'Card A')..isDisabled = true,
        _model('plan-binding', billingType: LlmModelBillingType.inPlan),
      ];

      final models = controller.buildPlatformModels(dtos);

      expect(models.firstWhere((m) => m.id == 'card-binding').isDisabled, isTrue);
      expect(models.where((m) => m.id != 'card-binding').any((m) => m.isDisabled), isFalse);
    });

    test('a server without billing gives plain models and a flat group', () {
      controller.remoteModels.value = controller.buildPlatformModels(const [
        RemoteModelDto(id: 'm1', name: 'one'),
        RemoteModelDto(id: 'm2', name: 'two'),
      ]);

      expect(controller.platformModelGroups.map((g) => g.kind), [PlatformModelGroupKind.platform]);
    });

    test('the billing fields survive the model cache round trip', () {
      final models = controller.buildPlatformModels(dtos);

      final restored = models.map((m) => ModelInfo.fromRemoteRecord(m.toRemoteRecord())).toList();

      for (var i = 0; i < models.length; i++) {
        expect(restored[i].billingType, models[i].billingType, reason: models[i].id);
        expect(restored[i].cardName, models[i].cardName, reason: models[i].id);
        expect(restored[i].planNameZh, models[i].planNameZh, reason: models[i].id);
        expect(restored[i].planNameEn, models[i].planNameEn, reason: models[i].id);
      }
    });
  });
}
