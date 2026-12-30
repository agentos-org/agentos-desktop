import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/custom_remote_models_view.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/model_spec_line.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/remote_models_view.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:agentos_runtime/agentos_runtime.dart' show ModelTask;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Skip the heavyweight initialization of [ModelManagerController] (system info / Hive / download recovery, etc.)
/// and the network refresh the platform tab triggers on open (it would clear the seeded models).
class _TestModelManagerController extends ModelManagerController {
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> refreshRemoteModels() async {}
}

const _chatPath = '/v1/chat/completions';
const _responsesPath = '/v1/responses';

const _contextKey = ValueKey('model-spec-context');
const _maxOutputKey = ValueKey('model-spec-max-output');
const _protocolKey = ValueKey('model-spec-protocol');

ModelInfo _model(
  String id, {
  ModelTask task = ModelTask.chat,
  String alias = '',
  int? contextSize,
  int? maxOutputTokens,
  List<String> modelEndpoints = const [],
}) => ModelInfo(
  id: id,
  name: '$id-name',
  alias: alias,
  description: '',
  size: '',
  parameters: '',
  task: task,
  isRemote: true,
  baseUrl: 'https://api.example.com/v1',
  contextSize: contextSize,
  maxOutputTokens: maxOutputTokens,
  modelEndpoints: modelEndpoints,
);

Future<void> _pump(
  WidgetTester tester,
  Widget page, {
  required void Function(ModelManagerController controller) seed,
  Locale locale = const Locale('zh', 'CN'),
  Size size = const Size(1400, 1600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final controller = Get.put<ModelManagerController>(
    _TestModelManagerController(),
  );
  seed(controller);

  await tester.pumpWidget(
    GetMaterialApp(
      translations: AppTranslations(),
      locale: locale,
      home: Scaffold(body: page),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpPlatform(
  WidgetTester tester,
  List<ModelInfo> models, {
  Locale locale = const Locale('zh', 'CN'),
  Size size = const Size(1400, 1600),
}) => _pump(
  tester,
  const RemoteModelsView(),
  seed: (controller) => controller.remoteModels.value = models,
  locale: locale,
  size: size,
);

Future<void> _pumpCustom(
  WidgetTester tester,
  List<ModelInfo> models, {
  Locale locale = const Locale('zh', 'CN'),
  Size size = const Size(1400, 1600),
}) => _pump(
  tester,
  const CustomRemoteModelsView(),
  seed: (controller) => controller.customRemoteModels.value = models,
  locale: locale,
  size: size,
);

/// The plain text (label and value) of every spec item with [key], in the order they are on screen.
List<String> _items(WidgetTester tester, Key key) => [
  for (final text in tester.widgetList<Text>(find.byKey(key)))
    text.textSpan!.toPlainText(),
];

void main() {
  setUp(() {
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
  });

  group('formatCompactTokens', () {
    test('a count below a thousand is shown as it is', () {
      expect(formatCompactTokens(0), '0');
      expect(formatCompactTokens(800), '800');
      expect(formatCompactTokens(999), '999');
    });

    test('whole thousands, decimal or binary, read as K', () {
      expect(formatCompactTokens(1000), '1K');
      expect(formatCompactTokens(4096), '4K');
      expect(formatCompactTokens(8192), '8K');
      expect(formatCompactTokens(32000), '32K');
      expect(formatCompactTokens(32768), '32K');
      expect(formatCompactTokens(64000), '64K');
      expect(formatCompactTokens(65536), '64K');
      expect(formatCompactTokens(128000), '128K');
      expect(formatCompactTokens(131072), '128K');
      expect(formatCompactTokens(200000), '200K');
      expect(formatCompactTokens(256000), '256K');
      expect(formatCompactTokens(262144), '256K');
      expect(formatCompactTokens(384000), '384K');
      expect(formatCompactTokens(393216), '384K');
    });

    test('whole millions, decimal or binary, read as M', () {
      expect(formatCompactTokens(1000000), '1M');
      expect(formatCompactTokens(1048576), '1M');
      expect(formatCompactTokens(2000000), '2M');
      expect(formatCompactTokens(2097152), '2M');
      expect(formatCompactTokens(10000000), '10M');
    });

    test('any other count is rounded to one decimal without a trailing .0', () {
      expect(formatCompactTokens(6500), '6.5K');
      expect(formatCompactTokens(100500), '100.5K');
      expect(formatCompactTokens(1500000), '1.5M');
      expect(formatCompactTokens(1100000), '1.1M');
      expect(formatCompactTokens(1024000), '1M');
    });

    test('just below a million does not read as 1000K', () {
      expect(formatCompactTokens(999999), '1M');
      expect(formatCompactTokens(999950), '1M');
      expect(formatCompactTokens(999900), '999.9K');
    });
  });

  group('ModelInfo.displayMaxOutputTokens', () {
    test('a chat model uses its own value', () {
      final info = _model('m', contextSize: 65536, maxOutputTokens: 8192);
      expect(info.displayMaxOutputTokens, 8192);
    });

    test('a chat model without one falls back to the context length', () {
      expect(_model('m', contextSize: 65536).displayMaxOutputTokens, 65536);
    });

    test('a chat model without both is unknown', () {
      expect(_model('m').displayMaxOutputTokens, isNull);
    });

    test('a model that does not generate text never has one', () {
      for (final task in ModelTask.values.where((t) => t != ModelTask.chat)) {
        final info = _model(
          'm',
          task: task,
          contextSize: 4096,
          maxOutputTokens: 2048,
        );
        expect(info.displayMaxOutputTokens, isNull, reason: task.name);
      }
    });
  });

  group('modelProtocolLabels', () {
    test('maps the declared paths to their readable labels', () {
      final info = _model('m', modelEndpoints: [_chatPath, _responsesPath]);
      expect(modelProtocolLabels(info), [
        'OpenAI Chat Completions',
        'OpenAI Responses',
      ]);
    });

    test(
      'keeps a path this version does not know and is empty without any',
      () {
        expect(modelProtocolLabels(_model('m', modelEndpoints: ['/v9/x'])), [
          '/v9/x',
        ]);
        expect(modelProtocolLabels(_model('m')), isEmpty);
      },
    );
  });

  group('platform models', () {
    testWidgets('a chat model shows context length, max output and protocol', (
      tester,
    ) async {
      await _pumpPlatform(tester, [
        _model(
          'gpt',
          contextSize: 1048576,
          maxOutputTokens: 128000,
          modelEndpoints: [_chatPath],
        ),
      ]);

      expect(_items(tester, _contextKey), ['上下文 1M']);
      expect(_items(tester, _maxOutputKey), ['最大输出 128K']);
      expect(_items(tester, _protocolKey), ['接口协议 OpenAI Chat Completions']);
    });

    testWidgets('a model without a declared protocol says so', (tester) async {
      await _pumpPlatform(tester, [
        _model('gpt', contextSize: 1048576, maxOutputTokens: 128000),
      ]);

      expect(_items(tester, _protocolKey), ['接口协议 未声明']);
    });

    testWidgets('a chat model without a max output shows the context length', (
      tester,
    ) async {
      await _pumpPlatform(tester, [_model('gpt', contextSize: 65536)]);

      expect(_items(tester, _contextKey), ['上下文 64K']);
      expect(_items(tester, _maxOutputKey), ['最大输出 64K']);
    });

    testWidgets('a model that does not generate text has no max output', (
      tester,
    ) async {
      await _pumpPlatform(tester, [
        _model(
          'embed',
          task: ModelTask.embedding,
          contextSize: 8192,
          maxOutputTokens: 4096,
        ),
      ]);

      expect(_items(tester, _contextKey), ['上下文 8K']);
      expect(_items(tester, _maxOutputKey), isEmpty);
      expect(_items(tester, _protocolKey), ['接口协议 未声明']);
    });

    testWidgets('an unknown context length is left out instead of guessed', (
      tester,
    ) async {
      await _pumpPlatform(tester, [_model('gpt')]);

      expect(_items(tester, _contextKey), isEmpty);
      expect(_items(tester, _maxOutputKey), isEmpty);
      expect(_items(tester, _protocolKey), ['接口协议 未声明']);
    });

    testWidgets('every model of the list has its own line', (tester) async {
      await _pumpPlatform(tester, [
        _model('a', contextSize: 4096, modelEndpoints: [_chatPath]),
        _model('b', contextSize: 32768, modelEndpoints: [_responsesPath]),
      ]);

      expect(_items(tester, _contextKey), ['上下文 4K', '上下文 32K']);
      expect(_items(tester, _protocolKey), [
        '接口协议 OpenAI Chat Completions',
        '接口协议 OpenAI Responses',
      ]);
    });

    testWidgets('several declared protocols are listed together', (
      tester,
    ) async {
      await _pumpPlatform(tester, [
        _model('gpt', modelEndpoints: [_chatPath, _responsesPath, '/v9/x']),
      ]);

      expect(_items(tester, _protocolKey), [
        '接口协议 OpenAI Chat Completions, OpenAI Responses, /v9/x',
      ]);
    });

    testWidgets('the labels follow the language of the page', (tester) async {
      await _pumpPlatform(tester, [
        _model('gpt', contextSize: 1048576, maxOutputTokens: 128000),
      ], locale: const Locale('en', 'US'));

      expect(_items(tester, _contextKey), ['Context 1M']);
      expect(_items(tester, _maxOutputKey), ['Max output 128K']);
      expect(_items(tester, _protocolKey), ['API protocol Not declared']);
    });
  });

  group('custom models', () {
    testWidgets('a custom chat model shows the same three items', (
      tester,
    ) async {
      await _pumpCustom(tester, [
        _model(
          'mine',
          contextSize: 32768,
          maxOutputTokens: 4096,
          modelEndpoints: [_responsesPath],
        ),
      ]);

      expect(_items(tester, _contextKey), ['上下文 32K']);
      expect(_items(tester, _maxOutputKey), ['最大输出 4K']);
      expect(_items(tester, _protocolKey), ['接口协议 OpenAI Responses']);
    });

    testWidgets('a legacy custom model without a protocol says so', (
      tester,
    ) async {
      await _pumpCustom(tester, [_model('mine', contextSize: 4096)]);

      expect(_items(tester, _protocolKey), ['接口协议 未声明']);
      // The max output of a chat model falls back to the context length.
      expect(_items(tester, _maxOutputKey), ['最大输出 4K']);
    });

    testWidgets('a media model has no context length and no max output', (
      tester,
    ) async {
      await _pumpCustom(tester, [
        _model(
          'draw',
          task: ModelTask.image,
          modelEndpoints: ['/api/v1/images'],
        ),
      ]);

      expect(_items(tester, _contextKey), isEmpty);
      expect(_items(tester, _maxOutputKey), isEmpty);
      expect(_items(tester, _protocolKey), ['接口协议 OpenRouter Images']);
    });
  });

  group('one line with the alias', () {
    // Short enough to leave room for the items next to it on a wide window.
    const alias = 'deepseek-v4-flash-official';
    // Wider than a narrow window, so the items have to wrap below it.
    final longAlias = 'a-very-long-model-alias-' * 4;

    void expectSameLine(WidgetTester tester) {
      final aliasBox = tester.getRect(find.text(alias));
      for (final key in [_contextKey, _maxOutputKey, _protocolKey]) {
        final item = tester.getRect(find.byKey(key));
        expect(item.center.dy, closeTo(aliasBox.center.dy, 4), reason: '$key');
        expect(item.left, greaterThan(aliasBox.right), reason: '$key');
      }
      // The items follow each other, left to right.
      expect(
        tester.getRect(find.byKey(_contextKey)).right,
        lessThan(tester.getRect(find.byKey(_maxOutputKey)).left),
      );
      expect(
        tester.getRect(find.byKey(_maxOutputKey)).right,
        lessThan(tester.getRect(find.byKey(_protocolKey)).left),
      );
    }

    testWidgets('a platform row shows the items after the alias', (
      tester,
    ) async {
      await _pumpPlatform(tester, [
        _model(
          'gpt',
          alias: alias,
          contextSize: 262144,
          maxOutputTokens: 65536,
        ),
      ]);

      expectSameLine(tester);
    });

    testWidgets('a custom card shows the items after the alias', (
      tester,
    ) async {
      await _pumpCustom(tester, [
        _model(
          'mine',
          alias: alias,
          contextSize: 262144,
          maxOutputTokens: 65536,
        ),
      ]);

      expectSameLine(tester);
    });

    testWidgets('a row without an alias shows the items on their own', (
      tester,
    ) async {
      await _pumpPlatform(tester, [_model('gpt', contextSize: 262144)]);

      expect(_items(tester, _contextKey), ['上下文 256K']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a narrow platform row wraps the items below a long alias', (
      tester,
    ) async {
      await _pumpPlatform(tester, [
        _model('gpt', alias: longAlias, contextSize: 262144),
      ], size: const Size(520, 1200));

      expect(tester.takeException(), isNull);
      expect(
        tester.getTopLeft(find.byKey(_contextKey)).dy,
        greaterThan(tester.getBottomLeft(find.text(longAlias)).dy - 1),
      );
    });

    testWidgets('a narrow custom card wraps the items below a long alias', (
      tester,
    ) async {
      await _pumpCustom(tester, [
        _model('mine', alias: longAlias, contextSize: 262144),
      ], size: const Size(640, 1200));

      expect(tester.takeException(), isNull);
      expect(
        tester.getTopLeft(find.byKey(_contextKey)).dy,
        greaterThan(tester.getBottomLeft(find.text(longAlias)).dy - 1),
      );
    });
  });

  for (final locale in const [Locale('en', 'US'), Locale('zh', 'CN')]) {
    final lang = locale.languageCode;

    testWidgets('platform rows fit a narrow window without overflow ($lang)', (
      tester,
    ) async {
      await _pumpPlatform(
        tester,
        [
          _model(
            'gpt',
            contextSize: 1048576,
            maxOutputTokens: 128000,
            modelEndpoints: [_chatPath, _responsesPath, '/v1/messages'],
          ),
        ],
        locale: locale,
        size: const Size(520, 1200),
      );

      expect(tester.takeException(), isNull);
      expect(_items(tester, _protocolKey), hasLength(1));
    });

    testWidgets('custom cards fit a narrow window without overflow ($lang)', (
      tester,
    ) async {
      await _pumpCustom(
        tester,
        [
          _model(
            'mine',
            contextSize: 1048576,
            maxOutputTokens: 128000,
            modelEndpoints: [_chatPath, _responsesPath, '/v1/messages'],
          ),
        ],
        locale: locale,
        size: const Size(640, 1200),
      );

      expect(tester.takeException(), isNull);
      expect(_items(tester, _protocolKey), hasLength(1));
    });
  }

  test('the spec labels exist in zh and en', () {
    const keys = [
      'modelContextLength',
      'modelMaxOutputLength',
      'modelEndpointUndeclared',
      'modelEndpointProtocol',
    ];
    final translations = AppTranslations().keys;
    for (final language in const ['zh_CN', 'en_US']) {
      for (final key in keys) {
        expect(
          translations[language]![key],
          isNotEmpty,
          reason: '$language $key',
        );
      }
    }
    // The short labels of the screenshot: no "length", no "tokens".
    expect(translations['zh_CN']!['modelContextLength'], '上下文');
    expect(translations['zh_CN']!['modelMaxOutputLength'], '最大输出');
    expect(translations['en_US']!['modelContextLength'], 'Context');
    expect(translations['en_US']!['modelMaxOutputLength'], 'Max output');
  });
}
