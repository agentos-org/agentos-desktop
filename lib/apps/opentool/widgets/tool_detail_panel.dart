import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import '../controllers/opentool_controller.dart';

class ToolDetailPanel extends StatefulWidget {
  final ToolDto tool;
  final bool isDark;

  const ToolDetailPanel({super.key, required this.tool, required this.isDark});

  @override
  State<ToolDetailPanel> createState() => _ToolDetailPanelState();
}

class _ToolDetailPanelState extends State<ToolDetailPanel> {
  List<FunctionModel>? _functions;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.tool.isRunning) {
      _loadFunctions();
    }
  }

  Future<void> _loadFunctions() async {
    setState(() => _loading = true);
    final controller = Get.find<OpenToolController>();
    final funcs = await controller.loadToolFunctions(widget.tool.id);
    if (mounted) {
      setState(() {
        _functions = funcs;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final labelColor = widget.isDark ? Colors.white54 : Colors.grey.shade600;
    final valueColor = widget.isDark ? Colors.white : const Color(0xFF1D1D1F);

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _InfoSection(
            isDark: widget.isDark,
            rows: [
              _InfoRow(label: 'ID', value: widget.tool.id),
              _InfoRow(label: 'Alias', value: widget.tool.alias),
              _InfoRow(label: 'Status', value: widget.tool.status),
              _InfoRow(
                label: 'Endpoint',
                value: widget.tool.isRunning ? widget.tool.endpoint : '-',
              ),
              if (widget.tool.serverId != null)
                _InfoRow(label: 'Server ID', value: widget.tool.serverId!),
              if (widget.tool.serverDisplayName != null)
                _InfoRow(
                  label: 'Server',
                  value: widget.tool.serverDisplayName!,
                ),
              if (widget.tool.contentState != null)
                _InfoRow(label: 'Content', value: widget.tool.contentState!),
              if (widget.tool.materializedArtifactDigest != null)
                _InfoRow(
                  label: 'Digest',
                  value: widget.tool.materializedArtifactDigest!,
                ),
            ],
          ),
          if (widget.tool.isRunning) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(Icons.functions, size: 16, color: labelColor),
                const SizedBox(width: 6),
                Text(
                  'Functions',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: valueColor,
                  ),
                ),
                if (_loading) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            if (_functions != null && _functions!.isNotEmpty)
              ..._functions!.map(
                (f) => _FunctionCard(func: f, isDark: widget.isDark),
              )
            else if (_functions != null && _functions!.isEmpty)
              Text(
                'noFunctionsAvailable'.tr,
                style: TextStyle(fontSize: 12, color: labelColor),
              ),
          ],
        ],
      ),
    );
  }
}

class _InfoSection extends StatelessWidget {
  final bool isDark;
  final List<_InfoRow> rows;

  const _InfoSection({required this.isDark, required this.rows});

  @override
  Widget build(BuildContext context) {
    final bgColor = isDark
        ? Colors.white.withValues(alpha: 0.03)
        : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.grey.shade200;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        children: rows.asMap().entries.map((entry) {
          final isLast = entry.key == rows.length - 1;
          final row = entry.value;
          return Column(
            children: [
              _buildRow(row),
              if (!isLast) Divider(height: 16, color: borderColor),
            ],
          );
        }).toList(),
      ),
    );
  }

  Widget _buildRow(_InfoRow row) {
    final labelColor = isDark ? Colors.white54 : Colors.grey.shade600;
    final valueColor = isDark ? Colors.white : const Color(0xFF1D1D1F);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 80,
          child: Text(
            row.label,
            style: TextStyle(fontSize: 12, color: labelColor),
          ),
        ),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: SelectableText(
                  row.value,
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    color: valueColor,
                  ),
                ),
              ),
              if (row.value.isNotEmpty && row.value != '-')
                InkWell(
                  onTap: () =>
                      Clipboard.setData(ClipboardData(text: row.value)),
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

class _InfoRow {
  final String label;
  final String value;
  const _InfoRow({required this.label, required this.value});
}

class _FunctionCard extends StatelessWidget {
  final FunctionModel func;
  final bool isDark;

  const _FunctionCard({required this.func, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final bgColor = isDark
        ? Colors.white.withValues(alpha: 0.03)
        : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.grey.shade200;
    final nameColor = isDark
        ? const Color(0xFF64D2FF)
        : const Color(0xFF007AFF);
    final descColor = isDark ? Colors.white60 : Colors.grey.shade600;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.code, size: 14, color: nameColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  func.name,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                    color: nameColor,
                  ),
                ),
              ),
              if (func.parameters.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: nameColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '${func.parameters.length} params',
                    style: TextStyle(fontSize: 10, color: nameColor),
                  ),
                ),
            ],
          ),
          if (func.description.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              func.description,
              style: TextStyle(fontSize: 12, color: descColor),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}
