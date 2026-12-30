import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../services/mcp/mcp_instance_registry.dart';
import '../../../services/mcp/mcp_probe_result.dart';
import '../../../services/opentool/opentool_hub_mcp_models.dart';
import '../../../shared/i18n/app_strings.dart';
import '../controllers/opentool_controller.dart';

class OpenToolMcpListView extends StatefulWidget {
  const OpenToolMcpListView({super.key});

  @override
  State<OpenToolMcpListView> createState() => _OpenToolMcpListViewState();
}

class _OpenToolMcpListViewState extends State<OpenToolMcpListView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Get.find<OpenToolController>().ensureMcpsLoaded();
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
            'opentoolMcp'.tr,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 20),
          _McpSearchBar(
            controller: controller,
            isDark: isDark,
            cardBg: cardBg,
            borderColor: borderColor,
            titleColor: titleColor,
            subtitleColor: subtitleColor,
          ),
          const SizedBox(height: 12),
          Obx(
            () => controller.mcpError.value.isEmpty
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _McpErrorBanner(
                      message: controller.mcpError.value,
                      onDismiss: () => controller.mcpError.value = '',
                    ),
                  ),
          ),
          Expanded(
            child: Obx(() {
              if (controller.isLoadingMcps.value && controller.mcps.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }
              if (!controller.hubEnabled) {
                return _McpEmpty(
                  icon: Icons.cloud_off_outlined,
                  message: 'hubNotConfigured'.tr,
                  isDark: isDark,
                );
              }
              if (controller.mcps.isEmpty) {
                return _McpEmpty(
                  icon: Icons.search_off,
                  message: 'noMcpFound'.tr,
                  isDark: isDark,
                );
              }
              final selected = controller.selectedMcp.value;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 2,
                    child: ListView.separated(
                      itemCount: controller.mcps.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final item = controller.mcps[index];
                        final isSelected =
                            selected != null &&
                            selected.namespace == item.namespace &&
                            selected.name == item.name;
                        return _McpCard(
                          item: item,
                          description: item.description.localized(
                            useZhCn: useZh,
                          ),
                          revision: isSelected ? selected.configRevision : null,
                          isDark: isDark,
                          isSelected: isSelected,
                          onTap: () => controller.selectMcp(item),
                        );
                      },
                    ),
                  ),
                  if (selected != null) ...[
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 3,
                      child: _McpDetailPanel(
                        mcp: selected,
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

class _McpSearchBar extends StatelessWidget {
  const _McpSearchBar({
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

  @override
  Widget build(BuildContext context) {
    return Container(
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
              onChanged: controller.setMcpQuery,
              decoration: InputDecoration(
                hintText: 'searchMcp'.tr,
                border: InputBorder.none,
                isDense: true,
                hintStyle: TextStyle(color: subtitleColor, fontSize: 14),
              ),
              style: TextStyle(fontSize: 14, color: titleColor),
            ),
          ),
          Obx(
            () => controller.isLoadingMcps.value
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
                    onPressed: controller.refreshMcps,
                    icon: const Icon(Icons.refresh, size: 20),
                  ),
          ),
        ],
      ),
    );
  }
}

class _McpErrorBanner extends StatelessWidget {
  const _McpErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.red.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            const Icon(Icons.error_outline, size: 18, color: Colors.redAccent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(message, style: const TextStyle(fontSize: 13)),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 16),
            ),
          ],
        ),
      ),
    );
  }
}

class _McpEmpty extends StatelessWidget {
  const _McpEmpty({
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
            color: isDark ? Colors.white24 : Colors.grey.shade300,
          ),
          const SizedBox(height: 12),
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

class _McpCard extends StatelessWidget {
  const _McpCard({
    required this.item,
    required this.description,
    required this.revision,
    required this.isDark,
    required this.isSelected,
    required this.onTap,
  });

  final OpenToolHubMcpSummary item;
  final String description;
  final int? revision;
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
                    item.title.isNotEmpty ? item.title : item.identity,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : const Color(0xFF1D1D1F),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.identity,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade500),
                  ),
                  if (item.author.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      item.author,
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
            if (revision != null && revision! > 0) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF5856D6).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'r$revision',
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

class _McpDetailPanel extends StatelessWidget {
  const _McpDetailPanel({
    required this.mcp,
    required this.useZh,
    required this.isDark,
    required this.cardBg,
    required this.borderColor,
    required this.titleColor,
    required this.subtitleColor,
  });

  final OpenToolHubMcp mcp;
  final bool useZh;
  final bool isDark;
  final Color cardBg;
  final Color borderColor;
  final Color titleColor;
  final Color subtitleColor;

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OpenToolController>();
    final description = mcp.description.localized(useZhCn: useZh);
    final http = mcp.httpRemote;
    final stdio = mcp.stdioPackage;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Obx(() {
        final isLoading = controller.isLoadingMcpDetail.value;
        final detail = controller.selectedMcp.value ?? mcp;

        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'mcpDetails'.tr,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: titleColor,
                      ),
                    ),
                  ),
                  Tooltip(
                    message: 'close'.tr,
                    child: IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: controller.clearSelectedMcp,
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ),
                ],
              ),
              if (isLoading) const LinearProgressIndicator(minHeight: 2),
              const SizedBox(height: 12),
              Text(
                detail.title.isNotEmpty ? detail.title : detail.identity,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                detail.identity,
                style: TextStyle(fontSize: 13, color: subtitleColor),
              ),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  description,
                  style: TextStyle(fontSize: 14, color: titleColor),
                ),
              ],
              if (detail.configRevision > 0) ...[
                const SizedBox(height: 12),
                Text(
                  'mcpConfigRevision'.trParams({
                    'revision': '${detail.configRevision}',
                  }),
                  style: TextStyle(fontSize: 13, color: subtitleColor),
                ),
              ],
              if (detail.sourceUrl.isNotEmpty) ...[
                const SizedBox(height: 8),
                InkWell(
                  onTap: () => launchUrl(Uri.parse(detail.sourceUrl)),
                  child: Text(
                    detail.sourceUrl,
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF5856D6),
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              _McpRegisterSection(
                detail: detail,
                isDark: isDark,
                titleColor: titleColor,
                subtitleColor: subtitleColor,
                borderColor: borderColor,
              ),
              _McpLocalInstancesSection(
                hubRef: detail.identity,
                hubDetail: detail,
                isDark: isDark,
                subtitleColor: subtitleColor,
                borderColor: borderColor,
              ),
              if (http != null) ...[
                const SizedBox(height: 16),
                _ConnectionSection(
                  title: 'mcpConnectionHttp'.tr,
                  lines: [
                    'URL: ${http.url}',
                    '${'mcpAuthLabel'.tr}: ${http.auth}',
                  ],
                  isDark: isDark,
                  subtitleColor: subtitleColor,
                ),
                if (detail.cursorConfigFor(kind: 'http') != null)
                  _ConfigSnippet(
                    title: 'mcpCursorConfigHttp'.tr,
                    body: detail.cursorConfigFor(kind: 'http')!,
                    copyLabel: 'mcpCopyCursorConfig'.tr,
                    onCopy: () => controller.copyMcpCursorConfig('http'),
                    isDark: isDark,
                    borderColor: borderColor,
                  )
                else
                  _PendingConfigNotice(isDark: isDark),
                if (detail.codexConfigFor(kind: 'http') != null)
                  _ConfigSnippet(
                    title: 'mcpCodexConfigHttp'.tr,
                    body: detail.codexConfigFor(kind: 'http')!,
                    copyLabel: 'mcpCopyCodexConfig'.tr,
                    onCopy: () => controller.copyMcpCodexConfig('http'),
                    isDark: isDark,
                    borderColor: borderColor,
                  ),
              ],
              if (stdio != null) ...[
                const SizedBox(height: 16),
                _ConnectionSection(
                  title: 'mcpConnectionStdio'.tr,
                  lines: [
                    'npm: ${stdio.identifier}@${stdio.version}',
                    if (stdio.nodeVersion.isNotEmpty)
                      'Node: ${stdio.nodeVersion}',
                    if (stdio.args.isNotEmpty)
                      '${'mcpArgsLabel'.tr}: ${stdio.args.join(' ')}',
                    if (stdio.environmentVariables.isNotEmpty)
                      '${'mcpEnvVarsLabel'.tr}: ${stdio.environmentVariables.join(', ')}',
                  ],
                  isDark: isDark,
                  subtitleColor: subtitleColor,
                ),
                if (detail.cursorConfigFor(kind: 'stdio') != null)
                  _ConfigSnippet(
                    title: 'mcpCursorConfigStdio'.tr,
                    body: detail.cursorConfigFor(kind: 'stdio')!,
                    copyLabel: 'mcpCopyCursorConfig'.tr,
                    onCopy: () => controller.copyMcpCursorConfig('stdio'),
                    isDark: isDark,
                    borderColor: borderColor,
                  )
                else
                  _PendingConfigNotice(isDark: isDark),
                if (detail.codexConfigFor(kind: 'stdio') != null)
                  _ConfigSnippet(
                    title: 'mcpCodexConfigStdio'.tr,
                    body: detail.codexConfigFor(kind: 'stdio')!,
                    copyLabel: 'mcpCopyCodexConfig'.tr,
                    onCopy: () => controller.copyMcpCodexConfig('stdio'),
                    isDark: isDark,
                    borderColor: borderColor,
                  ),
              ],
            ],
          ),
        );
      }),
    );
  }
}

class _ConnectionSection extends StatelessWidget {
  const _ConnectionSection({
    required this.title,
    required this.lines,
    required this.isDark,
    required this.subtitleColor,
  });

  final String title;
  final List<String> lines;
  final bool isDark;
  final Color subtitleColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white : const Color(0xFF1D1D1F),
          ),
        ),
        const SizedBox(height: 6),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              line,
              style: TextStyle(fontSize: 13, color: subtitleColor),
            ),
          ),
      ],
    );
  }
}

class _PendingConfigNotice extends StatelessWidget {
  const _PendingConfigNotice({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        'mcpConfigPendingVerification'.tr,
        style: TextStyle(
          fontSize: 12,
          fontStyle: FontStyle.italic,
          color: isDark ? Colors.white54 : Colors.grey.shade600,
        ),
      ),
    );
  }
}

class _McpRegisterSection extends StatelessWidget {
  const _McpRegisterSection({
    required this.detail,
    required this.isDark,
    required this.titleColor,
    required this.subtitleColor,
    required this.borderColor,
  });

  final OpenToolHubMcp detail;
  final bool isDark;
  final Color titleColor;
  final Color subtitleColor;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OpenToolController>();

    return Obx(() {
      final kind = controller.mcpRegisterKind.value;
      final required = McpInstanceRegistry.requiredSecretNames(detail, kind);
      final registering = controller.isRegisteringMcp.value;
      final stale = controller.isSelectedMcpRegisterStale();

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'mcpAddToLocal'.tr,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 8),
          if (detail.hasHttp && detail.hasStdio) ...[
            SegmentedButton<String>(
              segments: [
                ButtonSegment(
                  value: 'http',
                  label: Text('mcpRegisterKindHttp'.tr),
                ),
                ButtonSegment(
                  value: 'stdio',
                  label: Text('mcpRegisterKindStdio'.tr),
                ),
              ],
              selected: {kind},
              onSelectionChanged: (value) {
                if (value.isNotEmpty) {
                  controller.setMcpRegisterKind(value.first);
                }
              },
            ),
            const SizedBox(height: 10),
          ] else if (detail.hasHttp || detail.hasStdio)
            Text(
              detail.hasHttp
                  ? 'mcpRegisterKindHttp'.tr
                  : 'mcpRegisterKindStdio'.tr,
              style: TextStyle(fontSize: 13, color: subtitleColor),
            ),
          if (stale) ...[
            const SizedBox(height: 8),
            Text(
              'mcpRevisionStale'.tr,
              style: TextStyle(fontSize: 12, color: Colors.orange.shade700),
            ),
          ],
          for (final name in required) ...[
            const SizedBox(height: 8),
            TextField(
              obscureText: true,
              onChanged: (value) => controller.setMcpSecretDraft(name, value),
              decoration: InputDecoration(
                labelText: name,
                hintText: 'mcpSecretHint'.tr,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: borderColor),
                ),
                isDense: true,
              ),
            ),
          ],
          if (controller.mcpRegisterError.value.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              controller.mcpRegisterError.value,
              style: const TextStyle(fontSize: 12, color: Colors.redAccent),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: registering
                ? null
                : () => controller.registerSelectedMcpToLocal(),
            icon: registering
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.add_link, size: 18),
            label: Text('mcpAddToLocal'.tr),
          ),
        ],
      );
    });
  }
}

class _McpLocalInstancesSection extends StatelessWidget {
  const _McpLocalInstancesSection({
    required this.hubRef,
    required this.hubDetail,
    required this.isDark,
    required this.subtitleColor,
    required this.borderColor,
  });

  final String hubRef;
  final OpenToolHubMcp hubDetail;
  final bool isDark;
  final Color subtitleColor;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OpenToolController>();

    return Obx(() {
      final instances = controller.mcpInstancesForHub(hubRef);
      if (instances.isEmpty) return const SizedBox.shrink();

      return Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'mcpLocalInstances'.tr,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : const Color(0xFF1D1D1F),
              ),
            ),
            const SizedBox(height: 8),
            for (final instance in instances)
              _McpLocalInstanceRow(
                instance: instance,
                hubDetail: hubDetail,
                controller: controller,
                isDark: isDark,
                subtitleColor: subtitleColor,
                borderColor: borderColor,
              ),
          ],
        ),
      );
    });
  }
}

class _McpLocalInstanceRow extends StatelessWidget {
  const _McpLocalInstanceRow({
    required this.instance,
    required this.hubDetail,
    required this.controller,
    required this.isDark,
    required this.subtitleColor,
    required this.borderColor,
  });

  final McpHubInstance instance;
  final OpenToolHubMcp hubDetail;
  final OpenToolController controller;
  final bool isDark;
  final Color subtitleColor;
  final Color borderColor;

  String _probeStatusLabel(McpProbeUiState state) {
    return switch (state.status) {
      McpProbeStatus.probing => 'mcpProbeRunning'.tr,
      McpProbeStatus.connected => 'mcpProbeToolsFound'.trParams({
        'count': '${state.toolNames.length}',
      }),
      McpProbeStatus.needsCredentials => 'mcpProbeNeedsCredentials'.tr,
      McpProbeStatus.failed =>
        state.message?.isNotEmpty == true
            ? state.message!
            : 'mcpProbeFailed'.tr,
      McpProbeStatus.idle => '',
    };
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final probingId = controller.mcpProbingInstanceId.value;
      final exportingId = controller.mcpExportingInstanceId.value;
      final probeState = controller.mcpProbeStateFor(instance.id);
      final isProbing = probingId == instance.id && probeState.isProbing;
      final isExporting = exportingId == instance.id;
      final busyElsewhere =
          (probingId.isNotEmpty && !isProbing) ||
          (exportingId.isNotEmpty && !isExporting);
      final statusLabel = _probeStatusLabel(probeState);
      final exportLabel = controller.mcpLiteAgentExportActionLabelKey.tr;

      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              TextSpan(
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white : const Color(0xFF1D1D1F),
                ),
                children: [
                  TextSpan(
                    text: instance.connectionKind.toUpperCase(),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(
                    text:
                        ' · r${instance.configRevision}'
                        '${controller.isMcpInstanceRevisionStale(instance, hubDetail: hubDetail) ? ' · ${'mcpRevisionStale'.tr}' : ''}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.normal,
                      color: subtitleColor,
                    ),
                  ),
                ],
              ),
            ),
            if (statusLabel.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                statusLabel,
                style: TextStyle(
                  fontSize: 12,
                  color: probeState.status == McpProbeStatus.connected
                      ? const Color(0xFF34C759)
                      : probeState.status == McpProbeStatus.needsCredentials
                      ? const Color(0xFFFF9500)
                      : subtitleColor,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonal(
                  onPressed: busyElsewhere || isProbing || isExporting
                      ? null
                      : () => controller.probeMcpInstance(instance.id),
                  child: isProbing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text('mcpProbeTest'.tr),
                ),
                FilledButton(
                  onPressed: busyElsewhere || isProbing || isExporting
                      ? null
                      : () => controller.exportMcpInstanceToLiteAgent(
                          context,
                          instance.id,
                        ),
                  child: isExporting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(exportLabel),
                ),
                IconButton(
                  tooltip: 'mcpRemoveInstance'.tr,
                  onPressed: isProbing || isExporting
                      ? null
                      : () => controller.removeMcpLocalInstance(instance.id),
                  icon: const Icon(Icons.delete_outline, size: 20),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ],
        ),
      );
    });
  }
}

class _ConfigSnippet extends StatelessWidget {
  const _ConfigSnippet({
    required this.title,
    required this.body,
    required this.copyLabel,
    required this.onCopy,
    required this.isDark,
    required this.borderColor,
  });

  final String title;
  final String body;
  final String copyLabel;
  final VoidCallback onCopy;
  final bool isDark;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : const Color(0xFF1D1D1F),
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isDark ? Colors.black26 : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: borderColor),
            ),
            child: SelectableText(
              body,
              style: TextStyle(
                fontSize: 12,
                fontFamily: 'monospace',
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: onCopy,
            icon: const Icon(Icons.copy, size: 16),
            label: Text(copyLabel),
          ),
        ],
      ),
    );
  }
}
