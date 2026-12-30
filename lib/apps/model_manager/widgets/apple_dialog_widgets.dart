import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;

/// Collection of Apple iOS style dialog colors and components
///
/// Reused by the forms of both import_model_dialog and custom_remote_models_view,
/// to keep the two dialogs visually consistent.
class AppleDialogStyle {
  AppleDialogStyle._();

  // Primary accent color (iOS systemBlue light/dark)
  static const accentLight = Color(0xFF007AFF);
  static const accentDark = Color(0xFF0A84FF);

  /// Accent color for each ModelTask (light theme)
  static const taskAccentLight = <ModelTask, Color>{
    ModelTask.chat: Color(0xFF007AFF), // systemBlue
    ModelTask.embedding: Color(0xFF34C759), // systemGreen
    ModelTask.asr: Color(0xFFAF52DE), // systemPurple
    ModelTask.tts: Color(0xFFFF2D55), // systemPink
    ModelTask.decision: Color(0xFFFF9500), // systemOrange
  };

  /// Accent color for each ModelTask (dark theme)
  static const taskAccentDark = <ModelTask, Color>{
    ModelTask.chat: Color(0xFF0A84FF),
    ModelTask.embedding: Color(0xFF30D158),
    ModelTask.asr: Color(0xFFBF5AF2),
    ModelTask.tts: Color(0xFFFF375F),
    ModelTask.decision: Color(0xFFFF9F0A),
  };

  static const modalityIcon = <Modality, IconData>{
    Modality.text: CupertinoIcons.textformat,
    Modality.image: CupertinoIcons.photo,
    Modality.audio: CupertinoIcons.music_note,
    Modality.video: CupertinoIcons.videocam,
    Modality.decisions: CupertinoIcons.checkmark_circle,
  };

  static Color accent(bool isDark) => isDark ? accentDark : accentLight;

  static Color taskColor(ModelTask t, bool isDark) =>
      (isDark ? taskAccentDark[t] : taskAccentLight[t]) ?? accent(isDark);

  /// Main dialog background
  static Color bgColor(bool isDark) =>
      isDark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF);

  /// Inner block background (input boxes, capability group container, etc.)
  static Color secondaryBg(bool isDark) =>
      isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7);

  /// Third-level background (icon backplates, etc.)
  static Color tertiaryBg(bool isDark) =>
      isDark ? const Color(0xFF3A3A3C) : const Color(0xFFFFFFFF);

  static Color separator(bool isDark) =>
      isDark ? const Color(0x33FFFFFF) : const Color(0xFFE5E5EA);

  static Color labelColor(bool isDark) =>
      isDark ? const Color(0xFFFFFFFF) : const Color(0xFF1D1D1F);

  static Color secondaryLabel(bool isDark) =>
      isDark ? const Color(0xB3FFFFFF) : const Color(0xFF6E6E73);

  static TextStyle fieldLabel(bool isDark) => TextStyle(
    fontSize: 12,
    height: 1.3,
    fontWeight: FontWeight.w500,
    letterSpacing: 0,
    color: secondaryLabel(isDark),
  );

  static Color tertiaryLabel(bool isDark) =>
      isDark ? const Color(0x80FFFFFF) : const Color(0xFF8E8E93);
}

/// Small uppercase label text (Apple style SECTION LABEL)
class AppleSectionLabel extends StatelessWidget {
  final String text;
  final bool isDark;

  const AppleSectionLabel({
    super.key,
    required this.text,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.6,
        color: AppleDialogStyle.tertiaryLabel(isDark),
      ),
    );
  }
}

/// Apple style pill label (used for task/modality multi-select)
class ApplePillChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color color;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const ApplePillChip({
    super.key,
    required this.label,
    this.icon,
    required this.color,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? color.withValues(alpha: isDark ? 0.28 : 0.14)
        : (isDark ? const Color(0xFF3A3A3C) : const Color(0xFFF2F2F7));
    final textColor = selected
        ? color
        : (isDark ? const Color(0xCCFFFFFF) : const Color(0xFF1D1D1F));

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: EdgeInsets.symmetric(
            horizontal: icon != null ? 11 : 14,
            vertical: 7,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color:
                  selected ? color.withValues(alpha: 0.35) : Colors.transparent,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: textColor),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: textColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// iOS-like settings switch row (title on the left + compact Switch on the right)
///
/// Uses the same compact style as the "enable/disable" switch in the remote model list: the standard [Switch]
/// is scaled for display through `SizedBox(28×44) + FittedBox`,
/// avoiding the default size of [CupertinoSwitch] being too large and taking up the dialog's vertical space.
class AppleSwitchRow extends StatelessWidget {
  final String label;
  final bool value;
  final bool isDark;
  final ValueChanged<bool>? onChanged;

  const AppleSwitchRow({
    super.key,
    required this.label,
    required this.value,
    required this.isDark,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final lblColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: lblColor),
            ),
          ),
          SizedBox(
            height: 28,
            width: 44,
            child: FittedBox(
              fit: BoxFit.contain,
              child: Switch(
                value: value,
                activeTrackColor: const Color(0xFF34C759),
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Primary action button (filled with the accent color)
class AppleFilledButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color color;
  final VoidCallback onPressed;

  const AppleFilledButton({
    super.key,
    required this.label,
    required this.color,
    required this.onPressed,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: Colors.white),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Secondary action button (gray background)
class AppleSecondaryButton extends StatelessWidget {
  final String label;
  final bool isDark;
  final VoidCallback onPressed;

  const AppleSecondaryButton({
    super.key,
    required this.label,
    required this.isDark,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? const Color(0xFF3A3A3C) : const Color(0xFFF2F2F7);
    final lblColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Text(
            label,
            style: TextStyle(
              color: lblColor,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

/// Plain text button (accent color)
class AppleTextButton extends StatelessWidget {
  final String label;
  final Color color;
  final VoidCallback onPressed;

  const AppleTextButton({
    super.key,
    required this.label,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

/// Small icon button (with an optional tooltip)
class AppleIconButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String? tooltip;
  final VoidCallback onPressed;

  const AppleIconButton({
    super.key,
    required this.icon,
    required this.color,
    this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: 14, color: color),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// Apple style single-line text input (with SECTION LABEL)
///
/// readonly / obscure on demand by default, usable as a plain text/password/number box (a number box also needs keyboardType passed in from outside).
class AppleTextFormField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final TextStyle? labelStyle;
  final String hint;
  final bool isDark;
  final bool obscureText;
  final int maxLines;
  final bool required;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;

  /// Callback when the user edits the text; changing the text programmatically through the controller does not trigger it.
  final ValueChanged<String>? onChanged;

  const AppleTextFormField({
    super.key,
    required this.controller,
    required this.label,
    this.labelStyle,
    required this.hint,
    required this.isDark,
    this.obscureText = false,
    this.maxLines = 1,
    this.required = false,
    this.keyboardType,
    this.inputFormatters,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: labelStyle == null
                  ? AppleSectionLabel(text: label, isDark: isDark)
                  : Text(label, style: labelStyle),
            ),
            if (required) ...[
              const SizedBox(width: 4),
              const Text(
                '*',
                style: TextStyle(
                  color: Color(0xFFFF3B30),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          decoration: BoxDecoration(
            color: AppleDialogStyle.secondaryBg(isDark),
            borderRadius: BorderRadius.circular(10),
          ),
          child: TextField(
            controller: controller,
            obscureText: obscureText,
            maxLines: maxLines,
            keyboardType: keyboardType,
            inputFormatters: inputFormatters,
            onChanged: onChanged,
            style: TextStyle(
              color: AppleDialogStyle.labelColor(isDark),
              fontSize: 14,
            ),
            decoration: InputDecoration(
              hintText: hint,
              isDense: true,
              hintStyle: TextStyle(
                color: AppleDialogStyle.tertiaryLabel(isDark),
                fontSize: 13,
              ),
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 11),
            ),
          ),
        ),
      ],
    );
  }
}

/// Task selector (Wrap form)
class AppleTaskSelector extends StatelessWidget {
  final ModelTask selected;
  final bool isDark;
  final ValueChanged<ModelTask> onSelected;
  final bool includeMediaGeneration;

  const AppleTaskSelector({
    super.key,
    required this.selected,
    required this.isDark,
    required this.onSelected,
    this.includeMediaGeneration = false,
  });

  @override
  Widget build(BuildContext context) {
    final tasks = ModelTask.values.where(
      (task) => task.supportsLocalModel ||
          (includeMediaGeneration && task.isMediaGeneration),
    );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: tasks.map((t) {
        final c = AppleDialogStyle.taskColor(t, isDark);
        final sel = selected == t;
        return ApplePillChip(
          label: t.localizedDisplayName,
          color: c,
          selected: sel,
          isDark: isDark,
          onTap: () {
            if (selected == t) return;
            onSelected(t);
          },
        );
      }).toList(),
    );
  }
}

/// Model provider selector (Wrap form, single choice)
///
/// The values are fixed to [ModelProvider.all], and display names use proper capitalization (OpenAI / DeepSeek / GLM ...).
/// Used for "user-defined remote" and "user-imported local" models, letting the user choose the provider explicitly.
class AppleProviderSelector extends StatelessWidget {
  final String selected;
  final bool isDark;
  final Color accentColor;
  final ValueChanged<String> onSelected;

  const AppleProviderSelector({
    super.key,
    required this.selected,
    required this.isDark,
    required this.accentColor,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final normalized = ModelProvider.normalize(selected);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: ModelProvider.all.map((p) {
        return ApplePillChip(
          label: ModelProvider.displayName(p),
          color: accentColor,
          selected: normalized == p,
          isDark: isDark,
          onTap: () => onSelected(p),
        );
      }).toList(),
    );
  }
}

/// Modality selector (Wrap form, multi-select)
class AppleModalitySelector extends StatelessWidget {
  final Set<Modality> selected;
  final bool isDark;
  final Color accentColor;
  final void Function(Modality m) onToggle;
  final Iterable<Modality>? options;

  const AppleModalitySelector({
    super.key,
    required this.selected,
    required this.isDark,
    required this.accentColor,
    required this.onToggle,
    this.options,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      // decisions is decided automatically by the decision task (ModelTask.decision) and cannot be ticked manually
      children: (options ?? Modality.values.where((m) => m != Modality.decisions)).map((m) {
        final isSel = selected.contains(m);
        return ApplePillChip(
          label: m.localizedDisplayName,
          icon: AppleDialogStyle.modalityIcon[m],
          color: accentColor,
          selected: isSel,
          isDark: isDark,
          onTap: () => onToggle(m),
        );
      }).toList(),
    );
  }
}

/// Capability switch group (stream / toolCall / reasoning)
///
/// Order convention: streaming output -> function calling -> deep thinking.
class AppleCapabilitiesGroup extends StatelessWidget {
  final bool stream;
  final bool toolCall;
  final bool reasoning;
  final bool isDark;
  final ValueChanged<bool>? onStream;
  final ValueChanged<bool> onToolCall;
  final ValueChanged<bool> onReasoning;

  const AppleCapabilitiesGroup({
    super.key,
    required this.stream,
    required this.toolCall,
    required this.reasoning,
    required this.isDark,
    required this.onStream,
    required this.onToolCall,
    required this.onReasoning,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppleDialogStyle.secondaryBg(isDark),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          AppleSwitchRow(
            label: 'importCapabilityStream'.tr,
            value: stream,
            isDark: isDark,
            onChanged: onStream,
          ),
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Container(
              height: 0.5,
              color: AppleDialogStyle.separator(isDark),
            ),
          ),
          AppleSwitchRow(
            label: 'importCapabilityToolCall'.tr,
            value: toolCall,
            isDark: isDark,
            onChanged: onToolCall,
          ),
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Container(
              height: 0.5,
              color: AppleDialogStyle.separator(isDark),
            ),
          ),
          AppleSwitchRow(
            label: 'importCapabilityReasoning'.tr,
            value: reasoning,
            isDark: isDark,
            onChanged: onReasoning,
          ),
        ],
      ),
    );
  }
}
