import 'package:agentos_api/agentos_api.dart' show LlmModelBillingType;
import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/services/remote/model/remote_model_dto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

RemoteModelDto _dto({
  String alias = '',
  LlmModelBillingType? billingType,
  String? cardName,
  String? planNameZh,
  String? planNameEn,
}) =>
    RemoteModelDto(
      id: 'binding-1',
      name: 'gpt-x',
      alias: alias,
      billingType: billingType,
      cardName: cardName,
      planNameZh: planNameZh,
      planNameEn: planNameEn,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RemoteModelDto billing fields', () {
    Map<String, dynamic> json(Map<String, dynamic> extra) => {
          'id': 'binding-1',
          'name': 'gpt-x',
          ...extra,
        };

    test('parse the four billing fields of the server model list', () {
      final card = RemoteModelDto.fromJson(json({
        'billingType': 'benefit card',
        'cardName': ' Card A ',
      }));
      expect(card.billingType, LlmModelBillingType.benefitCard);
      expect(card.cardName, 'Card A');
      expect(card.planNameZh, isNull);
      expect(card.planNameEn, isNull);

      final plan = RemoteModelDto.fromJson(json({
        'billingType': 'in plan',
        'planNameZh': '专业版',
        'planNameEn': 'Pro',
      }));
      expect(plan.billingType, LlmModelBillingType.inPlan);
      expect(plan.planNameZh, '专业版');
      expect(plan.planNameEn, 'Pro');
      expect(plan.cardName, isNull);
    });

    test('every wire value of billingType is understood', () {
      expect(
        {
          for (final wire in ['free', 'in plan', 'pay as you go', 'benefit card'])
            wire: RemoteModelDto.fromJson(json({'billingType': wire})).billingType,
        },
        {
          'free': LlmModelBillingType.free,
          'in plan': LlmModelBillingType.inPlan,
          'pay as you go': LlmModelBillingType.payAsYouGo,
          'benefit card': LlmModelBillingType.benefitCard,
        },
      );
    });

    test('an open-source server omits them all', () {
      final dto = RemoteModelDto.fromJson(json({}));

      expect(dto.billingType, isNull);
      expect(dto.cardName, isNull);
      expect(dto.planNameZh, isNull);
      expect(dto.planNameEn, isNull);
    });

    test('unknown or blank values read as missing', () {
      final dto = RemoteModelDto.fromJson(json({
        'billingType': 'plan',
        'cardName': '  ',
        'planNameZh': '',
      }));

      expect(dto.billingType, isNull);
      expect(dto.cardName, isNull);
      expect(dto.planNameZh, isNull);
    });
  });

  group('ModelInfo benefit card fields', () {
    test('a benefit card model keeps its plain name and alias and records its card', () {
      final info = ModelInfo.fromRemoteModelDto(
        _dto(alias: 'gpt', billingType: LlmModelBillingType.benefitCard, cardName: 'Card A'),
      );

      expect(info.isBenefitCard, isTrue);
      expect(info.billingType, LlmModelBillingType.benefitCard);
      expect(info.cardName, 'Card A');
      expect(info.name, 'gpt-x');
      expect(info.displayName, 'gpt-x');
      expect(info.alias, 'gpt');
    });

    test('the alias defaults to the plain name', () {
      final info = ModelInfo.fromRemoteModelDto(
        _dto(billingType: LlmModelBillingType.benefitCard, cardName: 'Card A'),
      );

      expect(info.alias, 'gpt-x');
      expect(info.toRemoteRecord().alias, 'gpt-x');
    });

    test('only a benefit card billing type makes a benefit card model', () {
      for (final type in LlmModelBillingType.values) {
        final info = ModelInfo.fromRemoteModelDto(_dto(billingType: type));

        expect(info.isBenefitCard, type == LlmModelBillingType.benefitCard, reason: type.wireName);
      }
      expect(ModelInfo.fromRemoteModelDto(_dto()).isBenefitCard, isFalse);
    });

    test('the card name may be missing while the model is a benefit card model', () {
      final info = ModelInfo.fromRemoteModelDto(_dto(billingType: LlmModelBillingType.benefitCard));

      expect(info.isBenefitCard, isTrue);
      expect(info.cardName, isNull);
    });

    test('the card is kept by the persistent record round trip', () {
      final info = ModelInfo.fromRemoteModelDto(
        _dto(billingType: LlmModelBillingType.benefitCard, cardName: 'Card A'),
      );

      final record = info.toRemoteRecord();
      expect(record.billingType, LlmModelBillingType.benefitCard);
      expect(record.cardName, 'Card A');
      // The stored name stays plain.
      expect(record.name, 'gpt-x');

      final restored = ModelInfo.fromRemoteRecord(record);
      expect(restored.isBenefitCard, isTrue);
      expect(restored.cardName, 'Card A');
    });

    test('a record without billing fields restores to a model without any', () {
      final record = ModelInfo.fromRemoteModelDto(_dto()).toRemoteRecord();

      expect(record.billingType, isNull);
      expect(record.cardName, isNull);
      expect(record.planNameZh, isNull);
      expect(record.planNameEn, isNull);

      final restored = ModelInfo.fromRemoteRecord(record);
      expect(restored.isBenefitCard, isFalse);
      expect(restored.billingType, isNull);
    });
  });

  group('ModelInfo billing type', () {
    test('a system model keeps its billing type through the persistent record round trip', () {
      for (final type in LlmModelBillingType.values) {
        final info = ModelInfo.fromRemoteModelDto(_dto(billingType: type));

        expect(info.billingType, type);
        final record = info.toRemoteRecord();
        expect(record.billingType, type);
        expect(ModelInfo.fromRemoteRecord(record).billingType, type);
      }
    });

    test('the billing type is unknown unless the server sent it', () {
      final info = ModelInfo.fromRemoteModelDto(_dto());

      expect(info.billingType, isNull);
      expect(info.toRemoteRecord().billingType, isNull);
    });
  });

  group('ModelInfo plan names', () {
    tearDown(() => Get.locale = null);

    ModelInfo plan({String? zh, String? en}) => ModelInfo.fromRemoteModelDto(
          _dto(billingType: LlmModelBillingType.inPlan, planNameZh: zh, planNameEn: en),
        );

    test('are kept by the persistent record round trip', () {
      final info = plan(zh: '专业版', en: 'Pro');

      final restored = ModelInfo.fromRemoteRecord(info.toRemoteRecord());

      expect(restored.planNameZh, '专业版');
      expect(restored.planNameEn, 'Pro');
    });

    test('the plan name follows the current language', () {
      final info = plan(zh: '专业版', en: 'Pro');

      Get.locale = const Locale('zh', 'CN');
      expect(info.localizedPlanName, '专业版');

      Get.locale = const Locale('en', 'US');
      expect(info.localizedPlanName, 'Pro');
    });

    test('fall back to the other language, or to none', () {
      Get.locale = const Locale('zh', 'CN');
      expect(plan(en: 'Pro').localizedPlanName, 'Pro');

      Get.locale = const Locale('en', 'US');
      expect(plan(zh: '专业版').localizedPlanName, '专业版');
      expect(plan().localizedPlanName, isNull);
    });
  });
}
