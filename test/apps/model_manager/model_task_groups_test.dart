import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/apps/model_manager/models/model_task_groups.dart';
import 'package:agentos_runtime/agentos_runtime.dart' show ModelTask;
import 'package:flutter_test/flutter_test.dart';

ModelInfo _model(String id, ModelTask task) => ModelInfo(
  id: id,
  name: id,
  description: '',
  size: '',
  parameters: '',
  task: task,
  isRemote: true,
);

void main() {
  group('groupModelsByTask', () {
    test('returns nothing for no models', () {
      expect(groupModelsByTask(const []), isEmpty);
    });

    test(
      'lists the sections in the display order whatever the input order',
      () {
        final sections = groupModelsByTask([
          _model('music-1', ModelTask.music),
          _model('decision-1', ModelTask.decision),
          _model('asr-1', ModelTask.asr),
          _model('video-1', ModelTask.video),
          _model('chat-1', ModelTask.chat),
          _model('realtime-1', ModelTask.realtime),
          _model('tts-1', ModelTask.tts),
          _model('image-1', ModelTask.image),
          _model('embed-1', ModelTask.embedding),
        ]);

        expect(sections.map((s) => s.task).toList(), [
          ModelTask.chat,
          ModelTask.realtime,
          ModelTask.embedding,
          ModelTask.tts,
          ModelTask.asr,
          ModelTask.decision,
          ModelTask.image,
          ModelTask.video,
          ModelTask.music,
        ]);
        expect(modelTaskDisplayOrder, [
          ModelTask.chat,
          ModelTask.realtime,
          ModelTask.embedding,
          ModelTask.tts,
          ModelTask.asr,
          ModelTask.decision,
          ModelTask.image,
          ModelTask.video,
          ModelTask.music,
        ]);
      },
    );

    test('omits the tasks without models', () {
      final sections = groupModelsByTask([
        _model('embed-1', ModelTask.embedding),
        _model('chat-1', ModelTask.chat),
      ]);

      expect(sections.map((s) => s.task).toList(), [
        ModelTask.chat,
        ModelTask.embedding,
      ]);
    });

    test('keeps the order of the models inside a task', () {
      final sections = groupModelsByTask([
        _model('c', ModelTask.chat),
        _model('e', ModelTask.embedding),
        _model('a', ModelTask.chat),
        _model('b', ModelTask.chat),
      ]);

      expect(sections.first.models.map((m) => m.id).toList(), ['c', 'a', 'b']);
      expect(sections.last.models.map((m) => m.id).toList(), ['e']);
    });
  });

  group('shouldShowTaskSections', () {
    test('is false without any section', () {
      expect(shouldShowTaskSections(const []), isFalse);
    });

    test('is false for a group of chat models only', () {
      final sections = groupModelsByTask([
        _model('a', ModelTask.chat),
        _model('b', ModelTask.chat),
      ]);

      expect(shouldShowTaskSections(sections), isFalse);
    });

    test('is true once there is more than one task', () {
      final sections = groupModelsByTask([
        _model('a', ModelTask.chat),
        _model('b', ModelTask.embedding),
      ]);

      expect(shouldShowTaskSections(sections), isTrue);
    });

    test('is true for a group of a single non-chat task', () {
      final sections = groupModelsByTask([_model('a', ModelTask.embedding)]);

      expect(shouldShowTaskSections(sections), isTrue);
    });
  });
}
