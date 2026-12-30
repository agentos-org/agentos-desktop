import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/finance/finance_format.dart';
import '../../../services/finance/money.dart';
import 'settings_card.dart';
import 'settings_switch.dart';

/// Small caption with a leading icon, used as the heading of a card.
class CardCaption extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color accent;

  const CardCaption({
    super.key,
    required this.icon,
    required this.text,
    this.accent = SettingsPalette.blue,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: accent),
        const SizedBox(width: 6),
        Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: palette.secondaryText,
          ),
        ),
      ],
    );
  }
}

/// Icon of every link that leaves the app for the web console (the arrow pointing out of a box).
const IconData webLinkIcon = Icons.open_in_new;

/// Button that leads to the web console. The trailing arrow tells the user it leaves the app.
///
/// All web links of the account page share this one outlined style, so "Change plan", "Top up"
/// and the "Details" entries look the same.
class WebLinkButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final Color accent;

  const WebLinkButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.accent = SettingsPalette.blue,
  });

  @override
  Widget build(BuildContext context) {
    final button = OutlinedButton.icon(
      onPressed: onPressed,
      icon: const Icon(webLinkIcon, size: 14),
      iconAlignment: IconAlignment.end,
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: accent,
        side: BorderSide(color: accent.withValues(alpha: 0.45)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        minimumSize: Size.zero,
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );

    return Tooltip(message: 'acctOpenInBrowser'.tr, child: button);
  }
}

/// Icon-only variant of [WebLinkButton]: the same [webLinkIcon] and accent, for places too small
/// for a label. The [tooltip] says where the link goes.
class WebLinkIconButton extends StatelessWidget {
  final String tooltip;
  final VoidCallback? onPressed;
  final Color accent;

  const WebLinkIconButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    this.accent = SettingsPalette.blue,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
      icon: Icon(webLinkIcon, size: 18, color: accent),
    );
  }
}

/// A setting row: icon, title with optional trailing widget, description and a switch.
class FeatureToggleRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;

  /// Shown next to the title (for example the strategy chip).
  final Widget? titleTrailing;
  final bool value;

  /// Null disables the switch.
  final ValueChanged<bool>? onChanged;

  /// Replaces the switch with a spinner while a request is running.
  final bool busy;
  final Color accent;

  const FeatureToggleRow({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
    this.titleTrailing,
    this.busy = false,
    this.accent = SettingsPalette.blue,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(icon, size: 20, color: accent),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: palette.primaryText,
                    ),
                  ),
                  if (titleTrailing != null) titleTrailing!,
                ],
              ),
              const SizedBox(height: 3),
              Text(
                description,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: palette.tertiaryText,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        if (busy)
          const SizedBox(
            width: SettingsSwitch.width,
            height: SettingsSwitch.height,
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else
          SettingsSwitch(
            value: value,
            onChanged: onChanged,
            activeTrackColor: SettingsPalette.green,
          ),
      ],
    );
  }
}

/// Small rounded label, e.g. the subscription status or the pay-as-you-go strategy.
class StatusPill extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  final VoidCallback? onTap;

  const StatusPill({
    super.key,
    required this.text,
    required this.color,
    this.icon,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 2),
            Icon(Icons.expand_more, size: 14, color: color),
          ],
        ],
      ),
    );
    if (onTap == null) return content;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: content),
    );
  }
}

/// One money amount under a small label, shown with two decimals on overview cards.
///
/// The server reports money with many decimals; the exact value stays available in the tooltip.
/// The detail lists show at most [detailMaxFractionDigits] fraction digits.
class AmountTile extends StatelessWidget {
  final String label;

  /// Amount in fen as sent by the server; null shows a dash.
  final String? fen;

  /// Color of the amount; defaults to the primary text color.
  final Color? valueColor;

  const AmountTile({
    super.key,
    required this.label,
    required this.fen,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final value = formatYuan(fen, maxFractionDigits: 2);
    final exact = formatYuan(fen);

    Widget amount = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        value,
        maxLines: 1,
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: valueColor ?? palette.primaryText,
        ),
      ),
    );
    if (exact != value) {
      amount = Tooltip(message: exact, child: amount);
    }

    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 12, color: palette.tertiaryText),
          ),
          const SizedBox(height: 4),
          amount,
        ],
      ),
    );
  }
}

/// A failure message with a retry button; the retry is disabled while [busy].
class CardInlineError extends StatelessWidget {
  final String message;
  final String? detail;
  final bool busy;
  final VoidCallback onRetry;

  const CardInlineError({
    super.key,
    required this.message,
    required this.busy,
    required this.onRetry,
    this.detail,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                message,
                style: TextStyle(fontSize: 13, color: palette.secondaryText),
              ),
              if (detail != null && detail!.isNotEmpty)
                Text(
                  detail!,
                  style: TextStyle(fontSize: 12, color: palette.tertiaryText),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        CardLinkButton(label: 'retry'.tr, onPressed: busy ? null : onRetry),
      ],
    );
  }
}

/// Color of a quota bar for the share of the quota that is left, in percent: red below 20, orange
/// below 50 and green otherwise. The quota rows of a plan and the bars of the API keys share it.
Color quotaToneForRemaining(double remainingPercent) {
  if (remainingPercent < 20) return SettingsPalette.red;
  if (remainingPercent < 50) return SettingsPalette.orange;
  return SettingsPalette.green;
}

/// What stands beside a quota bar: "22.78% left" while some quota is left and "0% · Used up" once
/// [exhausted]. The quota rows of a plan and the bars of the API keys share it.
String quotaRemainingLabel(double remainingPercent, {required bool exhausted}) {
  final percent = formatPercentValue(remainingPercent);
  if (exhausted) return '$percent% · ${'acctQuotaExhausted'.tr}';
  return 'acctQuotaRemaining'.trParams({'percent': percent});
}

/// Style of [quotaRemainingLabel]: plain text, or bold red once [exhausted]. [muted] grays out
/// the plain text for a quota that cannot be used at the moment (a plan's 5-hour cycle while the
/// 7-day one is used up). The text never takes the color of the bar, only the bar does.
TextStyle quotaRemainingStyle(
  SettingsPalette palette, {
  required bool exhausted,
  bool muted = false,
}) {
  if (exhausted) {
    return const TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: SettingsPalette.red,
    );
  }
  return TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
    color: muted ? palette.tertiaryText : palette.primaryText,
  );
}

/// Header of a collapsible section inside a card tile: a chevron (right while collapsed, down while
/// open) and the title. Shared by the sections of a benefit card (models, API keys) so that they
/// look and sit alike; the open / closed state is told by the chevron alone.
class CardSectionToggle extends StatelessWidget {
  final String title;
  final bool expanded;
  final VoidCallback onTap;

  const CardSectionToggle({
    super.key,
    required this.title,
    required this.expanded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                expanded ? Icons.expand_more : Icons.chevron_right,
                size: 18,
                color: palette.secondaryText,
              ),
              const SizedBox(width: 2),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: palette.primaryText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact text button in the blue accent used for the actions inside the card.
class CardLinkButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;

  /// Leading icon, if any.
  final IconData? icon;

  /// Which side of the label the [icon] is on.
  final IconAlignment iconAlignment;

  /// Replaces the label with a spinner while a request is running.
  final bool busy;

  const CardLinkButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.iconAlignment = IconAlignment.end,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final style = TextButton.styleFrom(
      foregroundColor: SettingsPalette.blue,
      minimumSize: Size.zero,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    );

    if (busy) {
      return TextButton(
        onPressed: null,
        style: style,
        child: const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (icon == null) {
      return TextButton(onPressed: onPressed, style: style, child: Text(label));
    }
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      iconAlignment: iconAlignment,
      label: Text(label),
      style: style,
    );
  }
}
