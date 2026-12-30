import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:logging/logging.dart';

import '../../../shared/logging/app_logger.dart';
import '../../../shared/logging/logger_config.dart';
import '../widgets/settings_switch.dart';

/// Log debug page
///
/// Controls the console output switch of each module's logs.
/// After a module's console output is disabled, its logs are still written to disk files.
class LogDebugPage extends StatefulWidget {
  const LogDebugPage({super.key});

  @override
  State<LogDebugPage> createState() => _LogDebugPageState();
}

class _LogDebugPageState extends State<LogDebugPage> {
  late Level _selectedLevel;
  late Set<String> _disabledModules;

  static const _levelOptions = [
    (Level.ALL, 'logLevelAll'),
    (Level.INFO, 'logLevelInfo'),
    (Level.WARNING, 'logLevelWarning'),
    (Level.SEVERE, 'logLevelSevere'),
  ];

  @override
  void initState() {
    super.initState();
    _selectedLevel = LoggerConfig.globalConsoleLevel;
    _disabledModules = Set.from(LoggerConfig.consoleDisabledModules);
  }

  void _onLevelChanged(Level level) {
    setState(() => _selectedLevel = level);
    LoggerConfig.setGlobalConsoleLevel(level);
  }

  void _onModuleToggled(String moduleName, bool enabled) {
    setState(() {
      if (enabled) {
        _disabledModules.remove(moduleName);
      } else {
        _disabledModules.add(moduleName);
      }
    });
    LoggerConfig.setConsoleEnabled(moduleName, enabled);
  }

  void _enableAll() {
    final names = AppLogger.allModuleNames;
    setState(() => _disabledModules.clear());
    LoggerConfig.setAllConsoleEnabled(names, true);
  }

  void _disableAll() {
    final names = AppLogger.allModuleNames;
    setState(() => _disabledModules.addAll(names));
    LoggerConfig.setAllConsoleEnabled(names, false);
  }

  String _groupLabel(LogModuleGroup group) {
    return switch (group) {
      LogModuleGroup.core => 'logGroupCore'.tr,
      LogModuleGroup.aiModel => 'logGroupAiModel'.tr,
      LogModuleGroup.backendService => 'logGroupBackendService'.tr,
      LogModuleGroup.app => 'logGroupApp'.tr,
      LogModuleGroup.system => 'logGroupSystem'.tr,
    };
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final grouped = AppLogger.modulesByGroup;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'logSettingsTitle'.tr,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'logSettingsDesc'.tr,
            style: TextStyle(fontSize: 12, color: subtitleColor, height: 1.5),
          ),
          const SizedBox(height: 16),

          // Global level selection
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'logGlobalLevel'.tr,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: _levelOptions.map((opt) {
                    final isSelected = _selectedLevel == opt.$1;
                    return ChoiceChip(
                      label: Text(
                        opt.$2.tr,
                        style: TextStyle(
                          fontSize: 12,
                          color: isSelected
                              ? Colors.white
                              : (isDark ? Colors.white70 : Colors.black87),
                        ),
                      ),
                      selected: isSelected,
                      selectedColor: const Color(0xFF007AFF),
                      backgroundColor:
                          isDark ? const Color(0xFF3A3A3C) : Colors.grey.shade200,
                      onSelected: (_) => _onLevelChanged(opt.$1),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Enable/disable all
          Row(
            children: [
              const Spacer(),
              TextButton(
                onPressed: _enableAll,
                child: Text(
                  'logEnableAll'.tr,
                  style: const TextStyle(fontSize: 12, color: Color(0xFF34C759)),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _disableAll,
                child: Text(
                  'logDisableAll'.tr,
                  style: const TextStyle(fontSize: 12, color: Color(0xFFFF3B30)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),

          // Show module switches grouped
          ...LogModuleGroup.values.map((group) {
            final modules = grouped[group];
            if (modules == null || modules.isEmpty) return const SizedBox.shrink();
            return _buildGroupSection(
              group,
              modules,
              cardColor,
              textColor,
              subtitleColor,
              isDark,
            );
          }),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildGroupSection(
    LogModuleGroup group,
    List<LogModuleInfo> modules,
    Color cardColor,
    Color textColor,
    Color subtitleColor,
    bool isDark,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _groupLabel(group),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
            const SizedBox(height: 4),
            ...modules.map((m) {
              final enabled = !_disabledModules.contains(m.name);
              return _buildModuleRow(m.name, enabled, isDark);
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildModuleRow(String moduleName, bool enabled, bool isDark) {
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          Expanded(
            child: Text(
              moduleName,
              style: TextStyle(
                fontSize: 13,
                fontFamily: 'monospace',
                color: enabled
                    ? (isDark ? Colors.white : const Color(0xFF1D1D1F))
                    : (isDark ? Colors.white38 : Colors.grey.shade400),
              ),
            ),
          ),
          SettingsSwitch(
            value: enabled,
            onChanged: (val) => _onModuleToggled(moduleName, val),
            activeThumbColor: const Color(0xFF34C759),
          ),
        ],
      ),
    );
  }

}
