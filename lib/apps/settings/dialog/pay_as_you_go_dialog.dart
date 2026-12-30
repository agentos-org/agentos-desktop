import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/finance/finance_models.dart';
import '../controllers/finance_controller.dart';
import '../widgets/pay_as_you_go_text.dart';
import '../widgets/settings_card.dart';

/// Dialog to pick a pay-as-you-go strategy, or to confirm turning the feature off.
///
/// It applies the change itself (so it can stay open and show the error when the server refuses)
/// and pops `true` once the change was saved.
class PayAsYouGoDialog extends StatefulWidget {
  final FinanceController controller;

  /// Preselected strategy. [PayAsYouGoStrategy.off] shows the "turn off" confirmation instead.
  final PayAsYouGoStrategy initial;

  const PayAsYouGoDialog({
    super.key,
    required this.controller,
    required this.initial,
  });

  /// Returns true when the setting was changed.
  static Future<bool> show(
    BuildContext context, {
    required FinanceController controller,
    required PayAsYouGoStrategy initial,
  }) async {
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PayAsYouGoDialog(controller: controller, initial: initial),
    );
    return changed ?? false;
  }

  @override
  State<PayAsYouGoDialog> createState() => _PayAsYouGoDialogState();
}

class _PayAsYouGoDialogState extends State<PayAsYouGoDialog> {
  late PayAsYouGoStrategy _selected = widget.initial;
  bool _submitting = false;
  String? _error;

  bool get _disabling => widget.initial == PayAsYouGoStrategy.off;

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.controller.setPayAsYouGo(_selected);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _submitting = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);

    return AlertDialog(
      title: Text(
        _disabling ? 'acctPaygDisableTitle'.tr : 'acctPaygDialogTitle'.tr,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_disabling)
                Text(
                  'acctPaygDisableMsg'.tr,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.5,
                    color: palette.secondaryText,
                  ),
                )
              else
                for (final strategy in PayAsYouGoStrategy.selectable)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _StrategyTile(
                      strategy: strategy,
                      selected: strategy == _selected,
                      onTap: _submitting
                          ? null
                          : () => setState(() => _selected = strategy),
                    ),
                  ),
              if (_error != null) ...[
                const SizedBox(height: 4),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 13,
                    color: SettingsPalette.red,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: Text('cancel'.tr),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          style: FilledButton.styleFrom(
            backgroundColor:
                _disabling ? SettingsPalette.red : SettingsPalette.blue,
            foregroundColor: Colors.white,
          ),
          child: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(
                  _disabling ? 'acctPaygDisableOk'.tr : 'acctPaygEnableOk'.tr,
                ),
        ),
      ],
    );
  }
}

/// Selectable card describing one strategy.
class _StrategyTile extends StatelessWidget {
  final PayAsYouGoStrategy strategy;
  final bool selected;
  final VoidCallback? onTap;

  const _StrategyTile({
    required this.strategy,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final accent = payAsYouGoStrategyColor(strategy);

    return Material(
      color: selected ? accent.withValues(alpha: 0.08) : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? accent : palette.divider,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                size: 20,
                color: selected ? accent : palette.tertiaryText,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      payAsYouGoStrategyName(strategy),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: palette.primaryText,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      payAsYouGoStrategyDescription(strategy),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: palette.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
