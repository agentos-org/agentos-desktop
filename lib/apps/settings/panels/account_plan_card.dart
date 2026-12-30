import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/finance/finance_format.dart';
import '../../../services/finance/finance_models.dart';
import '../../../services/finance/money.dart';
import '../controllers/finance_controller.dart';
import '../widgets/account_card_parts.dart';
import '../widgets/settings_card.dart';

/// Whether the UI language is Chinese (decides which plan name the server provided is preferred).
bool get _preferChinese => (Get.locale?.languageCode ?? 'zh') == 'zh';

/// Card with the current plan, its quota and the auto-renew setting.
///
/// Everything that belongs to the subscription lives here: what plan you are on, how much quota is
/// left, and whether it renews on its own. Changing the plan happens on the web.
class AccountPlanCard extends StatelessWidget {
  final FinanceController controller;

  /// Opens the web page to change the plan. Null disables the button.
  final VoidCallback? onChangePlan;

  final ValueChanged<bool> onAutoRenewChanged;

  const AccountPlanCard({
    super.key,
    required this.controller,
    required this.onChangePlan,
    required this.onAutoRenewChanged,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final subscription = controller.subscription;
    final balance = controller.balance;
    final quotaGroups = _quotaGroups();

    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CardCaption(
                icon: Icons.workspace_premium_outlined,
                text: 'acctPlanLabel'.tr,
              ),
              const Spacer(),
              WebLinkButton(
                label: 'acctChangePlan'.tr,
                onPressed: onChangePlan,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            subscription.displayName(preferChinese: _preferChinese) ??
                (subscription.isPaid
                    ? 'acctPlanDefaultName'.tr
                    : 'acctPlanFreeName'.tr),
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: palette.primaryText,
            ),
          ),
          const SizedBox(height: 10),
          _PlanMeta(subscription: subscription),
          if (quotaGroups.isNotEmpty) ...[
            const SettingsCardDivider(),
            _QuotaSection(groups: quotaGroups),
          ],
          if (balance != null &&
              (subscription.isPaid || balance.autoRenew)) ...[
            const SettingsCardDivider(),
            FeatureToggleRow(
              icon: Icons.autorenew,
              title: 'acctAutoRenew'.tr,
              description: subscription.isAdminAssigned
                  ? 'acctAutoRenewAssigned'.tr
                  : 'acctAutoRenewDesc'.tr,
              value: balance.autoRenew,
              busy: controller.autoRenewBusy,
              onChanged:
                  subscription.isAdminAssigned ? null : onAutoRenewChanged,
            ),
          ],
        ],
      ),
    );
  }

  /// Current plan first, then any fallback plans (only returned by older servers), skipping plans
  /// without quota data.
  List<_QuotaGroup> _quotaGroups() {
    final groups = <_QuotaGroup>[];
    final current = controller.currentPlanUsage;
    if (current != null && current.windows.isNotEmpty) {
      groups.add(_QuotaGroup(caption: null, windows: current.windows));
    }
    for (final fallback in controller.fallbackPlanUsages) {
      if (fallback.windows.isEmpty) continue;
      final name = _preferChinese
          ? (fallback.nameZh.isNotEmpty ? fallback.nameZh : fallback.nameEn)
          : (fallback.nameEn.isNotEmpty ? fallback.nameEn : fallback.nameZh);
      groups.add(
        _QuotaGroup(
          caption: name.isEmpty
              ? 'acctQuotaFallback'.tr
              : 'acctQuotaFallbackNamed'.trParams({'name': name}),
          windows: fallback.windows,
        ),
      );
    }
    return groups;
  }
}

/// Status, billing cycle / price and validity of the plan on one wrapped line.
class _PlanMeta extends StatelessWidget {
  final CurrentSubscription subscription;

  const _PlanMeta({required this.subscription});

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final status = subscription.statusAt(DateTime.now());
    final (statusText, statusColor, statusIcon) = switch (status) {
      SubscriptionStatus.active => (
          'acctStatusActive'.tr,
          SettingsPalette.green,
          Icons.check_circle,
        ),
      SubscriptionStatus.pending => (
          'acctStatusPending'.tr,
          SettingsPalette.orange,
          Icons.schedule,
        ),
      SubscriptionStatus.expired => (
          'acctStatusExpired'.tr,
          SettingsPalette.red,
          Icons.error,
        ),
    };

    final metaStyle = TextStyle(fontSize: 13, color: palette.secondaryText);
    final endTime = subscription.endTime;

    return Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        StatusPill(text: statusText, color: statusColor, icon: statusIcon),
        Text(_billingText(), style: metaStyle),
        if (endTime != null)
          Text(
            'acctPlanValidUntil'.trParams({'time': formatDateTimeMinutes(endTime)}),
            style: metaStyle,
          ),
      ],
    );
  }

  String _billingText() {
    if (!subscription.isPaid) return 'acctPlanFreeHint'.tr;
    final price = subscription.priceFen;
    final priceText = price == null || price == 0
        ? 'acctPriceFree'.tr
        : formatYuan(price, compactWhole: true);
    final cycle = switch (subscription.billingCycle) {
      BillingCycle.monthly => 'acctCycleMonthly'.tr,
      BillingCycle.yearly => 'acctCycleYearly'.tr,
      null => null,
    };
    return cycle == null ? priceText : '$cycle · $priceText';
  }
}

class _QuotaGroup {
  final String? caption;
  final List<UsageWindow> windows;

  const _QuotaGroup({required this.caption, required this.windows});
}

class _QuotaSection extends StatelessWidget {
  final List<_QuotaGroup> groups;

  const _QuotaSection({required this.groups});

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'acctQuotaTitle'.tr,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: palette.secondaryText,
          ),
        ),
        for (final group in groups) ...[
          const SizedBox(height: 12),
          if (group.caption != null) ...[
            Text(
              group.caption!,
              style: TextStyle(fontSize: 12, color: palette.tertiaryText),
            ),
            const SizedBox(height: 8),
          ],
          for (var i = 0; i < group.windows.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _QuotaRow(window: group.windows[i], all: group.windows),
          ],
        ],
      ],
    );
  }
}

/// One quota cycle: label, remaining-quota bar, percentage and a hint line below.
///
/// The bar always shows the cycle's own remaining quota. When the 7-day cycle is exhausted the
/// 5-hour row is muted (gray bar and percentage) and explains why it is unavailable, so a full
/// untouched 5-hour bar is not mistaken for usable quota. Otherwise the hint line is the reset time.
class _QuotaRow extends StatelessWidget {
  final UsageWindow window;
  final List<UsageWindow> all;

  const _QuotaRow({required this.window, required this.all});

  static const double _labelWidth = 52;

  Color _tone() => quotaToneForRemaining(window.remainingPercentage);

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final blocked = all.isBlockedBySevenDays(window);
    final tone = blocked ? palette.disabledFill : _tone();
    final exhaustedBadge = all.showsExhaustedBadge(window);
    final resetAt = window.resetAt;
    final hint = blocked
        ? 'acctQuotaBlockedBySevenDays'.tr
        : (resetAt != null && all.showsResetHint(window)
              ? 'acctQuotaResetAt'.trParams({'time': formatDateTimeMinutes(resetAt)})
              : null);
    final label = switch (window.kind) {
      UsageWindowKind.fiveHours => 'acctQuotaWindow5h'.tr,
      UsageWindowKind.sevenDays => 'acctQuotaWindow7d'.tr,
    };

    // The wording and look are shared with the API key bars; the hint about the reset is the plan's.
    Widget percentText = Text(
      quotaRemainingLabel(window.remainingPercentage, exhausted: exhaustedBadge),
      style: quotaRemainingStyle(
        palette,
        exhausted: exhaustedBadge,
        muted: blocked,
      ),
    );
    if (exhaustedBadge) {
      percentText = Tooltip(
        message: 'acctQuotaExhaustedTip'.tr,
        child: percentText,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(
              width: _labelWidth,
              child: Text(
                label,
                style: TextStyle(fontSize: 13, color: palette.secondaryText),
              ),
            ),
            Expanded(
              child: _QuotaBar(
                key: ValueKey('acctQuotaBar_${window.kind.wireName}'),
                fraction: window.remainingPercentage / 100,
                color: tone,
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 110),
              child: Align(alignment: Alignment.centerRight, child: percentText),
            ),
          ],
        ),
        if (hint != null) ...[
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(left: _labelWidth),
            child: Text(
              hint,
              style: TextStyle(fontSize: 12, color: palette.tertiaryText),
            ),
          ),
        ],
      ],
    );
  }
}

/// Horizontal bar whose filled part is the remaining quota.
class _QuotaBar extends StatelessWidget {
  final double fraction;
  final Color color;

  const _QuotaBar({super.key, required this.fraction, required this.color});

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    return Container(
      height: 8,
      decoration: BoxDecoration(
        color: palette.subtleFill,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: fraction.clamp(0.0, 1.0),
          child: Container(
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
      ),
    );
  }
}
