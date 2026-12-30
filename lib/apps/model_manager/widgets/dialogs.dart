import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;
import '../../../services/system/notification_service.dart';
import '../controllers/model_manager_controller.dart';
import '../models/model_info.dart';

/// The user's choice in the "Restore default cache directory" dialog
enum RestoreDefaultCacheDirAction {
  /// Cancel (including closing by clicking the barrier), no change is made
  cancel,

  /// Only switch to the default directory; the model files in the original directory are kept and no longer used
  switchOnly,

  /// First migrate the model files back to the default directory, then switch
  migrate,
}

/// Collection of model management related dialogs
class ModelManagerDialogs {
  ModelManagerDialogs._();
  
  /// Show the delete confirmation dialog
  static Future<void> showDeleteConfirmDialog(
    ModelManagerController controller,
    ModelInfo model,
  ) async {
    final confirmed = await Get.dialog<bool>(
      Builder(
        builder: (context) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final bgColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
          final titleColor = isDark ? Colors.white : null;
          final bodyColor = isDark ? Colors.white70 : Colors.grey.shade600;
          final iconBgColor = isDark ? Colors.red.withValues(alpha: 0.2) : Colors.red.shade50;
          final cancelSideColor = isDark ? Colors.white24 : Colors.grey.shade300;
          final cancelTextColor = isDark ? Colors.white70 : Colors.grey.shade700;
          return Dialog(
            backgroundColor: bgColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: Container(
              width: 380,
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: iconBgColor,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.delete_outline_rounded,
                      color: Colors.red.shade400,
                      size: 32,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'confirmDeleteModel'.tr,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'confirmDeleteModelMsg'.trParams({'name': model.displayName}),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      color: bodyColor,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Get.back<bool>(result: false),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            side: BorderSide(color: cancelSideColor),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: Text(
                            'cancel'.tr,
                            style: TextStyle(
                              color: cancelTextColor,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () => Get.back<bool>(result: true),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red.shade500,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: Text(
                            'delete'.tr,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
      barrierDismissible: true,
    );

    if (confirmed == true) {
      await controller.deleteModel(model.id);
      NotificationService.instance.success('deleteSuccess'.tr, 'modelDeletedMsg'.trParams({'name': model.displayName}));
    }
  }

  /// Show the "Restore default cache directory" confirmation dialog
  ///
  /// When the current cache directory is not the system default, clicking "Restore default" must go through this dialog first.
  /// When [accessible] is true, "Migrate and switch" or "Only switch directory" can be chosen;
  /// when false (such as the external storage being disconnected), migration is impossible and the default can only be restored directly.
  /// Clicking the barrier or cancel both return [RestoreDefaultCacheDirAction.cancel].
  static Future<RestoreDefaultCacheDirAction> showRestoreDefaultCacheDirDialog({
    required String currentDir,
    required String defaultDir,
    required bool accessible,
  }) async {
    final action = await Get.dialog<RestoreDefaultCacheDirAction>(
      Builder(
        builder: (context) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final bgColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
          final titleColor = isDark ? Colors.white : null;
          final bodyColor = isDark ? Colors.white70 : Colors.grey.shade600;
          final accentColor = isDark ? const Color(0xFF6CB4EE) : const Color(0xFF007AFF);
          final dangerColor = isDark ? const Color(0xFFFF6B6B) : const Color(0xFFFF3B30);
          final pathBgColor = isDark ? const Color(0xFF3A3A3C) : const Color(0xFFF2F2F7);
          final cancelSideColor = isDark ? Colors.white24 : Colors.grey.shade300;
          final cancelTextColor = isDark ? Colors.white70 : Colors.grey.shade700;

          Widget pathBlock(String label, String value) {
            return Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: pathBgColor,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: TextStyle(fontSize: 12, color: bodyColor)),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: titleColor ?? const Color(0xFF1D1D1F),
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            );
          }

          Widget outlinedButton(String label, RestoreDefaultCacheDirAction result) {
            return Expanded(
              child: OutlinedButton(
                onPressed: () => Get.back<RestoreDefaultCacheDirAction>(result: result),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  side: BorderSide(color: cancelSideColor),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: cancelTextColor, fontWeight: FontWeight.w500),
                ),
              ),
            );
          }

          Widget primaryButton(String label, RestoreDefaultCacheDirAction result) {
            return Expanded(
              child: ElevatedButton(
                onPressed: () => Get.back<RestoreDefaultCacheDirAction>(result: result),
                style: ElevatedButton.styleFrom(
                  backgroundColor: accentColor,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            );
          }

          return Dialog(
            backgroundColor: bgColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: Container(
              width: 460,
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: isDark ? 0.2 : 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.restore_rounded, color: accentColor, size: 32),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'restoreDefaultCacheDirTitle'.tr,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'restoreDefaultCacheDirMsg'.tr,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: bodyColor, height: 1.5),
                  ),
                  const SizedBox(height: 16),
                  pathBlock('restoreDefaultCacheDirCurrent'.tr, currentDir),
                  const SizedBox(height: 8),
                  pathBlock('restoreDefaultCacheDirDefault'.tr, defaultDir),
                  const SizedBox(height: 12),
                  Text(
                    accessible
                        ? 'restoreDefaultCacheDirHintAccessible'.tr
                        : 'restoreDefaultCacheDirHintUnreachable'.tr,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: accessible ? bodyColor : dangerColor,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      outlinedButton('cancel'.tr, RestoreDefaultCacheDirAction.cancel),
                      const SizedBox(width: 12),
                      if (accessible) ...[
                        outlinedButton('switchOnly'.tr, RestoreDefaultCacheDirAction.switchOnly),
                        const SizedBox(width: 12),
                        primaryButton('migrateAndSwitch'.tr, RestoreDefaultCacheDirAction.migrate),
                      ] else
                        primaryButton('restoreDefault'.tr, RestoreDefaultCacheDirAction.switchOnly),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
      barrierDismissible: true,
    );
    return action ?? RestoreDefaultCacheDirAction.cancel;
  }

  /// Maximum allowed value of ctx-size
  static const int _maxContextSize = 10000000;

  /// Show the ctx-size settings dialog
  static Future<void> showCtxSizeDialog(ModelInfo model) async {
    final controller = Get.find<ModelManagerController>();
    int value = model.effectiveContextSize;
    value = value.clamp(1, _maxContextSize);
    final presets = [512, 1024, 2048, 4096, 8192, 16384, 32768, 65536, 131072, 262144, 524288, 1048576];
    final textController = TextEditingController(text: _formatGrouped(value));

    void applyContextSize(int size) {
      for (final m in controller.models) {
        if (m.id == model.id) { m.contextSize = size; break; }
      }
      for (final m in controller.allBuiltinModels) {
        if (m.id == model.id) { m.contextSize = size; break; }
      }
      controller.models.refresh();
      controller.allBuiltinModels.refresh();
    }

    await Get.dialog<void>(
      Builder(
        builder: (context) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final textColor = isDark ? Colors.white : null;
          final secondaryColor = isDark ? Colors.white70 : Colors.grey.shade700;
          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF2C2C2E) : null,
            title: Text('maxContextLength'.tr, style: textColor != null ? TextStyle(color: textColor) : null),
            content: StatefulBuilder(
              builder: (context, setState) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${'modelLabel'.tr}: ${model.displayName}', style: TextStyle(fontSize: 13, color: secondaryColor)),
                    const SizedBox(height: 16),
                    Text('${'presets'.tr}:', style: TextStyle(fontWeight: FontWeight.w500, color: textColor)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: presets.map((v) {
                        final selected = value == v;
                        return ChoiceChip(
                          label: Text(_formatContextSize(v), style: TextStyle(color: isDark && selected ? Colors.black : textColor)),
                          selected: selected,
                          onSelected: (sel) => setState(() {
                            value = v;
                            textController.text = _formatGrouped(v);
                          }),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    Text('${'custom'.tr}:', style: TextStyle(fontWeight: FontWeight.w500, color: textColor)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: textController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [_GroupedNumberInputFormatter(_maxContextSize)],
                      style: textColor != null ? TextStyle(color: textColor) : null,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'ctxSizeCustomHint'.tr,
                        hintStyle: TextStyle(color: secondaryColor, fontSize: 13),
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (t) {
                        final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
                        setState(() => value = int.tryParse(digits) ?? 0);
                      },
                    ),
                  ],
                );
              },
            ),
            actions: [
              TextButton(
                onPressed: () => Get.back(),
                child: Text('cancel'.tr, style: isDark ? const TextStyle(color: Colors.white70) : null),
              ),
              FilledButton(
                onPressed: () async {
                  if (value <= 0 || value > _maxContextSize) {
                    NotificationService.instance.error('save'.tr, 'ctxSizeInvalidMsg'.tr);
                    return;
                  }
                  await ModelRepository.instance.setModelContextSize(model.id, value);
                  applyContextSize(value);
                  Get.back();
                  NotificationService.instance.success('save'.tr, 'ctxSizeSavedMsg'.trParams({'value': '$value'}));
                },
                child: Text('save'.tr),
              ),
              if (model.isRunning)
                FilledButton.icon(
                  onPressed: () async {
                    if (value <= 0 || value > _maxContextSize) {
                      NotificationService.instance.error('save'.tr, 'ctxSizeInvalidMsg'.tr);
                      return;
                    }
                    await ModelRepository.instance.setModelContextSize(model.id, value);
                    applyContextSize(value);
                    Get.back();
                    await controller.stopModel(model.id);
                    await controller.startModel(model.id);
                  },
                  icon: const Icon(Icons.restart_alt_rounded, size: 18),
                  label: Text('saveAndRestart'.tr),
                ),
            ],
          );
        },
      ),
      barrierDismissible: true,
    );
  }

  /// Format the context length for display (shown with K / M suffixes in base 1024)
  static String _formatContextSize(int value) {
    const k = 1024;
    const m = 1024 * 1024;
    if (value >= m && value % m == 0) {
      return '${value ~/ m}M';
    }
    if (value >= k && value % k == 0) {
      return '${value ~/ k}K';
    }
    return '$value';
  }

  /// Format an integer as a space-grouped string, e.g. 1234567 -> '1 234 567'
  static String _formatGrouped(int value) {
    final s = value.toString();
    final buffer = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buffer.write(' ');
      buffer.write(s[i]);
    }
    return buffer.toString();
  }
}

/// Integer input formatter: only allows integers, limits the maximum value, and shows them grouped by space every three digits
class _GroupedNumberInputFormatter extends TextInputFormatter {
  _GroupedNumberInputFormatter(this.max);

  final int max;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) {
      return const TextEditingValue(text: '');
    }
    var parsed = int.tryParse(digits) ?? 0;
    if (parsed > max) parsed = max;
    digits = parsed.toString();
    final formatted = ModelManagerDialogs._formatGrouped(parsed);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}
