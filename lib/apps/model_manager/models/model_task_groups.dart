import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;

import 'model_info.dart';

/// Display order of the model tasks inside a group.
const List<ModelTask> modelTaskDisplayOrder = [
  ModelTask.chat,
  ModelTask.realtime,
  ModelTask.embedding,
  ModelTask.tts,
  ModelTask.asr,
  ModelTask.decision,
  ModelTask.image,
  ModelTask.video,
  ModelTask.music,
];

/// The models of one task inside a group.
class ModelTaskSection {
  final ModelTask task;
  final List<ModelInfo> models;

  const ModelTaskSection(this.task, this.models);
}

/// Groups [models] by task.
///
/// Sections come in [modelTaskDisplayOrder]; tasks without models are left out and the models of a
/// task keep their order. A task missing from [modelTaskDisplayOrder] (for example one added later)
/// is appended at the end instead of being dropped, so no model can silently disappear from the page.
List<ModelTaskSection> groupModelsByTask(List<ModelInfo> models) {
  final grouped = <ModelTask, List<ModelInfo>>{};
  for (final model in models) {
    grouped.putIfAbsent(model.type, () => []).add(model);
  }
  return [
    for (final task in modelTaskDisplayOrder)
      if (grouped.containsKey(task)) ModelTaskSection(task, grouped[task]!),
    for (final entry in grouped.entries)
      if (!modelTaskDisplayOrder.contains(entry.key))
        ModelTaskSection(entry.key, entry.value),
  ];
}

/// Whether the task sub-headers of a group are worth showing.
///
/// A group whose models are all chat models needs none (chat is the implicit default, and benefit card
/// and most app groups only hold chat models). Any other group does: several tasks need telling apart,
/// and a group of only embedding / tts / asr / decision models must not lose that information.
bool shouldShowTaskSections(List<ModelTaskSection> sections) {
  if (sections.isEmpty) return false;
  if (sections.length > 1) return true;
  return sections.first.task != ModelTask.chat;
}
