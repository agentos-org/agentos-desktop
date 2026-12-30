import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/opentool_controller.dart';
import 'tool_detail_panel.dart';

class ToolListView extends StatelessWidget {
  const ToolListView({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OpenToolController>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Obx(
          () => controller.isToolEditMode.value
              ? _buildEditToolbar(context, controller, isDark)
              : _buildToolbar(context, controller, isDark),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: Obx(() {
            if (controller.isLoadingTools.value && controller.tools.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }
            if (controller.tools.isEmpty) {
              return _buildEmptyState(isDark);
            }
            return _buildToolList(context, controller, isDark);
          }),
        ),
      ],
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
            Icons.widgets_outlined,
            size: 18,
            color: isDark ? Colors.white70 : Colors.grey.shade600,
          ),
          const SizedBox(width: 8),
          Obx(
            () => Text(
              'Tools (${controller.tools.length})',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : const Color(0xFF1D1D1F),
              ),
            ),
          ),
          const Spacer(),
          Obx(
            () => _FilterChip(
              label: controller.showAllTools.value ? 'all'.tr : 'running'.tr,
              isDark: isDark,
              onTap: controller.toggleShowAllTools,
            ),
          ),
          const SizedBox(width: 8),
          _ToolbarButton(
            icon: Icons.edit_outlined,
            tooltip: 'edit'.tr,
            isDark: isDark,
            onTap: controller.enterToolEditMode,
          ),
          const SizedBox(width: 8),
          _ToolbarButton(
            icon: Icons.refresh,
            tooltip: 'refresh'.tr,
            isDark: isDark,
            onTap: controller.refreshTools,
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
        final allSelected = controller.allToolsSelected;
        final selectedCount = controller.selectedToolIds.length;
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
                    controller.deselectAllTools();
                  } else {
                    controller.selectAllTools();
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
                label: 'start'.tr,
                color: const Color(0xFF34C759),
                isDark: isDark,
                enabled: controller.canBatchStartTools,
                onTap: controller.canBatchStartTools
                    ? controller.batchStartTools
                    : null,
              ),
              const SizedBox(width: 6),
              _BatchActionButton(
                icon: Icons.stop_rounded,
                label: 'stop'.tr,
                color: const Color(0xFFFF9500),
                isDark: isDark,
                enabled: controller.canBatchStopTools,
                onTap: controller.canBatchStopTools
                    ? controller.batchStopTools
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
                    ? () => _confirmBatchDeleteTools(context, controller)
                    : null,
              ),
            ],
            const SizedBox(width: 12),
            _ToolbarButton(
              icon: Icons.close,
              tooltip: 'done'.tr,
              isDark: isDark,
              onTap: controller.exitToolEditMode,
            ),
          ],
        );
      }),
    );
  }

  Future<void> _confirmBatchDeleteTools(
    BuildContext context,
    OpenToolController controller,
  ) async {
    final count = controller.selectedToolIds.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('batchDeleteToolsTitle'.tr),
        content: Text('confirmBatchDeleteTools'.trParams({'count': '$count'})),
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
      await controller.batchDeleteTools();
    }
  }

  Widget _buildEmptyState(bool isDark) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.inbox_outlined,
            size: 48,
            color: isDark ? Colors.white30 : Colors.grey.shade300,
          ),
          const SizedBox(height: 16),
          Text(
            'noToolInstances'.tr,
            style: TextStyle(
              fontSize: 16,
              color: isDark ? Colors.white54 : Colors.grey.shade500,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'createToolFromServerHint'.tr,
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white30 : Colors.grey.shade400,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolList(
    BuildContext context,
    OpenToolController controller,
    bool isDark,
  ) {
    return Obx(
      () => ListView.separated(
        itemCount: controller.tools.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final tool = controller.tools[index];
          return _ToolCard(key: ValueKey(tool.id), tool: tool, isDark: isDark);
        },
      ),
    );
  }
}

class _ToolCard extends StatefulWidget {
  final ToolDto tool;
  final bool isDark;

  const _ToolCard({super.key, required this.tool, required this.isDark});

  @override
  State<_ToolCard> createState() => _ToolCardState();
}

class _ToolCardState extends State<_ToolCard> {
  bool _expanded = false;
  bool _actionLoading = false;

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OpenToolController>();
    final serverName = controller.getServerNameForTool(widget.tool);
    final cardBg = widget.isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final borderColor = widget.isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.transparent;

    return Obx(() {
      final isEditMode = controller.isToolEditMode.value;
      final isSelected = controller.selectedToolIds.contains(widget.tool.id);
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
                  ? () => controller.toggleToolSelection(widget.tool.id)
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
                          onChanged: (_) =>
                              controller.toggleToolSelection(widget.tool.id),
                          activeColor: const Color(0xFF5856D6),
                          side: BorderSide(
                            color: widget.isDark
                                ? Colors.white38
                                : Colors.grey.shade400,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ] else ...[
                      _StatusDot(isRunning: widget.tool.isRunning),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.tool.alias != widget.tool.id
                                ? widget.tool.alias
                                : widget.tool.id.substring(
                                    0,
                                    widget.tool.id.length > 12
                                        ? 12
                                        : widget.tool.id.length,
                                  ),
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: widget.isDark
                                  ? Colors.white
                                  : const Color(0xFF1D1D1F),
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              if (serverName != null) ...[
                                Icon(
                                  Icons.dns_outlined,
                                  size: 12,
                                  color: widget.isDark
                                      ? Colors.white38
                                      : Colors.grey.shade500,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  serverName,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: widget.isDark
                                        ? Colors.white38
                                        : Colors.grey.shade500,
                                  ),
                                ),
                                const SizedBox(width: 12),
                              ],
                              Icon(
                                Icons.language,
                                size: 12,
                                color: widget.isDark
                                    ? Colors.white38
                                    : Colors.grey.shade500,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                widget.tool.isRunning
                                    ? '${widget.tool.host}:${widget.tool.port}'
                                    : '-',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: widget.isDark
                                      ? Colors.white38
                                      : Colors.grey.shade500,
                                ),
                              ),
                            ],
                          ),
                          if (widget.tool.isUpdatePending) ...[
                            const SizedBox(height: 4),
                            Text(
                              widget.tool.isRunning
                                  ? 'updateAfterStop'.tr
                                  : 'updateOnStart'.tr,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.orange,
                              ),
                            ),
                          ] else if (widget.tool.isBroken) ...[
                            const SizedBox(height: 4),
                            Text(
                              'materializationFailed'.tr,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.redAccent,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    _buildStatusBadge(),
                    if (!isEditMode) ...[
                      const SizedBox(width: 12),
                      if (_actionLoading)
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        _buildActions(controller),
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
              ToolDetailPanel(tool: widget.tool, isDark: widget.isDark),
            ],
          ],
        ),
      );
    });
  }

  Widget _buildStatusBadge() {
    final isRunning = widget.tool.isRunning;
    final bgColor = isRunning ? const Color(0xFF34C759) : Colors.grey.shade400;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        isRunning ? 'Running' : 'Stopped',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: bgColor,
        ),
      ),
    );
  }

  Widget _buildActions(OpenToolController controller) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.tool.isRunning)
          _ActionIconButton(
            icon: Icons.stop_circle_outlined,
            tooltip: 'stop'.tr,
            color: const Color(0xFFFF9500),
            isDark: widget.isDark,
            onTap: () => _doAction(() => controller.stopTool(widget.tool.id)),
          )
        else
          _ActionIconButton(
            icon: Icons.play_circle_outlined,
            tooltip: controller.canStartTool(widget.tool)
                ? 'start'.tr
                : widget.tool.isBroken
                ? 'materializationFailed'.tr
                : 'toolStartUnavailable'.tr,
            color: const Color(0xFF34C759),
            isDark: widget.isDark,
            onTap: controller.canStartTool(widget.tool)
                ? () => _doAction(() => controller.startTool(widget.tool.id))
                : null,
          ),
        const SizedBox(width: 4),
        _ActionIconButton(
          icon: Icons.delete_outline,
          tooltip: 'delete'.tr,
          color: const Color(0xFFFF3B30),
          isDark: widget.isDark,
          onTap: () => _confirmDelete(controller),
        ),
      ],
    );
  }

  Future<void> _doAction(Future<bool> Function() action) async {
    setState(() => _actionLoading = true);
    await action();
    if (mounted) setState(() => _actionLoading = false);
  }

  Future<void> _confirmDelete(OpenToolController controller) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('deleteTool'.tr),
        content: Text(
          'confirmDeleteTool'.trParams({'name': widget.tool.alias}),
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
      await _doAction(() => controller.deleteTool(widget.tool.id));
    }
  }
}

class _StatusDot extends StatelessWidget {
  final bool isRunning;
  const _StatusDot({required this.isRunning});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isRunning ? const Color(0xFF34C759) : Colors.grey.shade400,
        boxShadow: isRunning
            ? [
                BoxShadow(
                  color: const Color(0xFF34C759).withValues(alpha: 0.4),
                  blurRadius: 6,
                ),
              ]
            : null,
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final bool isDark;
  final VoidCallback? onTap;

  const _FilterChip({
    required this.label,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.filter_list,
              size: 14,
              color: isDark ? Colors.white54 : Colors.grey.shade600,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white70 : Colors.grey.shade700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolbarButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool isDark;
  final VoidCallback? onTap;

  const _ToolbarButton({
    required this.icon,
    required this.tooltip,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(
            icon,
            size: 18,
            color: isDark ? Colors.white54 : Colors.grey.shade600,
          ),
        ),
      ),
    );
  }
}

class _ActionIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final bool isDark;
  final VoidCallback? onTap;

  const _ActionIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(
            icon,
            size: 20,
            color: onTap == null ? color.withValues(alpha: 0.3) : color,
          ),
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
