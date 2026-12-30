import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/apple_dialog_widgets.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/custom_remote_models_view.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/model_form_dropdown.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:agentos_runtime/agentos_runtime.dart' show Modality, ModelTask;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Skip the heavyweight initialization of [ModelManagerController]; only record the form submission result.
class _TestModelManagerController extends ModelManagerController {
  ModelInfo? added;
  ModelInfo? updated;

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> addCustomRemoteModel(ModelInfo model) async {
    added = model;
  }

  @override
  Future<void> updateCustomRemoteModel(String id, ModelInfo updated) async {
    this.updated = updated;
  }
}

// Basic fields precede the advanced description and token limits.
const _baseUrlIndex = 0;
const _modelIndex = 1;
const _apiKeyIndex = 3;
const _contextIndex = 5;
const _maxOutputIndex = 6;

const _additionalToggleKey = ValueKey('custom-model-additional-toggle');

Finder _field(int index) => find.byType(TextField).at(index);
Finder _additionalEndpoint(String path) =>
    find.byKey(ValueKey('custom-model-additional-$path'));

String _text(WidgetTester tester, int index) =>
    tester.widget<TextField>(_field(index)).controller!.text;

ModelInfo _existing({
  int? contextSize,
  int? maxOutputTokens,
  ModelTask task = ModelTask.chat,
}) => ModelInfo(
  id: 'custom-1',
  name: 'gpt-4o',
  description: '',
  size: '',
  parameters: '',
  task: task,
  isRemote: true,
  baseUrl: 'https://api.example.com/v1',
  contextSize: contextSize,
  maxOutputTokens: maxOutputTokens,
);

Future<_TestModelManagerController> _openForm(
  WidgetTester tester, {
  ModelInfo? existing,
  bool advanced = true,
  Size size = const Size(1400, 2600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final controller = Get.put<ModelManagerController>(
    _TestModelManagerController(),
  ) as _TestModelManagerController;

  await tester.pumpWidget(
    GetMaterialApp(
      translations: AppTranslations(),
      locale: const Locale('zh', 'CN'),
      home: const Scaffold(body: SizedBox.shrink()),
    ),
  );
  showCustomRemoteModelFormDialog(existingModel: existing);
  await tester.pumpAndSettle();
  if (advanced) {
    await tester.tap(find.byKey(const ValueKey('custom-model-advanced')));
    await tester.pumpAndSettle();
  }
  return controller;
}

Future<void> _select(WidgetTester tester, String field, String option) async {
  final trigger = find.byKey(ValueKey('custom-model-$field'));
  await tester.ensureVisible(trigger);
  await tester.tap(trigger);
  await tester.pumpAndSettle();
  final choice = find
      .descendant(
        of: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
        matching: find.text(option),
      )
      .last;
  await tester.ensureVisible(choice);
  await tester.tap(choice);
  await tester.pumpAndSettle();
}

Future<void> _toggleAdditionalEndpoints(WidgetTester tester) async {
  final toggle = find.byKey(_additionalToggleKey);
  await tester.ensureVisible(toggle);
  await tester.tap(toggle);
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester) async {
  await tester.tap(find.byType(AppleFilledButton));
  await tester.pumpAndSettle();
  // A success notification (snackbar) pops up after submission; wait for it to disappear to avoid a leftover Timer.
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => Get.testMode = true);
  tearDown(Get.reset);

  testWidgets(
    'Realtime uses the OpenAI protocol and saves session capabilities',
    (tester) async {
      final controller = await _openForm(tester, advanced: false);
      await _select(tester, 'task', ModelTask.realtime.localizedDisplayName);
      expect(find.text('OpenAI Realtime'), findsOneWidget);
      expect(find.text('OpenAI'), findsOneWidget);
      await tester.enterText(_field(_modelIndex), 'gpt-realtime-2.1');
      await _submit(tester);
      final restored = ModelInfo.fromRemoteRecord(
        controller.added!.toRemoteRecord(),
      );
      expect(restored.task, ModelTask.realtime);
      expect(restored.modelEndpoints, ['/v1/realtime']);
      expect(restored.baseUrl, 'https://api.openai.com');
      expect(restored.inputModalities, [Modality.text, Modality.audio]);
      expect(restored.outputModalities, [Modality.text, Modality.audio]);
      expect(restored.capabilities.stream, isTrue);
      expect(restored.capabilities.reasoning, isFalse);
    },
  );

  testWidgets(
    'advanced disclosure keeps its hover surface clear of the divider',
    (tester) async {
      await _openForm(tester, advanced: false);
      final toggle = find.byKey(const ValueKey('custom-model-advanced'));
      final divider = find.byType(Divider);
      void checkGap() {
        expect(
          tester.getTopLeft(toggle).dy - tester.getBottomLeft(divider).dy,
          greaterThanOrEqualTo(12),
        );
      }

      checkGap();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      checkGap();
    },
  );

  testWidgets(
    'hovering a clipped selection or menu option reveals its full text',
    (tester) async {
      const selected = 'Stable Audio 3';
      const other = 'A vendor with a very long display name';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 95,
                child: ModelFormDropdown<String>(
                  label: 'Vendor',
                  value: selected,
                  placeholder: '',
                  options: const [selected, other, 'OK'],
                  itemLabel: (value) => value,
                  onSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      Future<void> hoverAt(Offset position) async {
        await mouse.moveTo(position);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
      }

      final button = find.byType(OutlinedButton);
      await hoverAt(tester.getCenter(find.byIcon(Icons.expand_more)));
      expect(find.text(selected), findsNWidgets(2));
      await tester.tap(button);
      await tester.pumpAndSettle();
      final option = find.byWidgetPredicate(
        (widget) => widget is PopupMenuItem<String> && widget.value == other,
      );
      await hoverAt(tester.getRect(option).centerRight - const Offset(3, 0));
      expect(find.text(other), findsNWidgets(2));
      expect(find.byTooltip('OK'), findsNothing);
      await tester.tap(option);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('compact protocol menu, vendor filtering and saved credentials', (
    tester,
  ) async {
    final controller = await _openForm(tester, advanced: false);
    expect(find.byType(TextField), findsNWidgets(4));
    final task = find.byKey(const ValueKey('custom-model-task'));
    final protocol = find.byKey(const ValueKey('custom-model-protocol'));
    final vendor = find.byKey(const ValueKey('custom-model-vendor'));
    expect(find.text('OpenAI Chat'), findsOneWidget);
    expect(find.text('/v1/chat/completions'), findsNothing);
    expect(tester.getTopLeft(task).dy, tester.getTopLeft(protocol).dy);
    expect(tester.getTopLeft(protocol).dy, tester.getTopLeft(vendor).dy);
    await tester.enterText(_field(_apiKeyIndex), 'old-secret');
    await tester.tap(protocol);
    await tester.pumpAndSettle();
    final firstOption = find.text('/v1/chat/completions').last;
    expect(
      tester.getTopLeft(firstOption).dy,
      greaterThan(tester.getBottomLeft(protocol).dy),
    );
    await tester.tap(find.text('/v1/responses'));
    await tester.pumpAndSettle();
    expect(_text(tester, _apiKeyIndex), 'old-secret');
    await _select(tester, 'vendor', '千问');
    expect(_text(tester, _apiKeyIndex), 'old-secret');
    await tester.enterText(_field(_baseUrlIndex), 'https://api.example.com');
    await tester.enterText(_field(_modelIndex), 'native-id');
    await _submit(tester);
    final restored = ModelInfo.fromRemoteRecord(
      controller.added!.toRemoteRecord(),
    );
    expect(restored.modelEndpoints, ['/v1/responses']);
    expect(restored.provider, 'qwen');
    expect(restored.apiKey, 'old-secret');
  });

  testWidgets(
    'editing routes preserves the model key until explicitly edited',
    (tester) async {
      final original = ModelInfo(
        id: 'custom-vision',
        name: 'vision-model',
        description: '',
        size: '',
        parameters: '',
        isRemote: true,
        baseUrl: 'https://example.invalid/v1',
        provider: 'openai_compatible',
        modelEndpoints: ['/v1/chat/completions'],
        apiKey: 'saved-key',
      );
      final controller = await _openForm(
        tester,
        existing: original,
        advanced: false,
      );
      await _select(tester, 'vendor', '千问');
      await _select(tester, 'vendor', '通用兼容');
      await _select(tester, 'protocol', '/v1/messages');
      await _select(tester, 'protocol', '/v1/chat/completions');
      await _select(tester, 'task', ModelTask.embedding.localizedDisplayName);
      await _select(tester, 'task', ModelTask.chat.localizedDisplayName);
      expect(_text(tester, _apiKeyIndex), 'saved-key');
      await _submit(tester);
      final saved = ModelInfo.fromRemoteRecord(
        controller.updated!.toRemoteRecord(),
      );
      expect(saved.apiKey, 'saved-key');
      expect(saved.provider, original.provider);
      expect(saved.modelEndpoints, original.modelEndpoints);

      showCustomRemoteModelFormDialog(existingModel: saved);
      await tester.pumpAndSettle();
      await tester.enterText(_field(_apiKeyIndex), '');
      await _select(tester, 'vendor', '千问');
      await _submit(tester);
      expect(controller.updated!.apiKey, isEmpty);
      expect(original.apiKey, 'saved-key');
    },
  );

  testWidgets(
    'workflow drafts stay separate from the model key and each other',
    (tester) async {
      final controller = await _openForm(tester, advanced: false);
      await tester.enterText(_field(_baseUrlIndex), 'https://example.invalid');
      await tester.enterText(_field(_modelIndex), 'image-model');
      await _select(tester, 'task', ModelTask.image.localizedDisplayName);
      await _select(tester, 'vendor', 'ComfyUI');
      const workflow = '{"workflow":{"6":{}},"inputs":{"prompt":"6.text"}}';
      await tester.enterText(_field(_apiKeyIndex + 1), workflow);
      await _select(tester, 'vendor', 'Local Qwen Image');
      expect(_text(tester, _apiKeyIndex + 1), isEmpty);
      await tester.enterText(_field(_apiKeyIndex), 'edited-key');
      await _select(tester, 'vendor', 'ComfyUI');
      expect(_text(tester, _apiKeyIndex + 1), workflow);
      await _submit(tester);
      expect(controller.added!.adapterSettings, workflow);
      expect(controller.added!.apiKey, 'edited-key');
    },
  );

  testWidgets('a custom model can save both OpenAI endpoints under one id', (
    tester,
  ) async {
    final controller = await _openForm(tester, advanced: false);
    final responses = _additionalEndpoint('/v1/responses');
    final vendorButton = find.descendant(
      of: find.byKey(const ValueKey('custom-model-vendor')),
      matching: find.byType(OutlinedButton),
    );
    final toggleCenter = tester.getCenter(find.byKey(_additionalToggleKey));
    final vendorBounds = tester.getRect(vendorButton);
    expect(toggleCenter.dx, greaterThan(vendorBounds.right));
    expect(toggleCenter.dy, closeTo(vendorBounds.center.dy, 1));
    expect(responses, findsNothing);
    await _toggleAdditionalEndpoints(tester);
    expect(tester.widget<CheckboxListTile>(responses).value, isFalse);
    final label = find.descendant(
      of: responses,
      matching: find.text('OpenAI Responses'),
    );
    final checkbox = find.descendant(
      of: responses,
      matching: find.byType(Checkbox),
    );
    expect(
      tester.getRect(checkbox).left,
      greaterThan(tester.getRect(label).left),
    );
    expect(tester.getSize(responses).height, lessThanOrEqualTo(32));
    await tester.enterText(_field(_apiKeyIndex), 'shared-key');
    await tester.tap(responses);
    await tester.pumpAndSettle();
    expect(_text(tester, _apiKeyIndex), 'shared-key');
    await _toggleAdditionalEndpoints(tester);
    expect(responses, findsNothing);
    await tester.enterText(_field(_baseUrlIndex), 'https://api.example.com/v1');
    await tester.enterText(_field(_modelIndex), 'dual-model');
    await _submit(tester);

    final saved = ModelInfo.fromRemoteRecord(
      controller.added!.toRemoteRecord(),
    );
    expect(saved.modelEndpoints, ['/v1/chat/completions', '/v1/responses']);

    showCustomRemoteModelFormDialog(existingModel: saved);
    await tester.pumpAndSettle();
    expect(responses, findsNothing);
    await _toggleAdditionalEndpoints(tester);
    expect(tester.widget<CheckboxListTile>(responses).value, isTrue);
    await tester.enterText(_field(2), 'Dual API');
    await _submit(tester);
    expect(controller.updated!.id, saved.id);
    expect(controller.updated!.modelEndpoints, saved.modelEndpoints);
  });

  testWidgets(
    'returning from Messages restores the Chat provider and endpoints',
    (tester) async {
      final controller = await _openForm(tester, advanced: false);
      final responses = _additionalEndpoint('/v1/responses');

      await _toggleAdditionalEndpoints(tester);
      await tester.tap(responses);
      await tester.pumpAndSettle();
      await _select(tester, 'protocol', '/v1/messages');
      expect(tester.widget<CheckboxListTile>(responses).value, isFalse);
      await _select(tester, 'protocol', '/v1/chat/completions');
      expect(find.text('通用兼容'), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(responses).value, isTrue);

      await _select(tester, 'protocol', '/v1/messages');
      await _select(tester, 'vendor', 'Anthropic');
      await _select(tester, 'protocol', '/v1/chat/completions');
      expect(find.text('通用兼容'), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(responses).value, isTrue);

      await tester.enterText(_field(_baseUrlIndex), 'https://api.example.com');
      await tester.enterText(_field(_modelIndex), 'dual-model');
      await _submit(tester);
      expect(controller.added!.provider, 'openai_compatible');
      expect(controller.added!.modelEndpoints, [
        '/v1/chat/completions',
        '/v1/responses',
      ]);
    },
  );

  testWidgets('expanded chat protocols show the other two choices', (
    tester,
  ) async {
    await _openForm(tester, advanced: false);
    const endpoints = ['/v1/chat/completions', '/v1/responses', '/v1/messages'];
    expect(find.byType(CheckboxListTile), findsNothing);
    await _toggleAdditionalEndpoints(tester);
    for (final primary in endpoints) {
      await _select(tester, 'protocol', primary);
      expect(find.byType(CheckboxListTile), findsNWidgets(2));
      for (final endpoint in endpoints) {
        expect(
          _additionalEndpoint(endpoint),
          endpoint == primary ? findsNothing : findsOneWidget,
        );
      }
    }
    await _toggleAdditionalEndpoints(tester);
    expect(find.byType(CheckboxListTile), findsNothing);
  });

  testWidgets('the provider list follows all selected chat endpoints', (
    tester,
  ) async {
    final controller = await _openForm(tester, advanced: false);
    await _toggleAdditionalEndpoints(tester);
    for (final path in ['/v1/responses', '/v1/messages']) {
      final option = _additionalEndpoint(path);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(option).value, isTrue);
    }

    final dropdown = tester.widget<ModelFormDropdown<String>>(
      find.byKey(const ValueKey('custom-model-vendor')),
    );
    expect(dropdown.value, isNull);
    expect(dropdown.options, contains('qwen'));
    expect(dropdown.options, isNot(contains('openai_compatible')));

    await tester.enterText(_field(_baseUrlIndex), 'https://api.example.com');
    await tester.enterText(_field(_modelIndex), 'multi-protocol-model');
    await _submit(tester);
    expect(controller.added, isNull);
    await _select(tester, 'vendor', '千问');
    await _submit(tester);
    expect(controller.added!.provider, 'qwen');
    expect(controller.added!.modelEndpoints, [
      '/v1/chat/completions',
      '/v1/responses',
      '/v1/messages',
    ]);
  });

  testWidgets('single-option menu remains interactive on a narrow dialog', (
    tester,
  ) async {
    await _openForm(tester, advanced: false, size: const Size(390, 690));
    await _toggleAdditionalEndpoints(tester);
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    await _select(tester, 'task', ModelTask.asr.localizedDisplayName);
    expect(find.byKey(const ValueKey('custom-model-vendor')), findsNothing);
    expect(find.byKey(_additionalToggleKey), findsNothing);
    await _select(tester, 'protocol', '/v1/audio/transcriptions');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the floating menu opens above a trigger at the bottom', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 350);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 16,
                right: 16,
                bottom: 0,
                child: ModelFormDropdown<String>(
                  label: 'Protocol',
                  placeholder: 'Choose',
                  value: 'Chat',
                  options: const ['Chat', 'Responses', 'Messages'],
                  itemLabel: (value) => value,
                  onSelected: (value) => selected = value,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final button = find.byType(OutlinedButton);
    final buttonTop = tester.getTopLeft(button).dy;
    await tester.tap(button);
    await tester.pumpAndSettle();
    final last = find.widgetWithText(PopupMenuItem<String>, 'Messages');
    expect(tester.getBottomLeft(last).dy, lessThan(buttonTop));
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(selected, 'Messages');
  });

  testWidgets(
    'editing a legacy record keeps its route until a protocol is selected',
    (tester) async {
      final controller = await _openForm(
        tester,
        existing: _existing(),
        advanced: false,
      );
      expect(find.text('沿用旧配置'), findsOneWidget);
      await tester.enterText(_field(2), 'new alias');
      await _submit(tester);
      expect(controller.updated!.id, 'custom-1');
      expect(controller.updated!.modelEndpoints, isEmpty);
    },
  );

  for (final (task, output) in [
    (ModelTask.image, Modality.image),
    (ModelTask.video, Modality.video),
    (ModelTask.music, Modality.audio),
  ]) {
    testWidgets('creates and restores the ${task.name} model', (tester) async {
      final controller = await _openForm(tester);
      await _select(tester, 'task', task.localizedDisplayName);
      if (task == ModelTask.music) {
        expect(find.text('LiteVar OpenMusic'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('custom-model-protocol')));
        await tester.pumpAndSettle();
        expect(find.text('LiteVar OpenMusic'), findsNWidgets(2));
        await tester.tap(find.text('/v1/music'));
        await tester.pumpAndSettle();
      }
      await _select(
        tester,
        'vendor',
        task == ModelTask.music ? 'MiniMax' : '千问',
      );
      await tester.pumpAndSettle();

      expect(find.byType(TextField), findsNWidgets(5));
      await tester.enterText(
        _field(_baseUrlIndex),
        'https://api.example.com/v1',
      );
      await tester.enterText(_field(_modelIndex), '${task.name}-generator');
      await _submit(tester);

      final added = controller.added!;
      final restored = ModelInfo.fromRemoteRecord(added.toRemoteRecord());
      expect(restored.task, task);
      expect(restored.inputModalities, [Modality.text]);
      expect(restored.outputModalities, [output]);
      expect(restored.contextSize, isNull);
      expect(restored.maxOutputTokens, isNull);
    });
  }

  testWidgets('上下文 / 最大输出长度位于 API Key 下方且同一行', (tester) async {
    await _openForm(tester);

    final apiKey = tester.getTopLeft(_field(_apiKeyIndex));
    final context = tester.getTopLeft(_field(_contextIndex));
    final maxOutput = tester.getTopLeft(_field(_maxOutputIndex));

    expect(context.dy, greaterThan(apiKey.dy));
    expect(maxOutput.dy, context.dy);
    expect(maxOutput.dx, greaterThan(context.dx));
  });

  testWidgets('新建：最大输出长度默认填充为 4096（不只是 placeholder）', (tester) async {
    final controller = await _openForm(tester);

    expect(_text(tester, _contextIndex), '4096');
    expect(_text(tester, _maxOutputIndex), '4096');

    await tester.enterText(_field(_baseUrlIndex), 'https://api.example.com/v1');
    await tester.enterText(_field(_modelIndex), 'gpt-4o');
    await _submit(tester);

    expect(controller.added?.contextSize, 4096);
    expect(controller.added?.maxOutputTokens, 4096);
  });

  testWidgets('新建：未手动设置时最大输出长度跟随上下文长度', (tester) async {
    final controller = await _openForm(tester);

    await tester.enterText(_field(_contextIndex), '8192');
    expect(_text(tester, _maxOutputIndex), '8192');

    await tester.enterText(_field(_baseUrlIndex), 'https://api.example.com/v1');
    await tester.enterText(_field(_modelIndex), 'gpt-4o');
    await _submit(tester);

    expect(controller.added?.contextSize, 8192);
    expect(controller.added?.maxOutputTokens, 8192);
  });

  testWidgets('新建：手动设置最大输出长度后不再跟随上下文长度', (tester) async {
    final controller = await _openForm(tester);

    await tester.enterText(_field(_maxOutputIndex), '2048');
    await tester.enterText(_field(_contextIndex), '16384');
    expect(_text(tester, _maxOutputIndex), '2048');

    await tester.enterText(_field(_baseUrlIndex), 'https://api.example.com/v1');
    await tester.enterText(_field(_modelIndex), 'gpt-4o');
    await _submit(tester);

    expect(controller.added?.contextSize, 16384);
    expect(controller.added?.maxOutputTokens, 2048);
  });

  testWidgets('新建：清空最大输出长度后提交回落为上下文长度', (tester) async {
    final controller = await _openForm(tester);

    await tester.enterText(_field(_contextIndex), '32768');
    await tester.enterText(_field(_maxOutputIndex), '');
    await tester.enterText(_field(_baseUrlIndex), 'https://api.example.com/v1');
    await tester.enterText(_field(_modelIndex), 'gpt-4o');
    await _submit(tester);

    expect(controller.added?.maxOutputTokens, 32768);
  });

  testWidgets('编辑：从未设置过最大输出长度时填充为当前上下文长度并跟随', (tester) async {
    final controller = await _openForm(
      tester,
      existing: _existing(contextSize: 8192),
    );

    expect(_text(tester, _contextIndex), '8192');
    expect(_text(tester, _maxOutputIndex), '8192');

    await tester.enterText(_field(_contextIndex), '16384');
    expect(_text(tester, _maxOutputIndex), '16384');

    await _submit(tester);

    expect(controller.updated?.contextSize, 16384);
    expect(controller.updated?.maxOutputTokens, 16384);
  });

  testWidgets('编辑：已有最大输出长度时沿用且不跟随上下文长度', (tester) async {
    final controller = await _openForm(
      tester,
      existing: _existing(contextSize: 8192, maxOutputTokens: 1024),
    );

    expect(_text(tester, _maxOutputIndex), '1024');

    await tester.enterText(_field(_contextIndex), '16384');
    expect(_text(tester, _maxOutputIndex), '1024');

    await _submit(tester);

    expect(controller.updated?.contextSize, 16384);
    expect(controller.updated?.maxOutputTokens, 1024);
  });

  testWidgets('非 chat 任务不显示最大输出长度，提交时不设置', (tester) async {
    final controller = await _openForm(tester);
    expect(find.byType(TextField), findsNWidgets(7));

    await _select(tester, 'task', ModelTask.embedding.localizedDisplayName);
    await tester.pumpAndSettle();

    // Only the context length input remains; the max output length input is hidden.
    expect(find.byType(TextField), findsNWidgets(6));
    expect(find.text('最大输出长度'), findsNothing);
    expect(find.text('最大上下文长度'), findsOneWidget);

    await tester.enterText(_field(_baseUrlIndex), 'https://api.example.com/v1');
    await tester.enterText(_field(_modelIndex), 'bge-m3');
    await _submit(tester);

    expect(controller.added?.type, ModelTask.embedding);
    expect(controller.added?.contextSize, 4096);
    expect(controller.added?.maxOutputTokens, isNull);
  });

  testWidgets('切回 chat 任务后最大输出长度重新出现并保持联动', (tester) async {
    final controller = await _openForm(tester);

    await _select(tester, 'task', ModelTask.embedding.localizedDisplayName);
    await tester.pumpAndSettle();
    await tester.enterText(_field(_contextIndex), '8192');
    await _select(tester, 'task', ModelTask.chat.localizedDisplayName);
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNWidgets(7));
    expect(_text(tester, _maxOutputIndex), '8192');

    await tester.enterText(_field(_baseUrlIndex), 'https://api.example.com/v1');
    await tester.enterText(_field(_modelIndex), 'gpt-4o');
    await _submit(tester);

    expect(controller.added?.type, ModelTask.chat);
    expect(controller.added?.maxOutputTokens, 8192);
  });

  testWidgets('编辑非 chat 模型：不显示最大输出长度，已有值保存时清空', (tester) async {
    final controller = await _openForm(
      tester,
      existing: _existing(
        contextSize: 8192,
        maxOutputTokens: 1024,
        task: ModelTask.embedding,
      ),
    );

    expect(find.byType(TextField), findsNWidgets(6));
    expect(find.text('最大输出长度'), findsNothing);

    await _submit(tester);

    expect(controller.updated?.type, ModelTask.embedding);
    expect(controller.updated?.contextSize, 8192);
    expect(controller.updated?.maxOutputTokens, isNull);
  });
}
