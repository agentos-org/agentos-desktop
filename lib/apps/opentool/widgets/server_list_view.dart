import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import '../../../services/system/notification_service.dart';
import '../controllers/opentool_controller.dart';
import '../opentool_error_localization.dart';

class ServerListView extends StatelessWidget {
  const ServerListView({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OpenToolController>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Obx(
          () => controller.isServerEditMode.value
              ? _buildEditToolbar(context, controller, isDark)
              : _buildToolbar(context, controller, isDark),
        ),
        const SizedBox(height: 10),
        _buildSourceFilters(controller, isDark),
        const SizedBox(height: 12),
        Expanded(
          child: Obx(() {
            if (controller.isLoadingServers.value &&
                controller.hostServers.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }
            if (controller.hostServers.isEmpty) {
              return _buildEmptyState(isDark);
            }
            return _buildServerList(context, controller, isDark);
          }),
        ),
      ],
    );
  }

  Widget _buildSourceFilters(OpenToolController controller, bool isDark) {
    const filters = ['all', 'builtin', 'hub', 'import', 'build'];
    return Obx(
      () => Wrap(
        spacing: 6,
        runSpacing: 6,
        children: filters.map((filter) {
          final selected = controller.serverSourceFilter.value == filter;
          final label = switch (filter) {
            'builtin' => 'sourceBuiltin'.tr,
            'hub' => 'sourceHub'.tr,
            'import' => 'sourceImport'.tr,
            'build' => 'sourceBuild'.tr,
            _ => 'all'.tr,
          };
          return ChoiceChip(
            label: Text(label),
            selected: selected,
            onSelected: (_) => controller.setServerSourceFilter(filter),
            visualDensity: VisualDensity.compact,
            selectedColor: const Color(0xFF5856D6).withValues(alpha: 0.15),
            labelStyle: TextStyle(
              fontSize: 11,
              color: selected
                  ? const Color(0xFF5856D6)
                  : isDark
                  ? Colors.white60
                  : Colors.grey.shade600,
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildToolbar(
    BuildContext context,
    OpenToolController controller,
    bool isDark,
  ) {
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.1)
        : Colors.grey.shade200;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF5F5F7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Icon(
            Icons.dns_outlined,
            size: 18,
            color: isDark ? Colors.white70 : Colors.grey.shade600,
          ),
          const SizedBox(width: 8),
          Obx(
            () => Text(
              'Servers (${controller.hostServers.length})',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : const Color(0xFF1D1D1F),
              ),
            ),
          ),
          const Spacer(),
          Tooltip(
            message: 'importServerOts'.tr,
            child: InkWell(
              onTap: () => _handleImport(context, controller),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.upload_file_outlined,
                  size: 18,
                  color: isDark ? Colors.white54 : Colors.grey.shade600,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: 'edit'.tr,
            child: InkWell(
              onTap: controller.enterServerEditMode,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.edit_outlined,
                  size: 18,
                  color: isDark ? Colors.white54 : Colors.grey.shade600,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: 'refresh'.tr,
            child: InkWell(
              onTap: controller.refreshServers,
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
    );
  }

  Widget _buildEditToolbar(
    BuildContext context,
    OpenToolController controller,
    bool isDark,
  ) {
    const accentColor = Color(0xFF5856D6);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF5F5F7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accentColor.withValues(alpha: 0.3)),
      ),
      child: Obx(() {
        final allSelected = controller.allServersSelected;
        final selectedCount = controller.selectedServerIds.length;
        final hasSelection = selectedCount > 0;

        return Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: Checkbox(
                value: allSelected,
                tristate: true,
                onChanged: (_) {
                  if (allSelected) {
                    controller.deselectAllServers();
                  } else {
                    controller.selectAllServers();
                  }
                },
                activeColor: accentColor,
                side: BorderSide(
                  color: isDark ? Colors.white38 : Colors.grey.shade400,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              hasSelection
                  ? 'selectedItems'.trParams({'count': '$selectedCount'})
                  : 'selectItems'.tr,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white70 : const Color(0xFF1D1D1F),
              ),
            ),
            const Spacer(),
            if (controller.isBatchOperating.value)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else ...[
              _BatchActionButton(
                icon: Icons.play_arrow_rounded,
                label: 'run'.tr,
                color: const Color(0xFF34C759),
                isDark: isDark,
                enabled: controller.canBatchRunServers,
                onTap: controller.canBatchRunServers
                    ? controller.batchRunServers
                    : null,
              ),
              const SizedBox(width: 6),
              _BatchActionButton(
                icon: Icons.delete_outline,
                label: 'delete'.tr,
                color: const Color(0xFFFF3B30),
                isDark: isDark,
                enabled: hasSelection,
                onTap: hasSelection
                    ? () => _confirmBatchDeleteServers(context, controller)
                    : null,
              ),
            ],
            const SizedBox(width: 12),
            Tooltip(
              message: 'done'.tr,
              child: InkWell(
                onTap: controller.exitServerEditMode,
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
        );
      }),
    );
  }

  Future<void> _confirmBatchDeleteServers(
    BuildContext context,
    OpenToolController controller,
  ) async {
    final selectedIds = controller.selectedServerIds.toList();
    final protectedCount = selectedIds.where((id) {
      final server = controller.servers.firstWhereOrNull(
        (item) => item.id == id,
      );
      return server == null || server.isProtected || !server.canRemove;
    }).length;
    final deletableCount = selectedIds.length - protectedCount;

    if (deletableCount == 0) {
      NotificationService.instance.warning(
        'cannotDelete'.tr,
        'systemServerCannotDelete'.tr,
      );
      return;
    }

    final hint = protectedCount > 0
        ? 'batchDeleteServersHintWithBuiltin'.trParams({
            'total': '${selectedIds.length}',
            'builtin': '$protectedCount',
            'deletable': '$deletableCount',
          })
        : 'batchDeleteServersHint'.trParams({'count': '$deletableCount'});

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('batchDeleteServersTitle'.tr),
        content: Text(hint),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('cancel'.tr),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFFF3B30),
            ),
            child: Text('delete'.tr),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      final skippedCount = await controller.batchDeleteServers();
      if (skippedCount > 0) {
        NotificationService.instance.warning(
          'partiallySkipped'.tr,
          'skippedBuiltinServers'.trParams({'count': '$skippedCount'}),
        );
      }
    }
  }

  Future<void> _handleImport(
    BuildContext context,
    OpenToolController controller,
  ) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['ots'],
      dialogTitle: 'selectOtsFile'.tr,
    );
    if (result == null || result.files.isEmpty) return;
    final filePath = result.files.single.path;
    if (filePath == null) return;

    final importResult = await controller.importServer(filePath);
    if (importResult.success) {
      NotificationService.instance.success(
        'importSuccess'.tr,
        'serverImportSuccess'.tr,
      );
    } else {
      NotificationService.instance.error(
        'importFailed'.tr,
        localizedOpenToolError(
          importResult.error,
          fallbackKey: 'serverImportFailed',
        ),
      );
    }
  }

  Widget _buildEmptyState(bool isDark) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.inventory_2_outlined,
            size: 48,
            color: isDark ? Colors.white30 : Colors.grey.shade300,
          ),
          const SizedBox(height: 16),
          Text(
            'noServerImages'.tr,
            style: TextStyle(
              fontSize: 16,
              color: isDark ? Colors.white54 : Colors.grey.shade500,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'importOrBuildHint'.tr,
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white30 : Colors.grey.shade400,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildServerList(
    BuildContext context,
    OpenToolController controller,
    bool isDark,
  ) {
    return Obx(() {
      final servers = controller.filteredServers;
      if (servers.isEmpty) return _buildEmptyState(isDark);
      return ListView.separated(
        itemCount: servers.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final server = servers[index];
          return _ServerCard(
            key: ValueKey(server.id),
            server: server,
            isDark: isDark,
          );
        },
      );
    });
  }
}

class _ServerCard extends StatefulWidget {
  final OpenToolServerDto server;
  final bool isDark;

  const _ServerCard({super.key, required this.server, required this.isDark});

  @override
  State<_ServerCard> createState() => _ServerCardState();
}

class _ServerCardState extends State<_ServerCard> {
  bool _actionLoading = false;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OpenToolController>();
    final isBuiltin = widget.server.isBuiltin;
    final cardBg = widget.isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final borderColor = widget.isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.transparent;

    return Obx(() {
      final isEditMode = controller.isServerEditMode.value;
      final isSelected = controller.selectedServerIds.contains(
        widget.server.id,
      );
      final runningTool = controller.getRunningToolForServer(widget.server.id);
      final selectedBorder = isEditMode && isSelected
          ? const Color(0xFF5856D6).withValues(alpha: 0.4)
          : borderColor;

      return Container(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selectedBorder),
          boxShadow: [
            BoxShadow(
              color: widget.isDark
                  ? Colors.black.withValues(alpha: 0.3)
                  : Colors.black.withValues(alpha: 0.04),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          children: [
            InkWell(
              onTap: isEditMode
                  ? () => controller.toggleServerSelection(widget.server.id)
                  : () => setState(() => _expanded = !_expanded),
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    if (isEditMode) ...[
                      SizedBox(
                        width: 20,
                        height: 20,
                        child: Checkbox(
                          value: isSelected,
                          onChanged: (_) => controller.toggleServerSelection(
                            widget.server.id,
                          ),
                          activeColor: const Color(0xFF5856D6),
                          side: BorderSide(
                            color: widget.isDark
                                ? Colors.white38
                                : Colors.grey.shade400,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFF5856D6).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.inventory_2,
                        size: 18,
                        color: Color(0xFF5856D6),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${widget.server.namespace}/${widget.server.name}',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: widget.isDark
                                  ? Colors.white
                                  : const Color(0xFF1D1D1F),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              _TagChip(
                                label: widget.server.version,
                                isDark: widget.isDark,
                              ),
                              _SourceBadge(
                                source: widget.server.source?.kind ?? 'import',
                                isDark: widget.isDark,
                              ),
                              if (isBuiltin) ...[
                                _BuiltinBadge(isDark: widget.isDark),
                              ],
                              _StateBadge(
                                state: widget.server.state ?? 'available',
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (!isEditMode) ...[
                      if (_actionLoading)
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Tooltip(
                              message: runningTool != null
                                  ? 'viewRunningTool'.tr
                                  : widget.server.canRunNow
                                  ? 'run'.tr
                                  : 'serverRunUnavailable'.tr,
                              child: InkWell(
                                onTap: runningTool != null
                                    ? () => controller.viewRunningToolForServer(
                                        widget.server.id,
                                      )
                                    : widget.server.canRunNow
                                    ? () => _handleRun(context, controller)
                                    : null,
                                borderRadius: BorderRadius.circular(6),
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(
                                    runningTool != null
                                        ? Icons.visibility_outlined
                                        : Icons.play_circle_outlined,
                                    size: 22,
                                    color: runningTool != null
                                        ? const Color(0xFF6750A4)
                                        : widget.server.canRunNow
                                        ? const Color(0xFF34C759)
                                        : (widget.isDark
                                              ? Colors.white24
                                              : Colors.grey.shade300),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Tooltip(
                              message: 'delete'.tr,
                              child: InkWell(
                                onTap: () =>
                                    widget.server.isProtected ||
                                        !widget.server.canRemove
                                    ? _showRemoveHint(context)
                                    : _confirmDelete(context, controller),
                                borderRadius: BorderRadius.circular(6),
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(
                                    Icons.delete_outline,
                                    size: 20,
                                    color:
                                        widget.server.isProtected ||
                                            !widget.server.canRemove
                                        ? (widget.isDark
                                              ? Colors.white24
                                              : Colors.grey.shade300)
                                        : const Color(0xFFFF3B30),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(width: 8),
                      Icon(
                        _expanded
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        size: 18,
                        color: widget.isDark ? Colors.white38 : Colors.grey,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_expanded && !isEditMode) ...[
              Divider(
                height: 1,
                color: widget.isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.grey.shade200,
              ),
              _ServerDetailSection(
                server: widget.server,
                isDark: widget.isDark,
              ),
            ],
          ],
        ),
      );
    });
  }

  Future<void> _handleRun(
    BuildContext context,
    OpenToolController controller,
  ) async {
    setState(() => _actionLoading = true);
    final ok = await controller.runServer(widget.server.id);
    if (mounted) setState(() => _actionLoading = false);
    if (ok) {
      controller.selectedTabIndex.value = OpenToolTabIndex.tools;
    }
  }

  void _showRemoveHint(BuildContext context) {
    NotificationService.instance.warning(
      'cannotDelete'.tr,
      widget.server.isProtected
          ? 'systemServerCannotDelete'.tr
          : 'serverRemoveDisabled'.tr,
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    OpenToolController controller,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('deleteServer'.tr),
        content: Text(
          'confirmDeleteServer'.trParams({'name': widget.server.displayName}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('cancel'.tr),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFFF3B30),
            ),
            child: Text('delete'.tr),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      setState(() => _actionLoading = true);
      final result = await controller.deleteServer(widget.server.id);
      if (mounted) setState(() => _actionLoading = false);
      if (!result.success) {
        NotificationService.instance.error(
          'deleteFailed'.tr,
          localizedOpenToolError(result.error),
        );
      } else {
        NotificationService.instance.success(
          'deleteServer'.tr,
          result.artifactRemoved
              ? 'serverRemovedArtifact'.tr
              : 'serverRemovedReference'.tr,
        );
      }
    }
  }
}

class _ServerDetailSection extends StatelessWidget {
  final OpenToolServerDto server;
  final bool isDark;

  const _ServerDetailSection({required this.server, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final labelColor = isDark ? Colors.white54 : Colors.grey.shade600;
    final valueColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final bgColor = isDark
        ? Colors.white.withValues(alpha: 0.03)
        : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.grey.shade200;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          children: [
            _row('ID', server.id, labelColor, valueColor),
            Divider(height: 16, color: borderColor),
            _row('Alias', server.alias, labelColor, valueColor),
            Divider(height: 16, color: borderColor),
            _row('Identity', server.displayName, labelColor, valueColor),
            Divider(height: 16, color: borderColor),
            _row('Source', server.source?.kind ?? '-', labelColor, valueColor),
            Divider(height: 16, color: borderColor),
            _row(
              'Registry',
              server.source?.registry ?? server.registry,
              labelColor,
              valueColor,
            ),
            if (server.source?.builtinBundleId case final bundle?) ...[
              Divider(height: 16, color: borderColor),
              _row('Bundle', bundle, labelColor, valueColor),
            ],
            Divider(height: 16, color: borderColor),
            _row('Platform', server.platformLabel, labelColor, valueColor),
            Divider(height: 16, color: borderColor),
            _row(
              'Digest',
              server.artifact?.digest ?? '-',
              labelColor,
              valueColor,
            ),
            Divider(height: 16, color: borderColor),
            _row(
              'Size',
              _formatBytes(server.artifact?.size ?? server.size),
              labelColor,
              valueColor,
            ),
            if (server.artifact?.mediaType case final mediaType?) ...[
              Divider(height: 16, color: borderColor),
              _row('Media Type', mediaType, labelColor, valueColor),
            ],
            if (server.artifact?.verifiedAt case final verifiedAt?) ...[
              Divider(height: 16, color: borderColor),
              _row(
                'Verified',
                verifiedAt.toLocal().toIso8601String(),
                labelColor,
                valueColor,
              ),
            ],
            Divider(height: 16, color: borderColor),
            _row(
              'References',
              '${server.artifact?.referenceCount ?? 0}',
              labelColor,
              valueColor,
            ),
            Divider(height: 16, color: borderColor),
            _row('State', server.state ?? '-', labelColor, valueColor),
            Divider(height: 16, color: borderColor),
            _row(
              'Managed by',
              server.policy?.managedBy ?? '-',
              labelColor,
              valueColor,
            ),
          ],
        ),
      ),
    );
  }

  String _formatBytes(int? bytes) {
    if (bytes == null || bytes < 0) return '-';
    const units = ['B', 'KiB', 'MiB', 'GiB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
  }

  Widget _row(String label, String value, Color labelColor, Color valueColor) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 80,
          child: Text(label, style: TextStyle(fontSize: 12, color: labelColor)),
        ),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: SelectableText(
                  value,
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    color: valueColor,
                  ),
                ),
              ),
              if (value.isNotEmpty)
                InkWell(
                  onTap: () => Clipboard.setData(ClipboardData(text: value)),
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(Icons.copy, size: 13, color: labelColor),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BuiltinBadge extends StatelessWidget {
  final bool isDark;

  const _BuiltinBadge({required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.grey.shade200,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.verified_outlined,
            size: 10,
            color: isDark ? Colors.white38 : Colors.grey.shade500,
          ),
          const SizedBox(width: 2),
          Text(
            'system'.tr,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white38 : Colors.grey.shade500,
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.source, required this.isDark});

  final String source;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final label = switch (source) {
      'builtin' => 'sourceBuiltin'.tr,
      'hub' => 'sourceHub'.tr,
      'build' => 'sourceBuild'.tr,
      _ => 'sourceImport'.tr,
    };
    return _TagChip(label: label, isDark: isDark);
  }
}

class _StateBadge extends StatelessWidget {
  const _StateBadge({required this.state});

  final String state;

  @override
  Widget build(BuildContext context) {
    final color = switch (state) {
      'broken' => Colors.redAccent,
      'retired' => Colors.orange,
      _ => const Color(0xFF34C759),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(state, style: TextStyle(fontSize: 9, color: color)),
    );
  }
}

class _TagChip extends StatelessWidget {
  final String label;
  final bool isDark;

  const _TagChip({required this.label, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFF5856D6).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: Color(0xFF5856D6),
        ),
      ),
    );
  }
}

class _BatchActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool isDark;
  final bool enabled;
  final VoidCallback? onTap;

  const _BatchActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.isDark,
    required this.enabled,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveColor = enabled ? color : color.withValues(alpha: 0.3);

    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: effectiveColor.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: effectiveColor),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: effectiveColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
