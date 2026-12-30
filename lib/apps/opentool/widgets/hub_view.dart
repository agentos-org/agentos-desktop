import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/opentool/opentool_hub_models.dart';
import '../../../shared/i18n/app_strings.dart';
import '../controllers/opentool_controller.dart';
import '../opentool_error_localization.dart';

class OpenToolHubView extends StatefulWidget {
  const OpenToolHubView({super.key});

  @override
  State<OpenToolHubView> createState() => _OpenToolHubViewState();
}

class _OpenToolHubViewState extends State<OpenToolHubView> {
  String? _categoryLocale;

  void _syncCategoryLocale() {
    final localeController = Get.find<LocaleController>();
    final locale = localeController.effectiveLocale == AppLocale.zh
        ? 'zh-CN'
        : 'en';
    if (_categoryLocale == locale) return;
    _categoryLocale = locale;
    Get.find<OpenToolController>().ensureHubCategories(locale);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncCategoryLocale();
  }

  @override
  Widget build(BuildContext context) {
    _syncCategoryLocale();
    final controller = Get.find<OpenToolController>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final cardBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.grey.shade200;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'opentoolHub'.tr,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 20),
          Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.search,
                  size: 20,
                  color: isDark ? Colors.white54 : Colors.grey.shade600,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    onChanged: controller.setHubQuery,
                    decoration: InputDecoration(
                      hintText: 'searchHub'.tr,
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      hintStyle: TextStyle(
                        fontSize: 14,
                        color: isDark ? Colors.white38 : Colors.grey.shade400,
                      ),
                    ),
                    style: TextStyle(fontSize: 14, color: titleColor),
                  ),
                ),
                const SizedBox(width: 12),
                Obx(() {
                  final categories = controller.hubCategories;
                  final selected = controller.hubCategory.value;
                  final selectedIsKnown =
                      selected.isEmpty ||
                      categories.any((category) => category.slug == selected);
                  return DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: selected,
                      hint: Text('allCategories'.tr),
                      isDense: true,
                      dropdownColor: cardBg,
                      style: TextStyle(fontSize: 13, color: titleColor),
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text('allCategories'.tr),
                        ),
                        if (!selectedIsKnown)
                          DropdownMenuItem(
                            value: selected,
                            child: Text(controller.hubCategoryLabel(selected)),
                          ),
                        ...categories.map(
                          (category) => DropdownMenuItem(
                            value: category.slug,
                            child: Text(category.name),
                          ),
                        ),
                      ],
                      onChanged: (value) =>
                          controller.setHubCategory(value ?? ''),
                    ),
                  );
                }),
                const SizedBox(width: 8),
                Tooltip(
                  message: 'refresh'.tr,
                  child: InkWell(
                    onTap: controller.refreshHub,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.refresh,
                        size: 18,
                        color: isDark ? Colors.white54 : Colors.grey.shade600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _PullProgressCard(
            controller: controller,
            isDark: isDark,
            cardBg: cardBg,
            borderColor: borderColor,
            titleColor: titleColor,
            subtitleColor: subtitleColor,
          ),
          Obx(
            () => controller.hubError.value.isEmpty
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.error_outline,
                            size: 18,
                            color: Colors.redAccent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              controller.hubError.value,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: () => controller.hubError.value = '',
                            icon: const Icon(Icons.close, size: 16),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
          Expanded(
            child: Obx(() {
              if (controller.isLoadingHub.value &&
                  controller.hubTools.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }
              if (!controller.hubEnabled) {
                return _HubEmpty(
                  icon: Icons.cloud_off_outlined,
                  message: 'hubNotConfigured'.tr,
                  isDark: isDark,
                );
              }
              if (controller.hubTools.isEmpty) {
                return _HubEmpty(
                  icon: Icons.search_off,
                  message: 'noHubToolsFound'.tr,
                  isDark: isDark,
                );
              }
              final selected = controller.selectedHubTool.value;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 2,
                    child: ListView.separated(
                      itemCount: controller.hubTools.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, index) => _HubToolCard(
                        tool: controller.hubTools[index],
                        isDark: isDark,
                      ),
                    ),
                  ),
                  if (selected != null) ...[
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 1,
                      child: SingleChildScrollView(
                        child: _HubDetailPanel(
                          tool: selected,
                          isDark: isDark,
                          cardBg: cardBg,
                          borderColor: borderColor,
                          titleColor: titleColor,
                          subtitleColor: subtitleColor,
                        ),
                      ),
                    ),
                  ],
                ],
              );
            }),
          ),
          const SizedBox(height: 12),
          Obx(
            () => Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  onPressed: controller.hubPage.value > 1
                      ? () =>
                            controller.setHubPage(controller.hubPage.value - 1)
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  '${controller.hubPage.value} / ${controller.hubPageCount}',
                  style: TextStyle(fontSize: 13, color: subtitleColor),
                ),
                IconButton(
                  onPressed: controller.hubPage.value < controller.hubPageCount
                      ? () =>
                            controller.setHubPage(controller.hubPage.value + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PullProgressCard extends StatelessWidget {
  const _PullProgressCard({
    required this.controller,
    required this.isDark,
    required this.cardBg,
    required this.borderColor,
    required this.titleColor,
    required this.subtitleColor,
  });

  final OpenToolController controller;
  final bool isDark;
  final Color cardBg;
  final Color borderColor;
  final Color titleColor;
  final Color subtitleColor;

  String _localizePullStage(String stage) {
    switch (stage.toLowerCase()) {
      case 'resolving':
        return 'pullStageResolving'.tr;
      case 'downloading':
        return 'pullStageDownloading'.tr;
      case 'verifying':
        return 'pullStageVerifying'.tr;
      case 'extracting':
        return 'pullStageExtracting'.tr;
      case 'registering':
        return 'pullStageRegistering'.tr;
      case 'ready':
        return 'pullStageReady'.tr;
      case 'cancelled':
        return 'pullStageCancelled'.tr;
      default:
        return stage;
    }
  }

  String _pullErrorMessage(OpenToolPullState state) {
    final error = state.error;
    if (error == null) return 'opentoolOperationFailed'.tr;
    if (state.stage == 'resolving' &&
        (error.code == 'ARTIFACT_STORAGE_UNAVAILABLE' ||
            RegExp(
              'internal error occurred|artifact storage is unavailable',
              caseSensitive: false,
            ).hasMatch(error.message))) {
      return 'legacyArtifactUnavailable'.tr;
    }
    return localizedOpenToolError(error);
  }

  String _pullTitle(OpenToolPullState state, String identity) {
    return switch (state.status) {
      OpenToolPullStatus.pulling => 'pullingFrom'.trParams({'name': identity}),
      OpenToolPullStatus.ready => 'pullComplete'.trParams({'name': identity}),
      OpenToolPullStatus.cancelled => 'pullCancelledTitle'.trParams({
        'name': identity,
      }),
      OpenToolPullStatus.error => 'pullFailedTitle'.trParams({
        'name': identity,
      }),
    };
  }

  String _formatBytes(int value) {
    const units = ['B', 'KiB', 'MiB', 'GiB'];
    var amount = value.toDouble();
    var unit = 0;
    while (amount >= 1024 && unit < units.length - 1) {
      amount /= 1024;
      unit++;
    }
    return '${amount.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final state = controller.pullState.value;
      if (state == null) return const SizedBox.shrink();

      final identity = '${state.toolIdentity}:${state.version}';
      final stage = _localizePullStage(state.stage);
      final percent = state.percent;
      final failed = state.status == OpenToolPullStatus.error;
      final ready = state.status == OpenToolPullStatus.ready;
      final cancelled = state.status == OpenToolPullStatus.cancelled;

      return Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: (failed ? Colors.redAccent : const Color(0xFF5856D6))
                .withValues(alpha: 0.3),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _pullTitle(state, identity),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '$percent%',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF5856D6),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (state.isPulling)
              LinearProgressIndicator(
                value: percent > 0 ? percent / 100 : null,
                backgroundColor: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.grey.shade200,
                valueColor: const AlwaysStoppedAnimation<Color>(
                  Color(0xFF5856D6),
                ),
                borderRadius: BorderRadius.circular(4),
              ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        failed ? _pullErrorMessage(state) : stage,
                        style: TextStyle(
                          fontSize: 12,
                          color: failed ? Colors.redAccent : subtitleColor,
                        ),
                      ),
                      if (state.downloadedBytes != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          state.totalBytes == null
                              ? _formatBytes(state.downloadedBytes!)
                              : '${_formatBytes(state.downloadedBytes!)} / ${_formatBytes(state.totalBytes!)}',
                          style: TextStyle(fontSize: 11, color: subtitleColor),
                        ),
                      ],
                    ],
                  ),
                ),
                if (state.isPulling)
                  TextButton(
                    onPressed: controller.cancelPull,
                    child: Text('cancelPull'.tr),
                  )
                else if (ready) ...[
                  if (state.server?.canRun == true)
                    FilledButton(
                      onPressed: controller.isRunningPulledServer.value
                          ? null
                          : controller.runPulledServer,
                      child: controller.isRunningPulledServer.value
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text('starting'.tr),
                              ],
                            )
                          : Text(
                              controller.pulledServerTool == null
                                  ? 'runNow'.tr
                                  : 'viewTool'.tr,
                            ),
                    ),
                  IconButton(
                    tooltip: 'close'.tr,
                    onPressed: controller.clearPullState,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ] else if (failed || cancelled)
                  IconButton(
                    tooltip: 'close'.tr,
                    onPressed: controller.clearPullState,
                    icon: const Icon(Icons.close, size: 18),
                  ),
              ],
            ),
          ],
        ),
      );
    });
  }
}

class _HubToolCard extends StatelessWidget {
  const _HubToolCard({required this.tool, required this.isDark});

  final OpenToolHubTool tool;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OpenToolController>();
    final cardBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.transparent;

    return Obx(() {
      final isSelected =
          controller.selectedHubTool.value?.identity == tool.identity;
      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => controller.selectHubTool(tool),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isSelected
                    ? const Color(0xFF5856D6).withValues(alpha: 0.4)
                    : borderColor,
              ),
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
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0xFF5856D6).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.extension_outlined,
                    size: 20,
                    color: Color(0xFF5856D6),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tool.title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF1D1D1F),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (tool.title != tool.identity) ...[
                        const SizedBox(height: 2),
                        Text(
                          tool.identity,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: isDark
                                ? Colors.white38
                                : Colors.grey.shade500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      if (tool.description.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          tool.description,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark
                                ? Colors.white54
                                : Colors.grey.shade600,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                if (tool.latestVersion != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF5856D6).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      tool.latestVersion!,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF5856D6),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: isDark ? Colors.white38 : Colors.grey.shade400,
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _HubDetailPanel extends StatelessWidget {
  const _HubDetailPanel({
    required this.tool,
    required this.isDark,
    required this.cardBg,
    required this.borderColor,
    required this.titleColor,
    required this.subtitleColor,
  });

  final OpenToolHubTool tool;
  final bool isDark;
  final Color cardBg;
  final Color borderColor;
  final Color titleColor;
  final Color subtitleColor;

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OpenToolController>();
    final compatibleVersions = controller.compatibleHubVersions(tool);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'hubToolDetails'.tr,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: titleColor,
                  ),
                ),
              ),
              InkWell(
                onTap: controller.clearSelectedHubTool,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.close,
                    size: 18,
                    color: isDark ? Colors.white54 : Colors.grey.shade600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SelectableText(
            tool.title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 4),
          SelectableText(
            tool.identity,
            style: TextStyle(
              fontSize: 12,
              fontFamily: 'monospace',
              color: subtitleColor,
            ),
          ),
          if (tool.description.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              tool.description,
              style: TextStyle(fontSize: 13, color: subtitleColor, height: 1.4),
            ),
          ],
          if (tool.category.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                tool.categories.map(controller.hubCategoryLabel).join(', '),
                style: TextStyle(fontSize: 11, color: subtitleColor),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text(
            'availableVersions'.tr,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 8),
          if (tool.versions.isEmpty && controller.isLoadingHubDetail.value)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (compatibleVersions.isEmpty)
            Text(
              'noCompatibleVersions'.tr,
              style: TextStyle(fontSize: 13, color: subtitleColor),
            )
          else
            ...compatibleVersions.map(
              (version) => _HubVersionRow(
                tool: tool,
                version: version,
                isDark: isDark,
                borderColor: borderColor,
                titleColor: titleColor,
                subtitleColor: subtitleColor,
                controller: controller,
              ),
            ),
        ],
      ),
    );
  }
}

class _HubVersionRow extends StatelessWidget {
  const _HubVersionRow({
    required this.tool,
    required this.version,
    required this.isDark,
    required this.borderColor,
    required this.titleColor,
    required this.subtitleColor,
    required this.controller,
  });

  final OpenToolHubTool tool;
  final OpenToolHubVersion version;
  final bool isDark;
  final Color borderColor;
  final Color titleColor;
  final Color subtitleColor;
  final OpenToolController controller;

  String get _buttonLabel {
    if (version.isYanked) return 'yanked'.tr;
    if (!version.isPullable) return 'unavailable'.tr;
    return 'pull'.tr;
  }

  String? get _statusHint {
    if (version.isDeprecated) return 'deprecatedInstallable'.tr;
    if (version.isYanked) return 'yankedUnavailable'.tr;
    if (!version.isPullable) return 'versionUnavailable'.tr;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final local = controller.isHubVersionLocal(tool, version.version);
      final pulling = controller.pullState.value?.isPulling == true;
      final canPull =
          controller.canPullFromHub && version.isPullable && !local && !pulling;
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.04)
              : Colors.grey.shade50,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    version.version,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                      color: titleColor,
                    ),
                  ),
                ),
                SizedBox(
                  height: 32,
                  child: FilledButton.icon(
                    onPressed: canPull
                        ? () => controller.pullHubTool(tool, version.version)
                        : null,
                    icon: Icon(
                      local
                          ? Icons.check_circle_outline
                          : Icons.download_outlined,
                      size: 15,
                    ),
                    label: Text(
                      local ? 'localAvailable'.tr : _buttonLabel,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                ),
              ],
            ),
            if (version.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                version.releaseNotes,
                style: TextStyle(fontSize: 11, color: subtitleColor),
              ),
            ],
            if (_statusHint case final hint?) ...[
              const SizedBox(height: 5),
              Text(
                hint,
                style: const TextStyle(fontSize: 11, color: Colors.orange),
              ),
            ],
          ],
        ),
      );
    });
  }
}

class _HubEmpty extends StatelessWidget {
  const _HubEmpty({
    required this.icon,
    required this.message,
    required this.isDark,
  });

  final IconData icon;
  final String message;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 48,
            color: isDark ? Colors.white30 : Colors.grey.shade300,
          ),
          const SizedBox(height: 16),
          Text(
            message,
            style: TextStyle(
              fontSize: 16,
              color: isDark ? Colors.white54 : Colors.grey.shade500,
            ),
          ),
        ],
      ),
    );
  }
}
