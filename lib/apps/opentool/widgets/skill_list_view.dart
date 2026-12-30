import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:get/get.dart';

import '../../../services/opentool/opentool_hub_skill_install_store.dart';
import '../../../services/opentool/opentool_hub_skill_models.dart';
import '../../../shared/i18n/app_strings.dart';
import '../controllers/opentool_controller.dart';

class OpenToolSkillListView extends StatefulWidget {
  const OpenToolSkillListView({super.key});

  @override
  State<OpenToolSkillListView> createState() => _OpenToolSkillListViewState();
}

class _OpenToolSkillListViewState extends State<OpenToolSkillListView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Get.find<OpenToolController>().ensureSkillsLoaded();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OpenToolController>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final cardBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.grey.shade200;
    final useZh = Get.find<LocaleController>().effectiveLocale == AppLocale.zh;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'opentoolSkills'.tr,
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
                    onChanged: controller.setSkillQuery,
                    decoration: InputDecoration(
                      hintText: 'searchSkills'.tr,
                      border: InputBorder.none,
                      isDense: true,
                      hintStyle: TextStyle(color: subtitleColor, fontSize: 14),
                    ),
                    style: TextStyle(fontSize: 14, color: titleColor),
                  ),
                ),
                Obx(
                  () => controller.isLoadingSkills.value
                      ? const Padding(
                          padding: EdgeInsets.all(8),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: controller.refreshSkills,
                          icon: const Icon(Icons.refresh, size: 20),
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Obx(
            () => controller.skillError.value.isEmpty
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Material(
                      color: Colors.red.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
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
                                controller.skillError.value,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              onPressed: () => controller.skillError.value = '',
                              icon: const Icon(Icons.close, size: 16),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
          Expanded(
            child: Obx(() {
              if (controller.isLoadingSkills.value &&
                  controller.skills.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }
              if (!controller.hubEnabled) {
                return _SkillEmpty(
                  icon: Icons.cloud_off_outlined,
                  message: 'hubNotConfigured'.tr,
                  isDark: isDark,
                );
              }
              if (controller.skills.isEmpty) {
                return _SkillEmpty(
                  icon: Icons.search_off,
                  message: 'noSkillsFound'.tr,
                  isDark: isDark,
                );
              }
              final selected = controller.selectedSkill.value;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 2,
                    child: ListView.separated(
                      itemCount: controller.skills.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final skill = controller.skills[index];
                        final isSelected =
                            selected != null &&
                            selected.namespace == skill.namespace &&
                            selected.name == skill.name;
                        final versionLabel =
                            isSelected && selected.versions.isNotEmpty
                            ? (controller.selectedSkillVersion.value.isNotEmpty
                                  ? controller.selectedSkillVersion.value
                                  : selected.versions.first.version)
                            : null;
                        return _SkillCard(
                          skill: skill,
                          description: skill.description.localized(
                            useZhCn: useZh,
                          ),
                          version: versionLabel,
                          isDark: isDark,
                          isSelected: isSelected,
                          onTap: () => controller.selectSkill(skill),
                        );
                      },
                    ),
                  ),
                  if (selected != null) ...[
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 3,
                      child: _SkillDetailPanel(
                        skill: selected,
                        useZh: useZh,
                        isDark: isDark,
                        cardBg: cardBg,
                        borderColor: borderColor,
                        titleColor: titleColor,
                        subtitleColor: subtitleColor,
                      ),
                    ),
                  ],
                ],
              );
            }),
          ),
        ],
      ),
    );
  }
}

class _SkillCard extends StatelessWidget {
  const _SkillCard({
    required this.skill,
    required this.description,
    required this.version,
    required this.isDark,
    required this.isSelected,
    required this.onTap,
  });

  final OpenToolHubSkillSummary skill;
  final String description;
  final String? version;
  final bool isDark;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFF5856D6).withValues(alpha: 0.12)
              : (isDark ? const Color(0xFF2C2C2E) : Colors.white),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? const Color(0xFF5856D6).withValues(alpha: 0.35)
                : (isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.grey.shade200),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    skill.title.isNotEmpty ? skill.title : skill.identity,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : const Color(0xFF1D1D1F),
                    ),
                  ),
                  if (skill.author.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      skill.author,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade500,
                      ),
                    ),
                  ],
                  if (description.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      description,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white70 : Colors.grey.shade700,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (version != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF5856D6).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  version!,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF5856D6),
                  ),
                ),
              ),
            ],
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right,
              size: 18,
              color: isDark ? Colors.white38 : Colors.grey.shade400,
            ),
          ],
        ),
      ),
    );
  }
}

class _SkillDetailPanel extends StatelessWidget {
  const _SkillDetailPanel({
    required this.skill,
    required this.useZh,
    required this.isDark,
    required this.cardBg,
    required this.borderColor,
    required this.titleColor,
    required this.subtitleColor,
  });

  final OpenToolHubSkill skill;
  final bool useZh;
  final bool isDark;
  final Color cardBg;
  final Color borderColor;
  final Color titleColor;
  final Color subtitleColor;

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OpenToolController>();
    final description = skill.description.localized(useZhCn: useZh);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Obx(() {
        final isLoading = controller.isLoadingSkillDetail.value;
        final selectedVersion = controller.selectedSkillVersion.value;
        final release = controller.activeSkillRelease;
        final isDownloading = controller.isDownloadingSkillZip.value;
        final isInstalling = controller.isInstallingSkill.value;
        final installTarget = controller.skillInstallTargetKey.value;
        final recordKey =
            skill.versions.isNotEmpty && selectedVersion.isNotEmpty
            ? OpenToolHubSkillInstallStore.recordKey(
                skill.namespace,
                skill.name,
                selectedVersion,
              )
            : '';
        final installingThis =
            isInstalling &&
            installTarget.isNotEmpty &&
            installTarget == recordKey;
        final installed =
            release != null &&
            controller.isHubSkillInstalled(
              namespace: skill.namespace,
              name: skill.name,
              version: release.version,
              sha256: release.sha256,
            );

        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'skillDetails'.tr,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: titleColor,
                      ),
                    ),
                  ),
                  Tooltip(
                    message: 'close'.tr,
                    child: InkWell(
                      onTap: controller.clearSelectedSkill,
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
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                skill.title.isNotEmpty ? skill.title : skill.identity,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(description, style: TextStyle(color: subtitleColor)),
              ],
              if (skill.versions.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'availableVersions'.tr,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 8),
                if (skill.versions.length == 1)
                  Text(
                    skill.versions.first.version,
                    style: TextStyle(fontSize: 13, color: subtitleColor),
                  )
                else
                  DropdownButtonFormField<String>(
                    value: selectedVersion.isNotEmpty ? selectedVersion : null,
                    decoration: InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    items: skill.versions
                        .map(
                          (item) => DropdownMenuItem(
                            value: item.version,
                            child: Text(item.version),
                          ),
                        )
                        .toList(),
                    onChanged: isLoading
                        ? null
                        : (value) {
                            if (value != null) {
                              controller.setSelectedSkillVersion(value);
                            }
                          },
                  ),
              ],
              if (release != null) ...[
                if (release.compatibility.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    release.compatibility,
                    style: TextStyle(fontSize: 12, color: subtitleColor),
                  ),
                ],
                if (release.sha256.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    'sha256: ${release.sha256}',
                    style: TextStyle(fontSize: 12, color: subtitleColor),
                  ),
                ],
                if (release.hasScripts) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 16,
                        color: Colors.orange.shade700,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'skillHasScripts'.tr,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.orange.shade800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (installed) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.check_circle,
                        size: 16,
                        color: Colors.green.shade600,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'skillInstalled'.tr,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.green.shade700,
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (release.hasInstallArgv)
                      FilledButton.icon(
                        onPressed: isLoading || isDownloading || isInstalling
                            ? null
                            : controller.installActiveSkill,
                        icon: installingThis
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.install_desktop_outlined,
                                size: 18,
                              ),
                        label: Text(
                          installed ? 'skillReinstall'.tr : 'skillInstall'.tr,
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF5856D6),
                          foregroundColor: Colors.white,
                        ),
                      ),
                    if (release.downloadUrl.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: isLoading || isDownloading || isInstalling
                            ? null
                            : controller.downloadActiveSkillZip,
                        icon: isDownloading
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.download_outlined, size: 18),
                        label: Text('skillDownloadZip'.tr),
                      ),
                    if (release.installCommand.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: isLoading || isInstalling
                            ? null
                            : controller.copySkillInstallCommand,
                        icon: const Icon(Icons.content_copy, size: 18),
                        label: Text('skillCopyInstallCommand'.tr),
                      ),
                  ],
                ),
                if (release.installCommand.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.black.withValues(alpha: 0.2)
                          : Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: borderColor),
                    ),
                    child: SelectableText(
                      release.installCommand,
                      style: TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                        color: titleColor,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                if (isLoading)
                  const Center(child: CircularProgressIndicator())
                else if (release.markdown.isNotEmpty)
                  MarkdownBody(
                    data: release.markdown,
                    shrinkWrap: true,
                    styleSheet: MarkdownStyleSheet(
                      p: TextStyle(fontSize: 14, color: titleColor),
                      h1: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: titleColor,
                      ),
                      h2: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: titleColor,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        );
      }),
    );
  }
}

class _SkillEmpty extends StatelessWidget {
  const _SkillEmpty({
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
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 48,
            color: isDark ? Colors.white24 : Colors.grey.shade300,
          ),
          const SizedBox(height: 16),
          Text(
            message,
            style: TextStyle(
              fontSize: 14,
              color: isDark ? Colors.white54 : Colors.grey.shade600,
            ),
          ),
        ],
      ),
    );
  }
}
