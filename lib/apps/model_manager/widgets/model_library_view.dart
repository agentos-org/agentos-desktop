import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;
import '../controllers/model_manager_controller.dart';
import 'model_card.dart';
import 'model_task_chip.dart';

/// Model library page
class ModelLibraryView extends StatelessWidget {
  final TextEditingController searchController;
  
  const ModelLibraryView({
    super.key,
    required this.searchController,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey;
    final searchBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final searchIconColor = isDark ? Colors.white54 : Colors.grey.shade400;
    final emptyIconColor = isDark ? Colors.white38 : Colors.grey.shade300;
    final emptyTextColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final emptyHintColor = isDark ? Colors.white54 : Colors.grey.shade500;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'modelLibrary'.tr,
                      style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: titleColor),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'modelLibraryDesc'.tr,
                      style: TextStyle(fontSize: 14, color: subtitleColor),
                    ),
                  ],
                ),
              ),
              _IEvalLinkButton(isDark: isDark),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Container(
            height: 44,
            decoration: BoxDecoration(
              color: searchBg,
              borderRadius: BorderRadius.circular(10),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.05),
                  blurRadius: 10,
                ),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(width: 14),
                Icon(Icons.search, color: searchIconColor, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: searchController,
                    style: TextStyle(color: titleColor, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'searchModelHint'.tr,
                      hintStyle: TextStyle(color: searchIconColor),
                      border: InputBorder.none,
                      isCollapsed: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    onChanged: (value) {
                      Get.find<ModelManagerController>().setSearchQuery(value);
                    },
                  ),
                ),
                Obx(() {
                  final controller = Get.find<ModelManagerController>();
                  if (controller.searchQuery.value.isNotEmpty) {
                    return IconButton(
                      icon: Icon(Icons.clear, color: searchIconColor, size: 20),
                      onPressed: () {
                        searchController.clear();
                        controller.setSearchQuery('');
                      },
                      tooltip: 'clearSearchTooltip'.tr,
                    );
                  }
                  return const SizedBox.shrink();
                }),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        // Type filter button
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Obx(() {
            final controller = Get.find<ModelManagerController>();
            final isRecommended = controller.isRecommendedFilter.value;
            final currentFilter = controller.selectedTypeFilter.value;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _TypeFilterChip(
                    label: 'recommended'.tr,
                    icon: Icons.thumb_up_alt_rounded,
                    color: const Color(0xFFEF4444),
                    isSelected: isRecommended,
                    onTap: () => controller.setRecommendedFilter(),
                  ),
                  const SizedBox(width: 8),
                  _TypeFilterChip(
                    label: 'all'.tr,
                    icon: Icons.apps_rounded,
                    color: isDark ? Colors.white70 : Colors.grey.shade600,
                    isSelected: !isRecommended && currentFilter == null,
                    onTap: () => controller.setTypeFilter(null),
                  ),
                  const SizedBox(width: 8),
                  for (final type in ModelTask.values)
                    if (type.supportsLocalModel)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _TypeFilterChip.fromModelType(
                          type: type,
                          isSelected: !isRecommended && currentFilter == type,
                          onTap: () => controller.setTypeFilter(type),
                        ),
                      ),
                ],
              ),
            );
          }),
        ),
        // Secondary filter: the Modality submenu is shown only when a type that has one (Chat / Decision) is selected
        Obx(() {
          final controller = Get.find<ModelManagerController>();
          final selectedType = controller.selectedTypeFilter.value;
          final showSubFilter = !controller.isRecommendedFilter.value &&
              ModelManagerController.supportsModalitySubFilter(selectedType);
          return AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            alignment: Alignment.topCenter,
            child: showSubFilter
                ? _ModalitySubFilter(
                    // Keyed by task so that switching Chat <-> Decision rebuilds the bar instead of morphing it
                    key: ValueKey(selectedType),
                    task: selectedType!,
                  )
                : const SizedBox(width: double.infinity),
          );
        }),
        const SizedBox(height: 14),
        // Model list
        Expanded(
          child: Obx(() {
            final controller = Get.find<ModelManagerController>();
            final displayModels = controller.filteredModels;
            final hasSearchQuery = controller.searchQuery.value.isNotEmpty;
            final hasTypeFilter = !controller.isRecommendedFilter.value && controller.selectedTypeFilter.value != null;
            
            if (controller.allBuiltinModels.isEmpty) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.memory_rounded, size: 64, color: emptyIconColor),
                    const SizedBox(height: 16),
                    Text(
                      'noAvailableModels'.tr,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: emptyTextColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'noAvailableModelsHint'.tr,
                      style: TextStyle(fontSize: 13, color: emptyHintColor),
                    ),
                  ],
                ),
              );
            }

            if (displayModels.isEmpty && (hasSearchQuery || hasTypeFilter)) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.search_off_rounded, size: 64, color: emptyIconColor),
                    const SizedBox(height: 16),
                    Text(
                      'noMatchingModels'.tr,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: emptyTextColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'noMatchingModelsHint'.tr,
                      style: TextStyle(fontSize: 13, color: emptyHintColor),
                    ),
                    const SizedBox(height: 16),
                    TextButton.icon(
                      onPressed: () {
                        searchController.clear();
                        controller.setSearchQuery('');
                      },
                      icon: const Icon(Icons.clear, size: 18),
                      label: Text('clearSearch'.tr),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF667eea),
                      ),
                    ),
                  ],
                ),
              );
            }
            
            return ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              itemCount: displayModels.length,
              itemBuilder: (context, index) {
                return ModelCard(model: displayModels[index]);
              },
            );
          }),
        ),
      ],
    );
  }
}

/// Color and icon of the primary filter chip of a model [task]
///
/// Shared by the primary chips and the secondary bar, which borrows the color of its parent chip.
({Color color, IconData icon}) _taskFilterStyle(ModelTask task) {
  switch (task) {
    case ModelTask.image:
    case ModelTask.video:
    case ModelTask.music:
    case ModelTask.realtime:
      throw UnsupportedError('${task.name} is not a local model task');
    case ModelTask.chat:
      return (color: const Color(0xFF667eea), icon: Icons.chat_rounded);
    case ModelTask.embedding:
      return (color: const Color(0xFF10B981), icon: Icons.hub_rounded);
    case ModelTask.tts:
      return (color: const Color(0xFFEC4899), icon: Icons.record_voice_over_rounded);
    case ModelTask.asr:
      return (color: const Color(0xFF8B5CF6), icon: Icons.hearing_rounded);
    case ModelTask.decision:
      return (color: const Color(0xFFF59E0B), icon: Icons.fact_check_rounded);
  }
}

/// Secondary Modality filter bar under a primary type that has one (Chat / Decision)
///
/// Only shows the input Modalities that actually appear in the model list of [task]; when the main type is switched,
/// the Controller clears the Modality selection automatically, and the parent collapses this component according to the selected type.
/// The "Filter by modality" title and the "All" button are not shown - click a selected chip again to deselect it.
///
/// Visually it sits under the primary chips as their child: a soft panel tinted with the color of the parent type, left-aligned
/// with the primary row and slightly taller than the chips it holds. The chips inside look like the [ModalityChip]s shown
/// on the model cards, only a bit smaller.
class _ModalitySubFilter extends StatelessWidget {
  /// The selected primary type this bar belongs to.
  final ModelTask task;

  const _ModalitySubFilter({super.key, required this.task});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final controller = Get.find<ModelManagerController>();
    final parentColor = _taskFilterStyle(task).color;

    return Obx(() {
      final available = controller.availableModalitiesOf(task).toList()
        ..sort((a, b) => a.index.compareTo(b.index));
      if (available.isEmpty) return const SizedBox.shrink();

      final selected = controller.selectedModalityFilter.value;

      return Padding(
        // Same 24 horizontal inset as the primary row, so the panel starts exactly where the primary chips start.
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: parentColor.withValues(alpha: isDark ? 0.10 : 0.06),
            borderRadius: BorderRadius.circular(10),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: available.map((m) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _SubFilterChip(
                    modality: m,
                    isSelected: selected == m,
                    onTap: () => controller.setModalityFilter(
                      selected == m ? null : m,
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      );
    });
  }
}

/// Secondary filter chip: the [ModalityChip] of the model cards, a bit smaller, made clickable
///
/// Color and icon come from [ModalityChip.styleOf], and the shape (corner radius 6, translucent same-color background, icon
/// + text) is the same as the card chip, so the filter reads as "these are the tags you will see on the models".
/// Unselected looks exactly like the card chip; selected gets a deeper background and a same-color outline, like the
/// selected state of the primary chips. The outline is always laid out (transparent when unselected), so selecting a chip
/// does not shift its neighbours.
class _SubFilterChip extends StatelessWidget {
  final Modality modality;
  final bool isSelected;
  final VoidCallback onTap;

  const _SubFilterChip({
    required this.modality,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final style = ModalityChip.styleOf(modality);
    final color = style.color;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          // The card chip pads 8x3; 1px of that is taken by the outline.
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
          decoration: BoxDecoration(
            color: color.withValues(alpha: isSelected ? 0.22 : 0.10),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: isSelected ? color.withValues(alpha: 0.5) : Colors.transparent,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(style.icon, size: 11, color: color),
              const SizedBox(width: 3),
              Text(
                modality.localizedDisplayName,
                style: TextStyle(
                  fontSize: 10.5,
                  color: color,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Type filter button (styled like ModelTaskChip, with a darker selected state)
class _TypeFilterChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final bool isSelected;
  final VoidCallback onTap;

  const _TypeFilterChip({
    required this.label,
    required this.icon,
    required this.color,
    required this.isSelected,
    required this.onTap,
  });

  factory _TypeFilterChip.fromModelType({
    required ModelTask type,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final style = _taskFilterStyle(type);
    return _TypeFilterChip(
      label: type.localizedDisplayName,
      icon: style.icon,
      color: style.color,
      isSelected: isSelected,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bgColor = isSelected
        ? color.withValues(alpha: 0.18)
        : color.withValues(alpha: 0.08);
    final textColor = isSelected ? color : color.withValues(alpha: 0.6);

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(6),
          border: isSelected
              ? Border.all(color: color.withValues(alpha: 0.4), width: 1)
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: textColor),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: textColor,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IEvalLinkButton extends StatefulWidget {
  final bool isDark;
  const _IEvalLinkButton({required this.isDark});

  @override
  State<_IEvalLinkButton> createState() => _IEvalLinkButtonState();
}

class _IEvalLinkButtonState extends State<_IEvalLinkButton> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    const accentColor = Color(0xFF667eea);
    final labelColor = widget.isDark ? Colors.white70 : Colors.grey.shade600;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => launchUrl(
          Uri.parse('https://github.com/i-evaluation/i-eval'),
          mode: LaunchMode.externalApplication,
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: _hovering
                ? accentColor.withValues(alpha: 0.12)
                : accentColor.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _hovering
                  ? accentColor.withValues(alpha: 0.3)
                  : accentColor.withValues(alpha: 0.15),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.assessment_outlined,
                size: 14,
                color: _hovering ? accentColor : labelColor,
              ),
              const SizedBox(width: 6),
              Text(
                'ievalTitle'.tr,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: _hovering ? accentColor : labelColor,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.open_in_new,
                size: 12,
                color: _hovering
                    ? accentColor
                    : labelColor.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
