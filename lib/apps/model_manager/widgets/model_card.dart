import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/model_manager_controller.dart';
import '../models/model_info.dart';
import 'model_task_chip.dart';
import 'download_actions.dart';

/// Model card in the model library
class ModelCard extends StatelessWidget {
  final ModelInfo model;
  
  const ModelCard({super.key, required this.model});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();
    final downloadStatusText = controller.downloadStatus[model.id];
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    // Light mode stays as is with no title color; dark mode uses the theme color
    final titleColor = isDark ? theme.textTheme.titleMedium?.color : null;
    final descriptionColor =
        isDark ? Colors.white.withValues(alpha: 0.75) : Colors.grey.shade600;
    final parameterBadgeBackground =
        isDark ? const Color(0xFF3A3A3C) : Colors.grey.shade100;
    final parameterBadgeTextColor =
        isDark ? Colors.white : Colors.grey.shade700;
    final quantizationBadgeBackground = isDark
        ? const Color(0xFF0A84FF).withValues(alpha: 0.18)
        : Colors.blue.shade50;
    final quantizationBadgeTextColor =
        isDark ? const Color(0xFF4DB5FF) : Colors.blue.shade700;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.3)
                : Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Colors.primaries[model.id.hashCode % Colors.primaries.length].shade400,
                      Colors.primaries[(model.id.hashCode + 5) % Colors.primaries.length].shade600,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.smart_toy_rounded, color: Colors.white, size: 28),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // First row: title + task type + input modalities (chat / decision) + running badge
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          model.displayName,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: titleColor,
                          ),
                        ),
                        ModelTaskChip(task: model.type),
                        if (model.showsInputModalities)
                          ...model.inputModalities.map(
                            (m) => ModalityChip(modality: m),
                          ),
                        if (model.isRunning)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFF34C759)
                                  .withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.play_arrow,
                                    color: Color(0xFF34C759), size: 14),
                                const SizedBox(width: 2),
                                Text(
                                  'running'.tr,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF34C759),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    // Second row: data size + quantization (same spec as the first-row tags)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: parameterBadgeBackground,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            model.parameters,
                            style: TextStyle(
                              fontSize: 11,
                              color: parameterBadgeTextColor,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: quantizationBadgeBackground,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            model.quantization,
                            style: TextStyle(
                              fontSize: 11,
                              color: quantizationBadgeTextColor,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              // Action button
              DownloadActions(model: model, downloadStatusText: downloadStatusText),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            model.localizedDescription,
            style: TextStyle(
              fontSize: 13,
              color: descriptionColor,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
