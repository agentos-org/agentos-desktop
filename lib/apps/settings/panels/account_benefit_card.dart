import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/finance/benefit_card_base_url.dart';
import '../../../services/finance/finance_models.dart';
import '../controllers/benefit_card_controller.dart';
import '../widgets/account_card_parts.dart';
import '../widgets/benefit_card_api_keys_section.dart';
import '../widgets/settings_card.dart';

/// Card with the user's benefit cards and what they saved.
///
/// Shows today / this week / this month savings, the web link to the savings detail list, and one
/// tile per card with its BaseUrl, the models it offers and its API keys (which are managed in
/// place, see [BenefitCardApiKeysSection]).
class AccountBenefitCard extends StatelessWidget {
  final BenefitCardController controller;

  /// Server the user is logged in to; the BaseUrl of a card sent as a relative path is resolved
  /// against it.
  final String? serverAddress;

  /// Opens the web page with the savings detail list.
  final VoidCallback onOpenSavingsDetails;

  /// Reloads the cards and the savings after a failure.
  final VoidCallback onRetry;

  /// Called with the resolved BaseUrl when its copy button is pressed.
  final ValueChanged<String> onCopyBaseUrl;

  /// Called with the model name, without the vendor, when a model of a card is tapped.
  final ValueChanged<String> onCopyModelName;

  const AccountBenefitCard({
    super.key,
    required this.controller,
    required this.serverAddress,
    required this.onOpenSavingsDetails,
    required this.onRetry,
    required this.onCopyBaseUrl,
    required this.onCopyModelName,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final savings = controller.savings;
    final cardsError = controller.cardsError;

    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CardCaption(
                icon: Icons.card_membership_outlined,
                text: 'acctBenefitTitle'.tr,
              ),
              const Spacer(),
              WebLinkButton(
                key: const Key('benefitSavingsDetails'),
                label: 'acctSavingsDetail'.tr,
                onPressed: onOpenSavingsDetails,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AmountTile(
                  label: 'acctBenefitSavedToday'.tr,
                  fen: savings?.todayFen,
                  valueColor: SettingsPalette.green,
                ),
              ),
              Expanded(
                child: AmountTile(
                  label: 'acctBenefitSavedWeek'.tr,
                  fen: savings?.weekFen,
                  valueColor: SettingsPalette.green,
                ),
              ),
              Expanded(
                child: AmountTile(
                  label: 'acctBenefitSavedMonth'.tr,
                  fen: savings?.monthFen,
                  valueColor: SettingsPalette.green,
                ),
              ),
            ],
          ),
          if (controller.savingsFailed) ...[
            const SizedBox(height: 8),
            CardInlineError(
              message: 'acctBenefitSavingsFailed'.tr,
              busy: controller.isLoading,
              onRetry: onRetry,
            ),
          ],
          if (cardsError != null) ...[
            const SettingsCardDivider(),
            CardInlineError(
              message: 'acctBenefitLoadFailed'.tr,
              detail: cardsError,
              busy: controller.isLoading,
              onRetry: onRetry,
            ),
          ],
          if (controller.cards.isNotEmpty) ...[
            const SettingsCardDivider(),
            for (var i = 0; i < controller.cards.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _BenefitCardTile(
                key: ValueKey('benefitCard-${controller.cards[i].cardId}'),
                card: controller.cards[i],
                controller: controller,
                baseUrl: resolveBenefitCardBaseUrl(
                  controller.cards[i].baseUrl,
                  serverAddress,
                ),
                onCopyBaseUrl: onCopyBaseUrl,
                onCopyModelName: onCopyModelName,
              ),
            ],
          ],
          if (controller.cards.isEmpty && cardsError == null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'acctBenefitEmpty'.tr,
                style: TextStyle(fontSize: 12, color: palette.tertiaryText),
              ),
            ),
        ],
      ),
    );
  }
}

/// One benefit card: name, BaseUrl, (expandable) models and, for an enabled card, its API keys.
class _BenefitCardTile extends StatefulWidget {
  final UserBenefitCard card;
  final BenefitCardController controller;

  /// Resolved BaseUrl, or null when it cannot be determined.
  final String? baseUrl;
  final ValueChanged<String> onCopyBaseUrl;
  final ValueChanged<String> onCopyModelName;

  const _BenefitCardTile({
    super.key,
    required this.card,
    required this.controller,
    required this.baseUrl,
    required this.onCopyBaseUrl,
    required this.onCopyModelName,
  });

  @override
  State<_BenefitCardTile> createState() => _BenefitCardTileState();
}

class _BenefitCardTileState extends State<_BenefitCardTile> {
  bool _modelsExpanded = false;

  void _toggleModels() {
    setState(() => _modelsExpanded = !_modelsExpanded);
    if (_modelsExpanded) widget.controller.loadModels(widget.card.cardId);
  }

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final card = widget.card;
    final baseUrl = widget.baseUrl;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: palette.subtleFill,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                card.cardName,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: palette.primaryText,
                ),
              ),
              if (!card.enabled)
                StatusPill(
                  text: 'acctBenefitDisabled'.tr,
                  color: SettingsPalette.orange,
                ),
            ],
          ),
          if (baseUrl != null)
            _InfoRow(
              label: 'BaseUrl',
              value: baseUrl,
              action: IconButton(
                key: Key('benefitCopyBaseUrl-${card.cardId}'),
                tooltip: 'acctBenefitCopyBaseUrl'.tr,
                visualDensity: VisualDensity.compact,
                onPressed: () => widget.onCopyBaseUrl(baseUrl),
                icon: Icon(
                  Icons.copy_rounded,
                  size: 16,
                  color: palette.secondaryText,
                ),
              ),
            ),
          // Same header as the API keys below it; the models are only fetched once it is opened.
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: CardSectionToggle(
              key: Key('benefitModels-${card.cardId}'),
              title: 'acctBenefitModels'.tr,
              expanded: _modelsExpanded,
              onTap: _toggleModels,
            ),
          ),
          if (_modelsExpanded) ...[
            const SizedBox(height: 6),
            _buildModels(palette),
          ],
          if (card.enabled)
            BenefitCardApiKeysSection(
              key: Key('benefitKeys-${card.cardId}'),
              controller: widget.controller,
              card: card,
            ),
        ],
      ),
    );
  }

  Widget _buildModels(SettingsPalette palette) {
    final state = widget.controller.modelsOf(widget.card.cardId);
    final models = state?.models ?? const <BenefitCardModel>[];
    final loading = state == null || state.loading;
    final error = state?.error;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (models.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final model in models)
                _ModelChip(model: model, onCopy: widget.onCopyModelName),
            ],
          )
        else if (loading)
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Text(
                'acctBenefitModelsLoading'.tr,
                style: TextStyle(fontSize: 12, color: palette.tertiaryText),
              ),
            ],
          )
        else if (error == null)
          Text(
            'acctBenefitModelsEmpty'.tr,
            style: TextStyle(fontSize: 12, color: palette.tertiaryText),
          ),
        if (error != null)
          CardInlineError(
            message: 'acctBenefitModelsFailed'.tr,
            detail: error,
            busy: loading,
            onRetry: () => widget.controller.loadModels(widget.card.cardId),
          ),
      ],
    );
  }
}

/// One model of a card as a pill showing `vendor · model name`. Tapping it copies the model name
/// alone, without the vendor; a model without a name has nothing to copy and is not tappable.
/// There is no hover hint: the pill is the whole interface.
class _ModelChip extends StatelessWidget {
  final BenefitCardModel model;

  /// Called with the model name (no vendor) when the chip is tapped.
  final ValueChanged<String> onCopy;

  const _ModelChip({required this.model, required this.onCopy});

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final name = model.modelName.trim();

    // Material + InkWell instead of a decorated Container, which would paint over the ripple.
    return Material(
      color: palette.card,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: name.isEmpty ? null : () => onCopy(name),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Text(
            model.displayName,
            style: TextStyle(fontSize: 12, color: palette.secondaryText),
          ),
        ),
      ),
    );
  }
}

/// `label  value  [action]` line inside a card tile.
class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final Widget? action;

  const _InfoRow({required this.label, required this.value, this.action});

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: palette.tertiaryText),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: palette.primaryText),
            ),
          ),
          if (action != null) action!,
        ],
      ),
    );
  }
}
