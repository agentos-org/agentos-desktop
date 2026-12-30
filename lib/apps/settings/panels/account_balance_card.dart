import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/finance/finance_models.dart';
import '../../../services/finance/money.dart';
import '../controllers/finance_controller.dart';
import '../widgets/account_card_parts.dart';
import '../widgets/pay_as_you_go_text.dart';
import '../widgets/settings_card.dart';

/// Card with the balance, what has been spent and how spending beyond the plan is billed.
///
/// Everything that touches money lives here: the balance (top-up happens on the web), the spending
/// summary (its detail list is on the web as well), and the pay-as-you-go switch that decides how
/// the balance is used.
class AccountBalanceCard extends StatelessWidget {
  final FinanceController controller;

  /// Opens the web page to top up. Null disables the button.
  final VoidCallback? onRecharge;

  /// Opens the web page with the spending detail list.
  final VoidCallback onOpenUsageDetails;

  /// Called when the pay-as-you-go switch is flipped.
  final ValueChanged<bool> onPayAsYouGoChanged;

  /// Called when the strategy pill is tapped to pick another strategy.
  final VoidCallback onPayAsYouGoStrategyTap;

  const AccountBalanceCard({
    super.key,
    required this.controller,
    required this.onRecharge,
    required this.onOpenUsageDetails,
    required this.onPayAsYouGoChanged,
    required this.onPayAsYouGoStrategyTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final balance = controller.balance;
    final policy = controller.payAsYouGo;

    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CardCaption(
                icon: Icons.account_balance_wallet_outlined,
                text: 'acctBalanceLabel'.tr,
              ),
              const Spacer(),
              WebLinkButton(label: 'acctRecharge'.tr, onPressed: onRecharge),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            balance == null ? '—' : formatYuan(balance.balanceFen),
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.bold,
              color: palette.primaryText,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (balance != null && balance.giftBalanceFen > 0)
                StatusPill(
                  text: 'acctBalanceGift'.trParams({
                    'amount': formatYuan(balance.giftBalanceFen),
                  }),
                  color: SettingsPalette.green,
                  icon: Icons.card_giftcard,
                ),
              Text(
                'acctBalanceHint'.tr,
                style: TextStyle(fontSize: 12, color: palette.tertiaryText),
              ),
            ],
          ),
          const SettingsCardDivider(),
          _SpendingSection(
            controller: controller,
            onOpenDetails: onOpenUsageDetails,
          ),
          if (policy != null) ...[
            const SettingsCardDivider(),
            _buildPayAsYouGo(policy),
          ],
        ],
      ),
    );
  }

  Widget _buildPayAsYouGo(PayAsYouGoPolicy policy) {
    final strategy = policy.strategy;
    final enabled = strategy.isEnabled;

    final String description;
    if (!policy.available) {
      description = 'acctPaygUnavailable'.tr;
    } else if (!enabled) {
      description = 'acctPaygOffDesc'.tr;
    } else {
      description = 'acctPaygStatusDesc'.trParams({
        'status': policy.active
            ? 'acctPaygStatusOn'.tr
            : 'acctPaygStatusArmed'.tr,
        'desc': payAsYouGoStrategyDescription(strategy),
      });
    }

    return FeatureToggleRow(
      icon: Icons.speed,
      title: 'acctPayAsYouGo'.tr,
      titleTrailing: enabled
          ? StatusPill(
              text: payAsYouGoStrategyName(strategy),
              color: payAsYouGoStrategyColor(strategy),
              onTap: policy.available && !controller.payAsYouGoBusy
                  ? onPayAsYouGoStrategyTap
                  : null,
            )
          : null,
      description: description,
      value: enabled,
      busy: controller.payAsYouGoBusy,
      onChanged: policy.available ? onPayAsYouGoChanged : null,
    );
  }
}

/// Today / last 7 days / pending amounts with the web link to the detail list.
class _SpendingSection extends StatelessWidget {
  final FinanceController controller;
  final VoidCallback onOpenDetails;

  const _SpendingSection({
    required this.controller,
    required this.onOpenDetails,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final summary = controller.usageSummary;
    final balance = controller.balance;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'acctUsageTitle'.tr,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: palette.secondaryText,
              ),
            ),
            const Spacer(),
            WebLinkButton(
              key: const Key('balanceUsageDetails'),
              label: 'acctUsageDetail'.tr,
              onPressed: onOpenDetails,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AmountTile(
                label: 'acctUsageToday'.tr,
                fen: summary?.todayFen,
              ),
            ),
            Expanded(
              child: AmountTile(
                label: 'acctUsage7d'.tr,
                fen: summary?.recent7DaysFen,
              ),
            ),
            Expanded(
              child: AmountTile(
                label: 'acctUsagePending'.tr,
                fen: balance?.pendingFen,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
