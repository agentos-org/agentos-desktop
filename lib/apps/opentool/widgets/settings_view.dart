import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/opentool_controller.dart';

class OpenToolSettingsView extends StatelessWidget {
  const OpenToolSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final cardBg = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.grey.shade200;

    return Align(
      alignment: Alignment.topLeft,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'opentoolSettings'.tr,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.play_circle_outline,
                        size: 22,
                        color: const Color(0xFF5856D6),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'startupOptions'.tr,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: titleColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Obx(() {
                    final controller = Get.find<OpenToolController>();
                    return Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'autoRun'.tr,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: titleColor,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'autoRunHint'.tr,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: subtitleColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          height: 28,
                          width: 44,
                          child: FittedBox(
                            fit: BoxFit.contain,
                            child: Switch(
                              value: controller.autoRunEnabled.value,
                              activeTrackColor: const Color(0xFF5856D6),
                              onChanged: (value) =>
                                  controller.setAutoRunEnabled(value),
                            ),
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Obx(() {
              final controller = Get.find<OpenToolController>();
              final version = controller.daemonVersion.value;
              return Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Runtime',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: titleColor,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _settingRow(
                      'Mode',
                      controller.daemonMode.value.name,
                      titleColor,
                      subtitleColor,
                    ),
                    _settingRow(
                      'Daemon',
                      version?.version ?? '-',
                      titleColor,
                      subtitleColor,
                    ),
                    _settingRow(
                      'API',
                      '${version?.apiVersion ?? 0}',
                      titleColor,
                      subtitleColor,
                    ),
                    _settingRow(
                      'Hub origin',
                      controller.hubOrigin?.toString() ?? 'Not configured',
                      titleColor,
                      subtitleColor,
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: controller.restartDaemonAndReconnect,
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('Restart daemon'),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _settingRow(
    String label,
    String value,
    Color titleColor,
    Color subtitleColor,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 110,
          child: Text(label, style: TextStyle(color: subtitleColor)),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: TextStyle(color: titleColor, fontFamily: 'monospace'),
          ),
        ),
      ],
    ),
  );
}
