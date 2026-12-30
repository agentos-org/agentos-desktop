import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'apple_dialog_widgets.dart';
import 'model_group_widgets.dart' show modelLabelOverflows;

/// A form menu that opens outside its button and scrolls within the available
/// space on that side. Single-option fields use the same keyboard and mouse UI.
class ModelFormDropdown<T extends Object> extends StatelessWidget {
  const ModelFormDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.itemLabel,
    required this.onSelected,
    required this.placeholder,
    this.selectedLabel,
    this.itemDetail,
    this.trailing,
  });

  final String label;
  final T? value;
  final List<T> options;
  final String Function(T) itemLabel;
  final String Function(T)? selectedLabel;
  final String Function(T)? itemDetail;
  final ValueChanged<T> onSelected;
  final String placeholder;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final valueStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      color: AppleDialogStyle.labelColor(dark),
    );
    final button = Builder(
      builder: (buttonContext) => OutlinedButton(
        style: OutlinedButton.styleFrom(
          alignment: Alignment.centerLeft,
          padding: EdgeInsets.zero,
          minimumSize: const Size(0, 40),
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: AppleDialogStyle.labelColor(dark),
          backgroundColor: AppleDialogStyle.secondaryBg(dark),
          side: BorderSide.none,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        onPressed: options.isEmpty
            ? null
            : () async {
                final overlay =
                    Navigator.of(
                          context,
                          rootNavigator: true,
                        ).overlay!.context.findRenderObject()
                        as RenderBox;
                final button = buttonContext.findRenderObject() as RenderBox;
                final anchor =
                    button.localToGlobal(Offset.zero, ancestor: overlay) &
                    button.size;
                final safe = MediaQuery.paddingOf(context);
                final above = math.max(0.0, anchor.top - safe.top - 12);
                final below = math.max(
                  0.0,
                  overlay.size.height - safe.bottom - anchor.bottom - 12,
                );
                final height = itemDetail == null ? 44.0 : 54.0;
                final desired = options.length * height;
                final down = below >= desired || below >= above;
                final maxHeight = math.min(desired, down ? below : above);
                final top = down
                    ? anchor.bottom + 4
                    : anchor.top - maxHeight - 4;
                final preferredWidth = itemDetail != null && options.length > 1
                    ? 270.0
                    : 216.0;
                final width = math.min(
                  overlay.size.width - 24,
                  math.max(anchor.width, preferredWidth),
                );
                final left = anchor.left
                    .clamp(8.0, math.max(8.0, overlay.size.width - width - 8))
                    .toDouble();
                final selected = await showMenu<T>(
                  context: context,
                  useRootNavigator: true,
                  semanticLabel: label,
                  elevation: 3,
                  shadowColor: Colors.black.withValues(alpha: dark ? 0.5 : 0.2),
                  color: AppleDialogStyle.bgColor(dark),
                  surfaceTintColor: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: AppleDialogStyle.separator(dark)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  menuPadding: EdgeInsets.zero,
                  constraints: BoxConstraints.tightFor(width: width)
                      .copyWith(maxHeight: maxHeight),
                  position: RelativeRect.fromLTRB(
                    left,
                    top,
                    overlay.size.width - left - width,
                    0,
                  ),
                  items: [
                    for (final option in options)
                      PopupMenuItem<T>(
                        value: option,
                        height: height,
                        padding: EdgeInsets.zero,
                        child: _DropdownRow(
                          label: itemLabel(option),
                          detail: itemDetail?.call(option),
                          style: valueStyle,
                          icon: option == value ? Icons.check : null,
                          iconColor: AppleDialogStyle.accent(dark),
                          height: height,
                        ),
                      ),
                  ],
                );
                if (selected != null && context.mounted) onSelected(selected);
              },
        child: _DropdownRow(
          label: value == null
              ? placeholder
              : (selectedLabel ?? itemLabel)(value!),
          fullLabel: value == null ? null : itemLabel(value!),
          style: valueStyle,
          icon: Icons.expand_more,
          iconColor: AppleDialogStyle.secondaryLabel(dark),
          height: 40,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: AppleDialogStyle.fieldLabel(dark)),
        const SizedBox(height: 6),
        if (trailing case final action?)
          Row(
            children: [
              Expanded(child: button),
              const SizedBox(width: 4),
              action,
            ],
          )
        else
          button,
      ],
    );
  }
}

/// Owns the whole hover target, including the padding and trailing icon.
class _DropdownRow extends StatelessWidget {
  const _DropdownRow({
    required this.label,
    required this.style,
    required this.height,
    required this.icon,
    required this.iconColor,
    this.fullLabel,
    this.detail,
  });

  final String label;
  final String? fullLabel;
  final String? detail;
  final TextStyle style;
  final double height;
  final IconData? icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    const padding = EdgeInsets.symmetric(horizontal: 12, vertical: 6);
    const iconSize = 16.0;
    const gap = 6.0;
    final detailStyle = TextStyle(
      fontSize: 12,
      color: AppleDialogStyle.secondaryLabel(
        Theme.of(context).brightness == Brightness.dark,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final textWidth = math.max(
          0.0,
          constraints.maxWidth -
              padding.horizontal -
              (icon == null ? 0 : iconSize + gap),
        );
        final name = fullLabel ?? label;
        final needsTip =
            name != label ||
            modelLabelOverflows(context, label, style, textWidth) ||
            (detail != null &&
                modelLabelOverflows(context, detail!, detailStyle, textWidth));
        final row = Container(
          constraints: BoxConstraints(minHeight: height),
          padding: padding,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: style,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (detail != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        detail!,
                        style: detailStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (icon != null) ...[
                const SizedBox(width: gap),
                Icon(icon, size: iconSize, color: iconColor),
              ],
            ],
          ),
        );
        if (!needsTip) return row;
        return Tooltip(
          message: detail == null ? name : '$name\n$detail',
          waitDuration: const Duration(milliseconds: 450),
          child: row,
        );
      },
    );
  }
}
