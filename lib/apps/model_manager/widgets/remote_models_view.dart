import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../services/remote/remote_api_service.dart';
import '../../settings/dialog/login_dialog.dart';
import '../controllers/model_manager_controller.dart';
import '../models/model_info.dart';
import '../models/platform_model_group.dart';
import 'custom_remote_models_view.dart';
import 'model_group_widgets.dart';
import 'model_spec_line.dart';
import 'model_task_chip.dart';
import 'name_avatar.dart';

/// Remote models page (includes switching between the "Platform models" and "Custom models" sub-tabs)
class RemoteModelsView extends StatefulWidget {
  const RemoteModelsView({super.key});

  @override
  State<RemoteModelsView> createState() => _RemoteModelsViewState();
}

class _RemoteModelsViewState extends State<RemoteModelsView> {
  int _subTabIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Get.find<ModelManagerController>().refreshRemoteModels();
    });
  }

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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'remoteModels'.tr,
                          style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: titleColor),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'remoteModelsDesc'.tr,
                          style: TextStyle(fontSize: 14, color: subtitleColor),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              SizedBox(
                height: 40,
                child: Row(
                  children: [
                    _buildSegmentedTabs(context),
                    const Spacer(),
                    if (_subTabIndex == 0)
                      IconButton(
                        icon: Icon(Icons.refresh, color: titleColor),
                        onPressed: () => Get.find<ModelManagerController>().refreshRemoteModels(),
                        tooltip: 'refresh'.tr,
                      ),
                    if (_subTabIndex == 1)
                      TextButton.icon(
                        onPressed: () => showCustomRemoteModelFormDialog(),
                        icon: Icon(Icons.add_rounded, size: 18, color: titleColor),
                        label: Text(
                          'add'.tr,
                          style: TextStyle(color: titleColor, fontWeight: FontWeight.w500),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _subTabIndex == 0
              ? const _PlatformModelsSubView()
              : const CustomRemoteModelsView(),
        ),
      ],
    );
  }

  Widget _buildSegmentedTabs(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = isDark ? Colors.white.withValues(alpha: 0.1) : Colors.grey.shade300;

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: borderColor, width: 1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildSegmentItem(context, 0, 'platformTab'.tr, isFirst: true),
          Container(width: 1, height: 28, color: borderColor),
          _buildSegmentItem(context, 1, 'customTab'.tr, isLast: true),
        ],
      ),
    );
  }

  Widget _buildSegmentItem(
    BuildContext context,
    int index,
    String label, {
    bool isFirst = false,
    bool isLast = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSelected = _subTabIndex == index;

    final bgColor = isSelected
        ? (isDark ? const Color(0xFF667eea).withValues(alpha: 0.15) : const Color(0xFF667eea).withValues(alpha: 0.08))
        : Colors.transparent;
    final textColor = isSelected
        ? const Color(0xFF667eea)
        : (isDark ? Colors.white60 : Colors.grey.shade600);

    return GestureDetector(
      onTap: () => setState(() => _subTabIndex = index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        constraints: const BoxConstraints(minWidth: 88),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.horizontal(
            left: isFirst ? const Radius.circular(7) : Radius.zero,
            right: isLast ? const Radius.circular(7) : Radius.zero,
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Opacity(
              opacity: 0,
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

}

/// Platform models subview (cloud-synced, read-only)
class _PlatformModelsSubView extends StatelessWidget {
  const _PlatformModelsSubView();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final controller = Get.find<ModelManagerController>();
      final groups = controller.platformModelGroups;

      // Nothing to show: no models and no benefit card (a card without models still gets its own group).
      if (groups.isEmpty) {
        final isAuthenticated = RemoteApiService.instance.isAuthenticated;
        return Align(
          alignment: const Alignment(0, -0.3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, size: 72, color: Colors.grey.shade300),
              const SizedBox(height: 20),
              Text(
                'noPlatformModels'.tr,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  color: Colors.grey.shade600,
                ),
              ),
              const SizedBox(height: 8),
              if (isAuthenticated)
                Text(
                  'platformModelsEmptyHint'.tr,
                  style: TextStyle(fontSize: 14, color: Colors.grey.shade500),
                )
              else
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'platformModelsHintPrefix'.tr,
                      style: TextStyle(fontSize: 14, color: Colors.grey.shade500),
                    ),
                    TextButton(
                      onPressed: () {
                        final remoteApi = RemoteApiService.instance;
                        LoginDialog.show(
                          context,
                          authClient: remoteApi.authClient,
                          onLoginSuccess: (_) {},
                        );
                      },
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 0),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text('login'.tr, style: const TextStyle(fontSize: 14)),
                    ),
                    Text(
                      'platformModelsHintSuffix'.tr,
                      style: TextStyle(fontSize: 14, color: Colors.grey.shade500),
                    ),
                  ],
                ),
            ],
          ),
        );
      }

      // A server without billing gives a single generic group of plain models: keep the flat layout, a single
      // container without a group header, since a header would have nothing to tell apart.
      if (groups.length == 1 && groups.first.kind == PlatformModelGroupKind.platform) {
        final group = groups.first;
        return ModelGroupScrollView(
          groupSlivers: [
            SliverToBoxAdapter(
              child: ModelGroupBodyShell(
                roundTop: true,
                child: _PlatformGroupBody(group: group),
              ),
            ),
          ],
        );
      }

      // Grouped by how the models are billed: free, plan, pay as you go (a group without models is left out), then one group per benefit card (by its `cardName`).
      return ModelGroupScrollView(
        groupSlivers: [
          for (final group in groups)
            _PlatformGroupSection(
              key: ValueKey('platform-group-${group.key}'),
              group: group,
            ),
        ],
      );
    });
  }
}

/// The whole block of one group: a collapsible, pinned header + the models under it in one container.
///
/// This is a sliver: it has to live in the same scroll view as the other groups so that its header can
/// stay pinned while its models scroll by.
class _PlatformGroupSection extends StatelessWidget {
  final PlatformModelGroup group;

  const _PlatformGroupSection({super.key, required this.group});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();

    return Obx(
      () => ModelGroupSliver(
        collapsed: controller.isPlatformGroupCollapsed(group.key),
        header: _PlatformGroupHeader(group: group),
        body: _PlatformGroupBody(group: group),
      ),
    );
  }
}

/// Group header: collapse arrow + billing icon + title / billing description + enabled count + whole-group switch.
///
/// The header is the only place that names the billing of a model; the rows below carry no billing tag.
class _PlatformGroupHeader extends StatelessWidget {
  final PlatformModelGroup group;

  const _PlatformGroupHeader({required this.group});

  /// A card is titled by its name (`cardName` of its models); the other groups have a fixed title.
  String get _title {
    switch (group.kind) {
      case PlatformModelGroupKind.benefitCard:
        return group.cardName ?? 'platformGroupBenefitCard'.tr;
      case PlatformModelGroupKind.free:
        return 'platformGroupFree'.tr;
      case PlatformModelGroupKind.plan:
        return 'platformGroupPlan'.tr;
      case PlatformModelGroupKind.payAsYouGo:
        return 'platformGroupPayAsYouGo'.tr;
      case PlatformModelGroupKind.other:
        return 'platformGroupOther'.tr;
      case PlatformModelGroupKind.platform:
        return '';
    }
  }

  /// The plan group names its plan; the fixed text stays for a server that sent no plan name.
  String get _description {
    switch (group.kind) {
      case PlatformModelGroupKind.benefitCard:
        return 'platformGroupBenefitCardDesc'.tr;
      case PlatformModelGroupKind.free:
        return 'platformGroupFreeDesc'.tr;
      case PlatformModelGroupKind.plan:
        return group.planName ?? 'platformGroupPlanDesc'.tr;
      case PlatformModelGroupKind.payAsYouGo:
        return 'platformGroupPayAsYouGoDesc'.tr;
      case PlatformModelGroupKind.other:
        return 'platformGroupOtherDesc'.tr;
      case PlatformModelGroupKind.platform:
        return '';
    }
  }

  /// Plan / benefit card use the same icons as the account page.
  IconData get _icon {
    switch (group.kind) {
      case PlatformModelGroupKind.benefitCard:
        return Icons.card_membership_rounded;
      case PlatformModelGroupKind.free:
        return Icons.card_giftcard_rounded;
      case PlatformModelGroupKind.plan:
        return Icons.workspace_premium_rounded;
      case PlatformModelGroupKind.payAsYouGo:
        return Icons.account_balance_wallet_rounded;
      case PlatformModelGroupKind.other:
        return Icons.layers_rounded;
      case PlatformModelGroupKind.platform:
        return Icons.cloud_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();
    final avatarColors = appAvatarColors(group.key);

    return Obx(() {
      final live = controller.platformModelsOfGroup(group.key);

      return ModelGroupHeader(
        avatar: ModelGroupAvatarGlow(
          color: avatarColors.last,
          child: Container(
            width: kModelGroupAvatarSize,
            height: kModelGroupAvatarSize,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: avatarColors,
              ),
              borderRadius: BorderRadius.circular(kModelGroupAvatarRadius),
            ),
            child: Icon(_icon, color: Colors.white, size: 22),
          ),
        ),
        title: _title,
        // Mark a named card as a benefit card; a nameless card is already titled that way.
        titleBadge: group.kind == PlatformModelGroupKind.benefitCard && group.cardName != null
            ? _PlatformGroupTag(
                label: 'platformGroupBenefitCard'.tr,
                color: avatarColors.first,
              )
            : null,
        subtitle: _description,
        collapsed: controller.isPlatformGroupCollapsed(group.key),
        enabledCount: live.where((m) => !m.isDisabled).length,
        totalCount: live.length,
        onToggleCollapsed: () => controller.togglePlatformGroupCollapsed(group.key),
        onToggleAll: (disabled) => controller.setPlatformModelsDisabledOfGroup(group.key, disabled),
        // No ripple on click and no tint on hover: the header keeps its background color in every state.
        inkEffects: false,
      );
    });
  }
}

/// Small rounded label next to a group title (marks a group as a benefit card).
class _PlatformGroupTag extends StatelessWidget {
  final String label;
  final Color color;

  const _PlatformGroupTag({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: color),
      ),
    );
  }
}

/// Content of a group: its models as rows, grouped by task when that is worth showing.
class _PlatformGroupBody extends StatelessWidget {
  final PlatformModelGroup group;

  const _PlatformGroupBody({required this.group});

  @override
  Widget build(BuildContext context) {
    return ModelTaskSections(
      models: group.models,
      rowBuilder: (model) => _PlatformModelRow(model: model),
    );
  }
}

/// One platform model: the group it sits in already tells how it is billed, so the row carries no billing tag.
class _PlatformModelRow extends StatelessWidget {
  final ModelInfo model;

  const _PlatformModelRow({required this.model});

  @override
  Widget build(BuildContext context) {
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
      alias: model.alias,
      description: model.description,
      details: modelSpecItems(context, model),
      trailing: Obx(() {
        final controller = Get.find<ModelManagerController>();
        final idx = controller.remoteModels.indexWhere((m) => m.id == model.id);
        final disabled = idx != -1 ? controller.remoteModels[idx].isDisabled : model.isDisabled;
        return ModelGroupSwitch(
          compact: true,
          value: !disabled,
          onChanged: (_) => controller.toggleRemoteModelDisabled(model.id),
        );
      }),
    );
  }
}
