import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/opentool_controller.dart';

class RunToolDialog extends StatefulWidget {
  final OpenToolServerDto server;

  const RunToolDialog({super.key, required this.server});

  static Future<String?> show(
    BuildContext context,
    OpenToolServerDto server,
  ) async {
    return showDialog<String>(
      context: context,
      builder: (ctx) => RunToolDialog(server: server),
    );
  }

  @override
  State<RunToolDialog> createState() => _RunToolDialogState();
}

class _RunToolDialogState extends State<RunToolDialog> {
  String _selectedHost = '0.0.0.0';

  List<(String, String)> get _hostOptions => [
    ('0.0.0.0', 'allInterfaces'.tr),
    ('127.0.0.1', 'localhostOnly'.tr),
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(
            Icons.play_circle_fill,
            color: Color(0xFF34C759),
            size: 24,
          ),
          const SizedBox(width: 8),
          Text('createTool'.tr, style: const TextStyle(fontSize: 18)),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildInfoRow('Server', widget.server.displayName, isDark),
            const SizedBox(height: 8),
            _buildInfoRow('Registry', widget.server.registry, isDark),
            const SizedBox(height: 16),
            Text(
              'networkMode'.tr,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.grey.shade700,
              ),
            ),
            const SizedBox(height: 8),
            RadioGroup<String>(
              groupValue: _selectedHost,
              onChanged: (value) {
                if (value != null) setState(() => _selectedHost = value);
              },
              child: Column(
                children: _hostOptions
                    .map((option) => _buildRadioTile(option, isDark))
                    .toList(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('cancel'.tr),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, _selectedHost),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF34C759),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          child: Text('run'.tr),
        ),
      ],
    );
  }

  Widget _buildInfoRow(String label, String value, bool isDark) {
    return Row(
      children: [
        SizedBox(
          width: 70,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white54 : Colors.grey.shade600,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white : const Color(0xFF1D1D1F),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRadioTile((String, String) opt, bool isDark) {
    return InkWell(
      onTap: () => setState(() => _selectedHost = opt.$1),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          color: _selectedHost == opt.$1
              ? const Color(0xFF34C759).withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: _selectedHost == opt.$1
                ? const Color(0xFF34C759).withValues(alpha: 0.3)
                : (isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.grey.shade200),
          ),
        ),
        child: Row(
          children: [
            Radio<String>(
              value: opt.$1,
              activeColor: const Color(0xFF34C759),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(width: 8),
            Text(
              opt.$2,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white : const Color(0xFF1D1D1F),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
