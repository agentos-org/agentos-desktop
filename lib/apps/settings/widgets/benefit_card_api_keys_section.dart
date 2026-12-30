import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/finance/finance_format.dart';
import '../../../services/finance/finance_models.dart';
import '../../../services/finance/money.dart';
import '../../../services/system/notification_service.dart';
import '../controllers/benefit_card_controller.dart';
import '../dialog/benefit_card_api_key_dialog.dart';
import '../dialog/benefit_card_api_key_form_dialog.dart';
import 'account_card_parts.dart';
import 'settings_card.dart';

/// Widest the masked key beside the name of a key may grow before it is cut with an ellipsis, so
/// it can never squeeze the name out of the card. A real one (`aos_mk_******9PYxOs`) is shorter.
const double _maskedMaxWidth = 160;

/// Narrowest the "remaining percent" figure beside the quota bar is made, wide enough for the
/// longest wording ("0% · Used up") so that the bars of keys in different states end at about
/// the same place.
const double _remainingMinWidth = 88;

/// Widest the "last used" time may grow in the lower right of a key before it is cut with an
/// ellipsis, so it never squeezes the "used / total" amounts out.
const double _lastUsedMaxWidth = 200;

/// The "API Keys" part of a benefit card tile: the keys of one card with their quota, and the
/// actions to create, rename, re-quota and delete them.
///
/// Every key is a calm card (one step lighter than the benefit card tile it sits in, never flat
/// white or black) with three layers and nothing else: who it is (name and masked key on one
/// line, plus one "more" menu that holds rename / adjust quota / delete), how much of its quota
/// is left (a hairline bar full until the key is used, with the remaining percent beside it; both
/// colored and worded like the quota rows of a plan) and, under the bar, "Used ¥x / ¥total" on
/// the left and when the key was last used on the right, which is left out for a key that was
/// never used. The creation time is one hover away from the name. The section is expanded by
/// default and can be collapsed. A server without the API key endpoints hides it.
class BenefitCardApiKeysSection extends StatefulWidget {
  final BenefitCardController controller;
  final UserBenefitCard card;

  const BenefitCardApiKeysSection({
    super.key,
    required this.controller,
    required this.card,
  });

  @override
  State<BenefitCardApiKeysSection> createState() =>
      _BenefitCardApiKeysSectionState();
}

class _BenefitCardApiKeysSectionState extends State<BenefitCardApiKeysSection> {
  bool _expanded = true;

  String get _cardId => widget.card.cardId;

  void _notifySaved(String messageKey) {
    NotificationService.instance.success(
      'acctBenefitTitle'.tr,
      messageKey.tr,
    );
  }

  /// Creates a key and shows its full value, which cannot be read again.
  Future<void> _create() async {
    setState(() => _expanded = true);
    final apiKey = await BenefitCardApiKeyFormDialog.showCreate(
      context,
      controller: widget.controller,
      card: widget.card,
    );
    if (apiKey == null || !mounted) return;
    await BenefitCardApiKeyDialog.show(
      context,
      cardName: widget.card.cardName,
      apiKey: apiKey,
    );
  }

  Future<void> _rename(BenefitCardApiKey apiKey) async {
    final saved = await BenefitCardApiKeyFormDialog.showRename(
      context,
      controller: widget.controller,
      card: widget.card,
      apiKey: apiKey,
    );
    if (saved) _notifySaved('acctKeyRenamed');
  }

  Future<void> _adjustQuota(BenefitCardApiKey apiKey) async {
    final saved = await BenefitCardApiKeyFormDialog.showAdjustQuota(
      context,
      controller: widget.controller,
      card: widget.card,
      apiKey: apiKey,
    );
    if (saved) _notifySaved('acctKeyQuotaUpdated');
  }

  Future<void> _delete(BenefitCardApiKey apiKey) async {
    final deleted = await BenefitCardApiKeyFormDialog.showDelete(
      context,
      controller: widget.controller,
      card: widget.card,
      apiKey: apiKey,
    );
    if (deleted) _notifySaved('acctKeyDeleted');
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.controller.apiKeysOf(_cardId);
    if (state != null && state.unsupported) return const SizedBox.shrink();

    final palette = SettingsPalette.of(context);

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CardSectionToggle(
                key: Key('benefitKeysToggle-$_cardId'),
                title: 'API Keys',
                expanded: _expanded,
                onTap: () => setState(() => _expanded = !_expanded),
              ),
              const Spacer(),
              CardLinkButton(
                key: Key('benefitKeyCreate-$_cardId'),
                label: 'create'.tr,
                icon: Icons.add,
                iconAlignment: IconAlignment.start,
                onPressed: _create,
              ),
            ],
          ),
          if (_expanded) ...[
            const SizedBox(height: 6),
            _buildBody(palette, state),
          ],
        ],
      ),
    );
  }

  Widget _buildBody(SettingsPalette palette, BenefitCardApiKeysState? state) {
    final keys = state?.keys ?? const <BenefitCardApiKey>[];
    final loading = state == null || state.loading;
    final error = state?.error;

    Widget failure() => CardInlineError(
      key: Key('benefitKeysError-$_cardId'),
      message: 'acctKeyLoadFailed'.tr,
      detail: error,
      busy: loading,
      onRetry: () => widget.controller.loadApiKeys(_cardId),
    );

    if (keys.isEmpty) {
      if (error != null) return failure();
      if (loading) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Text(
                'acctKeyLoading'.tr,
                style: TextStyle(fontSize: 12, color: palette.tertiaryText),
              ),
            ],
          ),
        );
      }
      return const _EmptyKeys();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < keys.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _ApiKeyRow(
            key: ValueKey('benefitKey-${keys[i].id}'),
            apiKey: keys[i],
            onRename: () => _rename(keys[i]),
            onAdjustQuota: () => _adjustQuota(keys[i]),
            onDelete: () => _delete(keys[i]),
          ),
        ],
        // A reload failed but the last list is still shown: say so without hiding it.
        if (error != null) ...[const SizedBox(height: 8), failure()],
      ],
    );
  }
}

/// Shown instead of the list while a card has no API key.
class _EmptyKeys extends StatelessWidget {
  const _EmptyKeys();

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 18),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.insetCard,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        'acctKeyEmpty'.tr,
        style: TextStyle(fontSize: 12.5, color: palette.tertiaryText),
      ),
    );
  }
}

/// One API key as a calm card: name and masked key on one line with a "more" menu at its end, the
/// quota bar (what is left of it) with the remaining percent beside it, both colored and worded
/// like a plan's, and under the bar "Used ¥x / ¥total" on the left with when the key was last used
/// on the right, if it ever was.
class _ApiKeyRow extends StatelessWidget {
  final BenefitCardApiKey apiKey;
  final VoidCallback onRename;
  final VoidCallback onAdjustQuota;
  final VoidCallback onDelete;

  const _ApiKeyRow({
    super.key,
    required this.apiKey,
    required this.onRename,
    required this.onAdjustQuota,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final masked = apiKey.maskedApiKey;
    final createdAt = apiKey.createdAt;
    final lastUsedAt = apiKey.isUntouched ? null : apiKey.lastUsedAt;

    // What is left, in percent, worded and styled exactly like the quota rows of a plan: "xx%
    // left" in plain text, and a bold red "0% · Used up" once nothing is left (used up, overspent
    // or no quota at all). The bar fills with it and takes its color from it. No hover hint: the
    // plan's one is about a quota that resets, which a key's does not.
    final remainingPercent = apiKey.remainingPercentage;
    final exhausted = remainingPercent <= 0;
    final remainingText = Text(
      quotaRemainingLabel(remainingPercent, exhausted: exhausted),
      key: Key('benefitKeyRemaining-${apiKey.id}'),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: quotaRemainingStyle(palette, exhausted: exhausted).copyWith(
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    // "Used ¥x / ¥total": the spent amount stands out, the label and the total stay quiet.
    final used = formatYuan(
      apiKey.usedFen,
      maxFractionDigits: detailMaxFractionDigits,
    );
    final usedExact = formatYuan(apiKey.usedFen);
    final total = formatYuan(apiKey.totalFen);
    final quietStyle = TextStyle(
      fontSize: 13,
      color: palette.tertiaryText,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget usageText = Text.rich(
      TextSpan(
        style: quietStyle,
        children: [
          TextSpan(text: '${'acctKeyUsed'.tr} '),
          TextSpan(
            text: used,
            style: quietStyle.copyWith(
              fontWeight: FontWeight.w500,
              color: palette.primaryText,
            ),
          ),
          TextSpan(text: ' / $total'),
        ],
      ),
      key: Key('benefitKeyUsage-${apiKey.id}'),
      maxLines: 1,
      softWrap: false,
    );
    // The spent amount is rounded for the card; the exact figure is one hover away.
    if (used != usedExact) {
      usageText = Tooltip(message: '$usedExact / $total', child: usageText);
    }

    // Who the key is: the name with the masked key beside it on the same baseline. The masked key
    // is capped so that it never squeezes the name out, and the name takes all the rest.
    Widget identity = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Flexible(
          child: Text(
            apiKey.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: palette.primaryText,
            ),
          ),
        ),
        if (masked != null) ...[
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maskedMaxWidth),
            child: Text(
              masked,
              key: Key('benefitKeyMasked-${apiKey.id}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                color: palette.tertiaryText,
              ),
            ),
          ),
        ],
      ],
    );
    // The creation time is one hover away from the identity, as the "last used" time is left out
    // for a key that was never used.
    if (createdAt != null) {
      identity = Tooltip(
        message: 'acctKeyCreatedAt'.trParams({
          'time': formatDateTimeMinutes(createdAt),
        }),
        child: identity,
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 8, 10, 14),
      decoration: BoxDecoration(
        color: palette.insetCard,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Align(alignment: Alignment.centerLeft, child: identity),
              ),
              const SizedBox(width: 8),
              _KeyMenu(
                apiKey: apiKey,
                onRename: onRename,
                onAdjustQuota: onAdjustQuota,
                onDelete: onDelete,
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Lines up with the visual right edge of the menu icon above.
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The bar is what is left, like the quota bars of a plan: full for a key that was
                // never used, with the same colors for the same share left.
                Row(
                  children: [
                    Expanded(
                      child: _UsageBar(
                        key: Key('benefitKeyBar-${apiKey.id}'),
                        fraction: remainingPercent / 100,
                        color: quotaToneForRemaining(remainingPercent),
                      ),
                    ),
                    const SizedBox(width: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: _remainingMinWidth,
                      ),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: remainingText,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                // Used / total at the lower left, shrunk rather than cut when the card is narrow;
                // when the key was last used at the lower right.
                Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: usageText,
                      ),
                    ),
                    if (lastUsedAt != null) ...[
                      const SizedBox(width: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: _lastUsedMaxWidth,
                        ),
                        child: Text(
                          'acctKeyLastUsedAt'.trParams({
                            'time': formatDateTimeMinutes(lastUsedAt),
                          }),
                          key: Key('benefitKeyLastUsed-${apiKey.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.tertiaryText,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What the "more" menu of a key offers.
enum _KeyAction { rename, quota, delete }

/// The single "more" button of a key, which holds every action instead of a row of icons.
class _KeyMenu extends StatelessWidget {
  final BenefitCardApiKey apiKey;
  final VoidCallback onRename;
  final VoidCallback onAdjustQuota;
  final VoidCallback onDelete;

  const _KeyMenu({
    required this.apiKey,
    required this.onRename,
    required this.onAdjustQuota,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);

    PopupMenuItem<_KeyAction> item(
      _KeyAction action,
      String keyName,
      IconData icon,
      String label, {
      Color? color,
    }) {
      return PopupMenuItem<_KeyAction>(
        key: Key('$keyName-${apiKey.id}'),
        value: action,
        height: 40,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color ?? palette.secondaryText),
            const SizedBox(width: 10),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: color ?? palette.primaryText,
              ),
            ),
          ],
        ),
      );
    }

    return PopupMenuButton<_KeyAction>(
      key: Key('benefitKeyMenu-${apiKey.id}'),
      tooltip: 'acctKeyMore'.tr,
      position: PopupMenuPosition.under,
      color: palette.card,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        fixedSize: const Size(28, 28),
        minimumSize: const Size(28, 28),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(Icons.more_horiz, size: 18, color: palette.secondaryText),
      onSelected: (action) {
        switch (action) {
          case _KeyAction.rename:
            onRename();
          case _KeyAction.quota:
            onAdjustQuota();
          case _KeyAction.delete:
            onDelete();
        }
      },
      itemBuilder: (_) => [
        item(
          _KeyAction.rename,
          'benefitKeyRename',
          Icons.edit_outlined,
          'acctKeyRename'.tr,
        ),
        item(
          _KeyAction.quota,
          'benefitKeyQuota',
          Icons.tune,
          'acctKeyAdjustQuota'.tr,
        ),
        const PopupMenuDivider(height: 8),
        item(
          _KeyAction.delete,
          'benefitKeyDelete',
          Icons.delete_outline,
          'delete'.tr,
          color: SettingsPalette.red,
        ),
      ],
    );
  }
}

/// Horizontal hairline whose filled part is the share of the quota that is left.
class _UsageBar extends StatelessWidget {
  final double fraction;
  final Color color;

  const _UsageBar({super.key, required this.fraction, required this.color});

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    return Container(
      height: 4,
      decoration: BoxDecoration(
        color: palette.subtleFill,
        borderRadius: BorderRadius.circular(2),
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: fraction.clamp(0.0, 1.0),
          child: Container(
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }
}
