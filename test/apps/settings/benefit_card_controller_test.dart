import 'dart:async';

import 'package:agentos_desktop/apps/settings/controllers/benefit_card_controller.dart';
import 'package:agentos_desktop/services/finance/finance_models.dart';
import 'package:agentos_desktop/services/finance/finance_repository.dart';
import 'package:agentos_desktop/services/remote/remote_api_exception.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_finance_repository.dart';

const _proCard = UserBenefitCard(
  cardId: 'c1',
  cardName: 'Pro card',
  enabled: true,
  baseUrl: 'https://www.agent-os.net/agentos-server',
);

const _teamCard = UserBenefitCard(
  cardId: 'c2',
  cardName: 'Team card',
  enabled: true,
);

const _someSavings = SavingsSummary(
  todayFen: '1.5',
  weekFen: '20',
  monthFen: '300.25',
);

void main() {
  late FakeFinanceRepository repository;
  late BenefitCardController controller;

  setUp(() {
    repository = FakeFinanceRepository();
    controller = BenefitCardController(repository);
  });

  tearDown(() => controller.dispose());

  group('load', () {
    test('loads the cards and the savings overview', () async {
      repository
        ..benefitCards = [_proCard, _teamCard]
        ..savingsSummary = _someSavings;
      expect(controller.hasLoaded, isFalse);

      await controller.load();

      expect(controller.hasLoaded, isTrue);
      expect(controller.isLoading, isFalse);
      expect(controller.cards.map((c) => c.cardId), ['c1', 'c2']);
      expect(controller.savings!.monthFen, '300.25');
      expect(controller.cardsError, isNull);
      expect(controller.savingsFailed, isFalse);
    });

    test('reports that it is loading while the requests run', () async {
      final gate = Completer<void>();
      repository.benefitCardsGate = () => gate.future;
      final states = <bool>[];
      controller.addListener(() => states.add(controller.isLoading));

      final loading = controller.load();
      expect(controller.isLoading, isTrue);
      gate.complete();
      await loading;

      expect(states, [true, false]);
    });

    test('the section stays hidden until the first load is done', () async {
      repository.benefitCards = [_proCard];
      expect(controller.isVisible, isFalse);

      await controller.load();

      expect(controller.isVisible, isTrue);
    });

    test('no cards and nothing saved keep the section hidden', () async {
      await controller.load();

      expect(controller.cards, isEmpty);
      expect(controller.isVisible, isFalse);
    });

    test('savings without cards are still worth showing', () async {
      repository.savingsSummary = _someSavings;
      await controller.load();

      expect(controller.cards, isEmpty);
      expect(controller.isVisible, isTrue);
    });

    test('cards without savings are shown', () async {
      repository.benefitCards = [_proCard];
      await controller.load();

      expect(controller.savings!.isZero, isTrue);
      expect(controller.isVisible, isTrue);
    });

    test('a server without these endpoints keeps the section hidden', () async {
      repository
        ..benefitCardsError = const FinanceUnsupportedException()
        ..savingsSummaryError = const FinanceUnsupportedException();

      await controller.load();

      expect(controller.cardsError, isNull);
      expect(controller.savingsFailed, isFalse);
      expect(controller.isVisible, isFalse);
    });

    test('a failing card list is reported and keeps the section visible', () async {
      repository.benefitCardsError = const RemoteApiException(
        httpStatus: 500,
        message: 'server is down',
      );

      await controller.load();

      expect(controller.cardsError, 'server is down');
      expect(controller.cards, isEmpty);
      expect(controller.isVisible, isTrue);
    });

    test('a retry after a failure brings the cards back', () async {
      repository
        ..benefitCards = [_proCard]
        ..benefitCardsError = Exception('offline');
      await controller.load();
      expect(controller.cardsError, 'offline');

      repository.benefitCardsError = null;
      await controller.load();

      expect(controller.cardsError, isNull);
      expect(controller.cards, hasLength(1));
    });

    test('a failing savings overview does not hide the cards', () async {
      repository
        ..benefitCards = [_proCard]
        ..savingsSummaryError = Exception('offline');

      await controller.load();

      expect(controller.savingsFailed, isTrue);
      expect(controller.savings, isNull);
      expect(controller.cards, hasLength(1));
      expect(controller.cardsError, isNull);
    });

    test('a failed savings overview alone is still shown so it can be retried', () async {
      repository.savingsSummaryError = Exception('offline');

      await controller.load();

      expect(controller.isVisible, isTrue);
    });

    test('a failed reload keeps the data loaded before', () async {
      repository
        ..benefitCards = [_proCard]
        ..savingsSummary = _someSavings;
      await controller.load();

      repository
        ..benefitCardsError = Exception('offline')
        ..savingsSummaryError = Exception('offline');
      await controller.load();

      expect(controller.cards, hasLength(1));
      expect(controller.cardsError, isNull, reason: 'older data is still shown');
      expect(controller.savings!.todayFen, '1.5');
      expect(controller.savingsFailed, isTrue);
    });

    test('losing the login drops everything', () async {
      repository
        ..benefitCards = [_proCard]
        ..savingsSummary = _someSavings;
      await controller.load();

      repository.benefitCardsError = const RemoteAuthException(
        RemoteAuthFailure.notAuthenticated,
        'Not logged in',
      );
      await controller.load();

      expect(controller.cards, isEmpty);
      expect(controller.savings, isNull);
      expect(controller.cardsError, 'Not logged in');
    });

    test('only the latest load applies', () async {
      repository.benefitCards = [_proCard];
      final gate = Completer<void>();
      repository.benefitCardsGate = () => gate.future;
      final slow = controller.load();

      repository
        ..benefitCardsGate = null
        ..benefitCards = [_teamCard];
      await controller.load();
      expect(controller.cards.map((c) => c.cardId), ['c2']);

      gate.complete();
      await slow;

      expect(
        controller.cards.map((c) => c.cardId),
        ['c2'],
        reason: 'the outdated response must not overwrite newer data',
      );
    });

    test('forgets the models of cards that are gone', () async {
      repository
        ..benefitCards = [_proCard, _teamCard]
        ..benefitCardModels = {
          'c1': [const BenefitCardModel(modelId: 'bc_1', modelName: 'm', provider: 'p')],
          'c2': [const BenefitCardModel(modelId: 'bc_2', modelName: 'n', provider: 'q')],
        };
      await controller.load();
      await controller.loadModels('c1');
      await controller.loadModels('c2');

      repository.benefitCards = [_proCard];
      await controller.load();

      expect(controller.modelsOf('c1'), isNotNull);
      expect(controller.modelsOf('c2'), isNull);
    });
  });

  group('models', () {
    const models = [
      BenefitCardModel(modelId: 'bc_1', modelName: 'gpt-5', provider: 'OpenAI'),
    ];

    test('are unknown until requested', () {
      expect(controller.modelsOf('c1'), isNull);
    });

    test('are loaded for the requested card only', () async {
      repository.benefitCardModels = {'c1': models};

      await controller.loadModels('c1');

      final state = controller.modelsOf('c1')!;
      expect(state.loading, isFalse);
      expect(state.error, isNull);
      expect(state.models.single.displayName, 'OpenAI · gpt-5');
      expect(repository.benefitCardModelRequests, ['c1']);
      expect(controller.modelsOf('c2'), isNull);
    });

    test('show a loading state while the request runs', () async {
      final gate = Completer<void>();
      repository
        ..benefitCardModels = {'c1': models}
        ..benefitCardModelsGate = () => gate.future;

      final loading = controller.loadModels('c1');
      expect(controller.modelsOf('c1')!.loading, isTrue);
      expect(controller.modelsOf('c1')!.models, isEmpty);

      gate.complete();
      await loading;
      expect(controller.modelsOf('c1')!.loading, isFalse);
    });

    test('a failure is reported with the message', () async {
      repository.benefitCardModelsError = const RemoteApiException(
        code: 20203,
        message: 'benefit card not enabled',
      );

      await controller.loadModels('c1');

      final state = controller.modelsOf('c1')!;
      expect(state.error, 'benefit card not enabled');
      expect(state.loading, isFalse);
      expect(state.models, isEmpty);
    });

    test('a failed reload keeps the list shown before', () async {
      repository.benefitCardModels = {'c1': models};
      await controller.loadModels('c1');

      repository.benefitCardModelsError = Exception('offline');
      await controller.loadModels('c1');

      final state = controller.modelsOf('c1')!;
      expect(state.error, 'offline');
      expect(state.models, hasLength(1));
    });

    test('a retry clears the error', () async {
      repository
        ..benefitCardModels = {'c1': models}
        ..benefitCardModelsError = Exception('offline');
      await controller.loadModels('c1');

      repository.benefitCardModelsError = null;
      await controller.loadModels('c1');

      expect(controller.modelsOf('c1')!.error, isNull);
      expect(controller.modelsOf('c1')!.models, hasLength(1));
    });

    test('only the latest request for a card applies', () async {
      final gate = Completer<void>();
      repository
        ..benefitCardModels = {'c1': models}
        ..benefitCardModelsGate = () => gate.future;
      final slow = controller.loadModels('c1');

      repository
        ..benefitCardModelsGate = null
        ..benefitCardModels = {'c1': const []};
      await controller.loadModels('c1');
      expect(controller.modelsOf('c1')!.models, isEmpty);

      gate.complete();
      await slow;

      expect(
        controller.modelsOf('c1')!.models,
        isEmpty,
        reason: 'the outdated response must not overwrite newer data',
      );
    });
  });

  group('API keys', () {
    const defaultKey = BenefitCardApiKey(
      id: 'k1',
      name: 'Default key',
      usedFen: '10.836',
      totalFen: '50000',
      maskedApiKey: 'aos_mk_******0rtB-Q',
    );
    const ciKey = BenefitCardApiKey(id: 'k2', name: 'CI key', usedFen: '0', totalFen: '10800');

    test('are unknown until the cards have been loaded', () {
      expect(controller.apiKeysOf('c1'), isNull);
    });

    test('are loaded with the cards, for every enabled card', () async {
      repository
        ..benefitCards = [_proCard, _teamCard]
        ..benefitCardApiKeys = {
          'c1': [defaultKey, ciKey],
          'c2': [ciKey],
        };

      await controller.load();

      expect(repository.apiKeyRequests, unorderedEquals(['c1', 'c2']));
      final state = controller.apiKeysOf('c1')!;
      expect(state.loading, isFalse);
      expect(state.error, isNull);
      expect(state.unsupported, isFalse);
      expect(state.keys.map((k) => k.id), ['k1', 'k2']);
      expect(controller.apiKeysOf('c2')!.keys.single.id, 'k2');
    });

    test('are not requested for a card that is not enabled', () async {
      repository.benefitCards = const [
        UserBenefitCard(cardId: 'off', cardName: 'Stopped', enabled: false),
        _proCard,
      ];

      await controller.load();

      expect(repository.apiKeyRequests, ['c1']);
      expect(controller.apiKeysOf('off'), isNull);
    });

    test('are loaded again with the cards', () async {
      repository
        ..benefitCards = [_proCard]
        ..benefitCardApiKeys = {
          'c1': [defaultKey],
        };
      await controller.load();

      repository.benefitCardApiKeys = {
        'c1': [defaultKey, ciKey],
      };
      await controller.load();

      expect(controller.apiKeysOf('c1')!.keys, hasLength(2));
    });

    test('show a loading state while the request runs', () async {
      final gate = Completer<void>();
      repository
        ..benefitCardApiKeys = {
          'c1': [defaultKey],
        }
        ..apiKeysGate = () => gate.future;

      final loading = controller.loadApiKeys('c1');
      expect(controller.apiKeysOf('c1')!.loading, isTrue);
      expect(controller.apiKeysOf('c1')!.keys, isEmpty);

      gate.complete();
      await loading;
      expect(controller.apiKeysOf('c1')!.loading, isFalse);
      expect(controller.apiKeysOf('c1')!.keys, hasLength(1));
    });

    test('a failure is reported with the message', () async {
      repository.apiKeysError = const RemoteApiException(
        code: 20203,
        message: 'benefit card not enabled',
      );

      await controller.loadApiKeys('c1');

      final state = controller.apiKeysOf('c1')!;
      expect(state.error, 'benefit card not enabled');
      expect(state.keys, isEmpty);
      expect(state.loading, isFalse);
    });

    test('a failed reload keeps the list shown before', () async {
      repository.benefitCardApiKeys = {
        'c1': [defaultKey],
      };
      await controller.loadApiKeys('c1');

      repository.apiKeysError = Exception('offline');
      await controller.loadApiKeys('c1');

      final state = controller.apiKeysOf('c1')!;
      expect(state.error, 'offline');
      expect(state.keys, hasLength(1));
    });

    test('a retry clears the error', () async {
      repository
        ..benefitCardApiKeys = {
          'c1': [defaultKey],
        }
        ..apiKeysError = Exception('offline');
      await controller.loadApiKeys('c1');

      repository.apiKeysError = null;
      await controller.loadApiKeys('c1');

      expect(controller.apiKeysOf('c1')!.error, isNull);
      expect(controller.apiKeysOf('c1')!.keys, hasLength(1));
    });

    test('failing to load them never hides the cards', () async {
      repository
        ..benefitCards = [_proCard]
        ..apiKeysError = Exception('offline');

      await controller.load();

      expect(controller.cards, hasLength(1));
      expect(controller.cardsError, isNull);
      expect(controller.isVisible, isTrue);
    });

    test('a server without the endpoints marks the card as unsupported', () async {
      repository
        ..benefitCards = [_proCard]
        ..apiKeysError = const FinanceUnsupportedException();

      await controller.load();

      final state = controller.apiKeysOf('c1')!;
      expect(state.unsupported, isTrue);
      expect(state.error, isNull);
      expect(state.keys, isEmpty);
    });

    test('only the latest request for a card applies', () async {
      final gate = Completer<void>();
      repository
        ..benefitCardApiKeys = {
          'c1': [defaultKey],
        }
        ..apiKeysGate = () => gate.future;
      final slow = controller.loadApiKeys('c1');

      repository
        ..apiKeysGate = null
        ..benefitCardApiKeys = {'c1': const []};
      await controller.loadApiKeys('c1');
      expect(controller.apiKeysOf('c1')!.keys, isEmpty);

      gate.complete();
      await slow;

      expect(
        controller.apiKeysOf('c1')!.keys,
        isEmpty,
        reason: 'the outdated response must not overwrite newer data',
      );
    });

    test('are dropped for a card that is gone after a reload', () async {
      repository
        ..benefitCards = [_proCard, _teamCard]
        ..benefitCardApiKeys = {
          'c1': [defaultKey],
          'c2': [ciKey],
        };
      await controller.load();

      repository.benefitCards = [_proCard];
      await controller.load();

      expect(controller.apiKeysOf('c1'), isNotNull);
      expect(controller.apiKeysOf('c2'), isNull);
    });

    test('are dropped when the user is no longer signed in', () async {
      repository
        ..benefitCards = [_proCard]
        ..benefitCardApiKeys = {
          'c1': [defaultKey],
        };
      await controller.load();

      repository.benefitCardsError = const RemoteAuthException(
        RemoteAuthFailure.sessionExpired,
        'Please sign in again',
      );
      await controller.load();

      expect(controller.apiKeysOf('c1'), isNull);
    });

    group('creating', () {
      test('returns the full key and shows the new key in the list', () async {
        repository
          ..newApiKey = 'aos_mk_fresh-key'
          ..benefitCards = [_proCard]
          ..benefitCardApiKeys = {
            'c1': [defaultKey],
          };
        await controller.load();

        final result = await controller.createApiKey('c1', name: 'Laptop', totalFen: 10800);

        expect(result.apiKey, 'aos_mk_fresh-key');
        expect(result.error, isNull);
        expect(repository.createdApiKeys.single, (cardId: 'c1', name: 'Laptop', totalFen: 10800));
        expect(controller.apiKeysOf('c1')!.keys.map((k) => k.name), ['Laptop', 'Default key']);
      });

      test('returns the server message when it refuses and keeps the list', () async {
        repository
          ..benefitCardApiKeys = {
            'c1': [defaultKey],
          }
          ..createApiKeyError = const RemoteApiException(
            code: 404,
            message: 'user has not bound the card',
          );
        await controller.loadApiKeys('c1');
        final requests = repository.apiKeyRequests.length;

        final result = await controller.createApiKey('c1', name: 'Laptop', totalFen: 0);

        expect(result.apiKey, isNull);
        expect(result.error, 'user has not bound the card');
        expect(repository.apiKeyRequests, hasLength(requests), reason: 'no reload after a failure');
        expect(controller.apiKeysOf('c1')!.keys, hasLength(1));
      });
    });

    group('changing', () {
      setUp(() async {
        repository
          ..benefitCards = [_proCard]
          ..benefitCardApiKeys = {
            'c1': [defaultKey, ciKey],
          };
        await controller.load();
      });

      test('renaming sends the new name and reloads the list', () async {
        final error = await controller.renameApiKey('c1', 'k2', 'Build server');

        expect(error, isNull);
        expect(repository.renamedApiKeys.single, (cardId: 'c1', keyId: 'k2', name: 'Build server'));
        expect(controller.apiKeysOf('c1')!.keys.map((k) => k.name), [
          'Default key',
          'Build server',
        ]);
      });

      test('adjusting the quota sends the change in fen and reloads the list', () async {
        final error = await controller.adjustApiKeyQuota('c1', 'k2', adjustFen: 200);

        expect(error, isNull);
        expect(repository.quotaAdjustments.single, (cardId: 'c1', keyId: 'k2', adjustFen: 200));
        expect(controller.apiKeysOf('c1')!.keys.last.totalFen, '11000');
      });

      test('deleting removes the key from the list', () async {
        final error = await controller.deleteApiKey('c1', 'k1');

        expect(error, null);
        expect(repository.deletedApiKeys.single, (cardId: 'c1', keyId: 'k1'));
        expect(controller.apiKeysOf('c1')!.keys.map((k) => k.id), ['k2']);
      });

      test('a refusal returns the server message and leaves the list alone', () async {
        const refused = RemoteApiException(
          code: 400,
          message: 'cannot lower the quota below the used amount',
        );
        repository
          ..renameApiKeyError = refused
          ..adjustApiKeyQuotaError = refused
          ..deleteApiKeyError = refused;
        final requests = repository.apiKeyRequests.length;

        expect(
          await controller.renameApiKey('c1', 'k2', 'x'),
          'cannot lower the quota below the used amount',
        );
        expect(
          await controller.adjustApiKeyQuota('c1', 'k2', adjustFen: -1),
          'cannot lower the quota below the used amount',
        );
        expect(
          await controller.deleteApiKey('c1', 'k2'),
          'cannot lower the quota below the used amount',
        );

        expect(repository.apiKeyRequests, hasLength(requests), reason: 'no reload after a failure');
        expect(controller.apiKeysOf('c1')!.keys, hasLength(2));
      });
    });
  });
}
