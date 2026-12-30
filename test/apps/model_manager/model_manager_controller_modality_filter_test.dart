import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;
import 'package:flutter_test/flutter_test.dart';

/// Skip the heavyweight initialization of [ModelManagerController] (system info / Hive / download recovery, etc.),
/// keeping only the library filter state and methods.
class _TestModelManagerController extends ModelManagerController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

ModelInfo _model(
  String id,
  ModelTask task,
  List<Modality> inputs,
) =>
    ModelInfo(
      id: id,
      name: id,
      description: '',
      size: '',
      parameters: '',
      task: task,
      inputModalities: inputs,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ModelManagerController controller;

  setUp(() {
    controller = _TestModelManagerController();
    controller.allBuiltinModels.value = [
      _model('chat-text', ModelTask.chat, const [Modality.text]),
      _model('chat-vision', ModelTask.chat, const [Modality.text, Modality.image]),
      _model('decision-text', ModelTask.decision, const [Modality.text]),
      _model('decision-vision', ModelTask.decision, const [Modality.text, Modality.image, Modality.video]),
      _model('decision-omni', ModelTask.decision, const [Modality.text, Modality.image, Modality.audio]),
      _model('embedding', ModelTask.embedding, const [Modality.text]),
    ];
  });

  tearDown(() {
    // ignore: invalid_use_of_protected_member
    controller.onClose();
  });

  List<String> ids() => controller.filteredModels.map((m) => m.id).toList();

  group('supportsModalitySubFilter', () {
    test('only chat and decision have a secondary filter', () {
      expect(ModelManagerController.supportsModalitySubFilter(ModelTask.chat), isTrue);
      expect(ModelManagerController.supportsModalitySubFilter(ModelTask.decision), isTrue);
      expect(ModelManagerController.supportsModalitySubFilter(ModelTask.embedding), isFalse);
      expect(ModelManagerController.supportsModalitySubFilter(ModelTask.asr), isFalse);
      expect(ModelManagerController.supportsModalitySubFilter(ModelTask.tts), isFalse);
      expect(ModelManagerController.supportsModalitySubFilter(null), isFalse);
    });
  });

  group('availableModalitiesOf', () {
    test('counts only the input modalities of the given task', () {
      expect(
        controller.availableModalitiesOf(ModelTask.chat),
        {Modality.text, Modality.image},
      );
      expect(
        controller.availableModalitiesOf(ModelTask.decision),
        {Modality.text, Modality.image, Modality.video, Modality.audio},
      );
    });

    test('is empty for a task without models', () {
      expect(controller.availableModalitiesOf(ModelTask.tts), isEmpty);
    });
  });

  group('secondary modality filter', () {
    setUp(() => controller.setTypeFilter(null));

    test('narrows the chat models by input modality', () {
      controller.setTypeFilter(ModelTask.chat);
      controller.setModalityFilter(Modality.image);

      expect(ids(), ['chat-vision']);
    });

    test('narrows the decision models by input modality', () {
      controller.setTypeFilter(ModelTask.decision);
      expect(ids(), ['decision-text', 'decision-vision', 'decision-omni']);

      controller.setModalityFilter(Modality.video);
      expect(ids(), ['decision-vision']);

      controller.setModalityFilter(Modality.audio);
      expect(ids(), ['decision-omni']);

      controller.setModalityFilter(null);
      expect(ids(), ['decision-text', 'decision-vision', 'decision-omni']);
    });

    test('is ignored under a type without a secondary filter', () {
      controller.setTypeFilter(ModelTask.embedding);
      controller.setModalityFilter(Modality.image);

      expect(controller.selectedModalityFilter.value, isNull);
      expect(ids(), ['embedding']);
    });

    test('is ignored under "All"', () {
      controller.setModalityFilter(Modality.image);

      expect(controller.selectedModalityFilter.value, isNull);
      expect(ids(), hasLength(6));
    });

    test('is cleared when the primary type changes', () {
      controller.setTypeFilter(ModelTask.decision);
      controller.setModalityFilter(Modality.video);

      controller.setTypeFilter(ModelTask.chat);

      expect(controller.selectedModalityFilter.value, isNull);
      expect(ids(), ['chat-text', 'chat-vision']);
    });

    test('is cleared by the recommended filter', () {
      controller.setTypeFilter(ModelTask.decision);
      controller.setModalityFilter(Modality.video);

      controller.setRecommendedFilter();

      expect(controller.selectedModalityFilter.value, isNull);
    });
  });
}
