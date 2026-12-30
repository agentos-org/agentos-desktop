import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/remote_models_view.dart';
import 'package:agentos_desktop/services/remote/model/remote_model_dto.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

const _chat = '/v1/chat/completions';
const _responses = '/v1/responses';
const _messages = '/v1/messages';

/// Skip the heavyweight initialization of [ModelManagerController] and the network refresh of the page.
class _TestModelManagerController extends ModelManagerController {
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> refreshRemoteModels() async {}
}

Map<String, dynamic> _json(Map<String, dynamic> extra) => {
  'id': 'platform-1',
  'name': 'gpt',
  'alias': 'gpt',
  ...extra,
};

List<String> _endpoints(Map<String, dynamic> extra) =>
    RemoteModelDto.fromJson(_json(extra)).modelEndpoints;

void main() {
  setUp(() {
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
  });

  group('RemoteModelDto.modelEndpoints', () {
    test('a single endpointProtocol string is one path', () {
      expect(_endpoints({'endpointProtocol': _chat}), [_chat]);
    });

    test('an endpointProtocol list is the list of paths, in order', () {
      expect(
        _endpoints({
          'endpointProtocol': [_chat, _responses, _messages],
        }),
        [_chat, _responses, _messages],
      );
      expect(
        _endpoints({
          'endpointProtocol': [_messages],
        }),
        [_messages],
      );
    });

    test('an empty modelEndpoints does not hide endpointProtocol', () {
      expect(_endpoints({'modelEndpoints': [], 'endpointProtocol': _chat}), [
        _chat,
      ]);
      expect(
        _endpoints({
          'modelEndpoints': [],
          'endpointProtocol': [_chat, _responses],
        }),
        [_chat, _responses],
      );
      expect(_endpoints({'modelEndpoints': null, 'endpointProtocol': _chat}), [
        _chat,
      ]);
    });

    test('modelEndpoints still wins when it names paths', () {
      expect(
        _endpoints({
          'modelEndpoints': [_chat, _responses],
          'endpointProtocol': _messages,
        }),
        [_chat, _responses],
      );
    });

    test('blanks, duplicates and values that are not strings are dropped', () {
      expect(
        _endpoints({
          'endpointProtocol': [
            ' $_chat ',
            '',
            '  ',
            _chat,
            7,
            null,
            _responses,
          ],
        }),
        [_chat, _responses],
      );
    });

    test('no usable value means no declared protocol', () {
      expect(_endpoints({}), isEmpty);
      expect(_endpoints({'modelEndpoints': []}), isEmpty);
      expect(_endpoints({'endpointProtocol': ''}), isEmpty);
      expect(_endpoints({'endpointProtocol': []}), isEmpty);
      expect(_endpoints({'endpointProtocol': 42}), isEmpty);
    });
  });

  group('platform model', () {
    test(
      'keeps the endpoints from endpointProtocol through the cache record',
      () {
        final model = ModelInfo.fromRemoteModelDto(
          RemoteModelDto.fromJson(
            _json({
              'modelEndpoints': [],
              'endpointProtocol': [_chat, _responses],
            }),
          ),
        );
        expect(model.modelEndpoints, [_chat, _responses]);

        final restored = ModelInfo.fromRemoteRecord(
          model.toRemoteRecord(),
          keepDescription: false,
        );
        expect(restored.modelEndpoints, [_chat, _responses]);
      },
    );

    testWidgets('the row shows the protocols sent as endpointProtocol', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final controller = Get.put<ModelManagerController>(
        _TestModelManagerController(),
      );
      controller.remoteModels.value = [
        for (final (id, extra) in [
          (
            'list',
            {
              'modelEndpoints': [],
              'endpointProtocol': [_chat, _responses],
            },
          ),
          ('text', {'endpointProtocol': _messages}),
          ('none', <String, dynamic>{}),
        ])
          ModelInfo.fromRemoteModelDto(
            RemoteModelDto.fromJson({
              'id': id,
              'name': '$id-model',
              'contextWindowSize': 8192,
              ...extra,
            }),
          ),
      ];

      await tester.pumpWidget(
        GetMaterialApp(
          translations: AppTranslations(),
          locale: const Locale('zh', 'CN'),
          home: const Scaffold(body: RemoteModelsView()),
        ),
      );
      await tester.pumpAndSettle();

      final protocols = [
        for (final text in tester.widgetList<Text>(
          find.byKey(const ValueKey('model-spec-protocol')),
        ))
          text.textSpan!.toPlainText(),
      ];
      expect(protocols, [
        '接口协议 OpenAI Chat Completions, OpenAI Responses',
        '接口协议 Anthropic Messages',
        '接口协议 未声明',
      ]);
    });
  });
}
