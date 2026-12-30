import 'package:flutter/material.dart';
import 'package:agentos_runtime/agentos_runtime.dart';

/// Model task tag
///
/// Renders color + icon + task name (with i18n) per [ModelTask].
class ModelTaskChip extends StatelessWidget {
  final ModelTask task;

  const ModelTaskChip({super.key, required this.task});

  static const _taskStyles = <ModelTask, ({Color color, IconData icon})>{
    ModelTask.chat: (color: Color(0xFF667eea), icon: Icons.chat_rounded),
    ModelTask.embedding: (color: Color(0xFF10B981), icon: Icons.hub_rounded),
    ModelTask.asr: (color: Color(0xFF8B5CF6), icon: Icons.hearing_rounded),
    ModelTask.tts: (color: Color(0xFFEC4899), icon: Icons.record_voice_over_rounded),
    ModelTask.decision: (color: Color(0xFFF59E0B), icon: Icons.fact_check_rounded),
    ModelTask.image: (color: Color(0xFF0284C7), icon: Icons.image_rounded),
    ModelTask.video: (color: Color(0xFF7C3AED), icon: Icons.videocam_rounded),
    ModelTask.music: (color: Color(0xFFDB2777), icon: Icons.music_note_rounded),
    ModelTask.realtime: (
      color: Color(0xFF0D9488),
      icon: Icons.graphic_eq_rounded,
    ),
  };

  static const _fallbackStyle = (color: Color(0xFF6B7280), icon: Icons.smart_toy_rounded);

  /// Accent color of [task], shared with other widgets that need to match the chip (such as the task
  /// sub-headers of a model group).
  static Color colorOf(ModelTask task) => (_taskStyles[task] ?? _fallbackStyle).color;

  @override
  Widget build(BuildContext context) {
    final style = _taskStyles[task] ?? _fallbackStyle;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: style.color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(style.icon, size: 12, color: style.color),
          const SizedBox(width: 4),
          Text(
            task.localizedDisplayName,
            style: TextStyle(
              fontSize: 11,
              color: style.color,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// Modality tag
///
/// Visually the same spec as [ModelTaskChip] (corner radius 6 / translucent same-color background / icon + i18n text),
/// and only the accent color and icon switch per [Modality]. Used in the "Model library" and "Local models" cards to show
/// the list of input modalities supported by chat models.
class ModalityChip extends StatelessWidget {
  final Modality modality;

  const ModalityChip({super.key, required this.modality});

  static const _modalityStyles = <Modality, ({Color color, IconData icon})>{
    Modality.text: (color: Color(0xFF64748B), icon: Icons.text_fields_rounded),
    Modality.image: (color: Color(0xFF0EA5E9), icon: Icons.image_rounded),
    Modality.audio: (color: Color(0xFFF59E0B), icon: Icons.audiotrack_rounded),
    Modality.video: (color: Color(0xFF8B5CF6), icon: Icons.videocam_rounded),
    Modality.decisions: (color: Color(0xFFD97706), icon: Icons.fact_check_rounded),
  };

  /// Accent color and icon of [modality], shared with other widgets that must look like this chip (such as the
  /// secondary filter of the model library, which filters by the very modalities these chips show).
  static ({Color color, IconData icon}) styleOf(Modality modality) =>
      _modalityStyles[modality] ??
      (color: const Color(0xFF6B7280), icon: Icons.label_outline_rounded);

  @override
  Widget build(BuildContext context) {
    final style = styleOf(modality);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: style.color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(style.icon, size: 12, color: style.color),
          const SizedBox(width: 4),
          Text(
            modality.localizedDisplayName,
            style: TextStyle(
              fontSize: 11,
              color: style.color,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

