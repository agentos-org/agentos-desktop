import 'package:agentos_api/agentos_api.dart' show CustomModelEndpoint;
import 'package:agentos_runtime/agentos_runtime.dart' show ModelTask;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../services/system/notification_service.dart';
import '../controllers/model_manager_controller.dart';
import '../models/model_info.dart';
import 'delete_confirm_dialog.dart';
import 'model_group_widgets.dart';
import 'model_task_chip.dart';
import 'name_avatar.dart';

/// Third-party app models page
class AppModelsView extends StatelessWidget {
  const AppModelsView({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'appModels'.tr,
                      style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: titleColor),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'appModelsDesc'.tr,
                      style: TextStyle(fontSize: 14, color: subtitleColor),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.refresh, color: titleColor),
                onPressed: () => Get.find<ModelManagerController>().refreshAppModels(),
                tooltip: 'refresh'.tr,
              ),
            ],
          ),
        ),
        Expanded(
          child: Obx(() {
            final controller = Get.find<ModelManagerController>();
            final models = controller.visibleAppModels;

            if (models.isEmpty) {
              return _buildEmptyState(context);
            }

            // Grouped by app: keyed by bundleId (falling back to the app name when missing),
            // to avoid apps with the same name but different bundleIds being merged and then operated on as a whole by mistake.
            final groupedByApp = <String, List<ModelInfo>>{};
            for (final model in models) {
              groupedByApp.putIfAbsent(model.appGroupKey, () => []).add(model);
            }

            String labelOf(List<ModelInfo> group) {
              final label = group.first.appLabel;
              return label.isEmpty ? 'unknown'.tr : label;
            }

            final apps = groupedByApp.entries.toList()
              ..sort((a, b) {
                final byLabel = labelOf(a.value).compareTo(labelOf(b.value));
                return byLabel != 0 ? byLabel : a.key.compareTo(b.key);
              });

            return ModelGroupScrollView(
              groupSlivers: [
                for (final app in apps)
                  _AppModelSection(
                    key: ValueKey('app-section-${app.key}'),
                    appKey: app.key,
                    appLabel: labelOf(app.value),
                    bundleId: app.value.first.appBundleId?.trim() ?? '',
                    models: app.value,
                  ),
              ],
            );
          }),
        ),
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Align(
      alignment: const Alignment(0, -0.3),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.apps_rounded, size: 72, color: Colors.grey.shade300),
          const SizedBox(height: 20),
          Text(
            'noAppModels'.tr,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w500,
              color: Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'appModelsEmptyHint'.tr,
            style: TextStyle(fontSize: 14, color: Colors.grey.shade500),
          ),
        ],
      ),
    );
  }
}

/// Delete button of an app header or an app model row: an icon without a background, so it does not
/// compete with the switch next to it. [compact] is the smaller one of the model rows, which go with
/// their compact switch.
class _DeleteButton extends StatelessWidget {
  final VoidCallback onPressed;
  final bool compact;

  const _DeleteButton({required this.onPressed, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final extent = compact ? 28.0 : 32.0;
    return IconButton(
      onPressed: onPressed,
      tooltip: 'delete'.tr,
      icon: const Icon(Icons.delete_outline_rounded),
      iconSize: compact ? 16 : 18,
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(width: extent, height: extent),
      color: isDark ? Colors.grey.shade500 : Colors.grey.shade400,
    );
  }
}

/// The whole block of one app: a collapsible, pinned app header + the models under that app in one container.
///
/// This is a sliver: it has to live in the same scroll view as the other apps so that its header can
/// stay pinned while its models scroll by.
class _AppModelSection extends StatelessWidget {
  /// App group key ([ModelInfo.appGroupKey]); collapse / enable-disable / delete of a whole app are all located through it.
  final String appKey;
  final String appLabel;
  final String bundleId;
  final List<ModelInfo> models;

  const _AppModelSection({
    super.key,
    required this.appKey,
    required this.appLabel,
    required this.bundleId,
    required this.models,
  });

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();

    return Obx(
      () => ModelGroupSliver(
        collapsed: controller.isAppCollapsed(appKey),
        header: _AppHeader(appKey: appKey, appLabel: appLabel, bundleId: bundleId),
        body: ModelTaskSections(
          models: models,
          rowBuilder: (model) => _AppModelRow(model: model),
        ),
      ),
    );
  }
}

/// App header: collapse arrow + app name + enabled count + whole-app switch + whole-app delete.
class _AppHeader extends StatelessWidget {
  final String appKey;
  final String appLabel;
  final String bundleId;

  const _AppHeader({
    required this.appKey,
    required this.appLabel,
    required this.bundleId,
  });

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();

    return Obx(() {
      final live = controller.appModelsOfApp(appKey);

      return ModelGroupHeader(
        avatar: ModelGroupAvatarGlow(
          color: appAvatarColors(appKey).last,
          child: NameAvatar(
            // When the app name is missing, appLabel falls back to bundleId, in which case the last segment is taken (com.vendor.notes -> notes).
            name: appLabel == bundleId ? bundleId.split('.').last : appLabel,
            size: kModelGroupAvatarSize,
            radius: kModelGroupAvatarRadius,
            colors: appAvatarColors(appKey),
          ),
        ),
        title: appLabel,
        subtitle: bundleId.isNotEmpty && bundleId != appLabel ? bundleId : null,
        collapsed: controller.isAppCollapsed(appKey),
        enabledCount: live.where((m) => !m.isDisabled).length,
        totalCount: live.length,
        onToggleCollapsed: () => controller.toggleAppCollapsed(appKey),
        // The whole-app switch only shows while collapsed; the delete button is always shown.
        onToggleAll: (disabled) => controller.setAppModelsDisabledOfApp(appKey, disabled),
        actions: [_DeleteButton(onPressed: () => _confirmDeleteApp(controller))],
        inkEffects: false,
      );
    });
  }

  Future<void> _confirmDeleteApp(ModelManagerController controller) async {
    final count = controller.appModelsOfApp(appKey).length;
    if (count == 0) return;

    final confirmed = await showDeleteConfirmDialog(
      title: 'confirmDeleteAppModelsTitle'.tr,
      message: 'confirmDeleteAppModels'.trParams({
        'app': appLabel,
        'count': '$count',
      }),
    );
    if (!confirmed) return;

    final removed = await controller.deleteAppModelsOfApp(appKey);
    if (removed.isEmpty) return;
    NotificationService.instance.success(
      'deleted'.tr,
      'appModelsDeleted'.trParams({
        'app': appLabel,
        'count': '${removed.length}',
      }),
    );
  }
}

class _AppModelRow extends StatelessWidget {
  final ModelInfo model;

  const _AppModelRow({required this.model});

  @override
  Widget build(BuildContext context) {
    final paths = model.modelEndpoints;
    final labels = paths
        .map(CustomModelEndpoint.parse)
        .whereType<CustomModelEndpoint>()
        .map((endpoint) => endpoint.label)
        .join(', ');
    final detail = [
      if (model.alias.isNotEmpty) (paths.isEmpty ? model.alias : model.name),
      if (paths.isEmpty)
        'appModelRequiresProtocol'.tr
      else ...[
        if (labels.isNotEmpty) labels,
        modelVendorLabel(model.provider),
        paths.join(', '),
      ],
    ].join(' · ');
    return ModelGroupRow(
      avatar: NameAvatar(
        name: model.displayName,
        size: kModelGroupAvatarSize,
        radius: kModelGroupAvatarRadius,
        colors: modelAvatarColors(model.id),
      ),
      name: model.displayName,
      attributes: [
        if (model.showsInputModalities)
          ...model.inputModalities.map((m) => ModalityChip(modality: m)),
      ],
      alias: detail,
      description: model.description,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Obx(() {
            final controller = Get.find<ModelManagerController>();
            // The id of an app model is a gateway-generated hashid, globally unique, so it is located directly by id.
            final idx = controller.appModels.indexWhere((m) => m.id == model.id);
            final disabled = idx != -1 ? controller.appModels[idx].isDisabled : model.isDisabled;
            return ModelGroupSwitch(
              compact: true,
              value: !disabled,
              onChanged: (_) => controller.toggleAppModelDisabled(model.id),
            );
          }),
          if (model.type == ModelTask.realtime)
            IconButton(
              tooltip: 'apiDocs'.tr,
              icon: const Icon(Icons.api_rounded, size: 18),
              onPressed: () =>
                  Get.find<ModelManagerController>().openApiDocs(model),
            ),
          const SizedBox(width: 6),
          _DeleteButton(
            compact: true,
            onPressed: () => _confirmDelete(Get.find<ModelManagerController>()),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(ModelManagerController controller) async {
    final confirmed = await showDeleteConfirmDialog(
      title: 'confirmDeleteModel'.tr,
      message: 'confirmDeleteAppModel'.trParams({'name': model.displayName}),
    );
    if (!confirmed) return;

    final removed = await controller.deleteAppModel(model.id);
    if (removed == null) return;
    NotificationService.instance.success(
      'deleted'.tr,
      'appModelDeleted'.trParams({'name': removed.displayName}),
    );
  }
}
