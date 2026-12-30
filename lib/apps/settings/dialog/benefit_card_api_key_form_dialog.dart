import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../../services/finance/finance_models.dart';
import '../../../services/finance/money.dart';
import '../controllers/benefit_card_controller.dart';
import '../widgets/settings_card.dart';

/// Most a key may be created with, or have its quota changed by in one step, in fen.
final BigInt _maxAdjustmentFen = BigInt.from(999999999999999);

/// Largest total quota the server can store, in fen.
final BigInt _maxTotalFen = BigInt.parse('9223372036854775807');

/// Longest key name the server accepts.
const int _maxNameLength = 100;

/// What [BenefitCardApiKeyFormDialog] does.
enum BenefitCardApiKeyDialogMode { create, rename, quota, delete }

/// Dialog to create, rename, re-quota or delete an API key of a benefit card.
///
/// It applies the change itself (so it can stay open and show the error when the server refuses),
/// like the pay-as-you-go dialog, and cannot be closed while the request runs. Use the static
/// `show…` helpers: [showCreate] resolves to the full key that was issued (null when cancelled),
/// the others resolve to true once the change was saved.
class BenefitCardApiKeyFormDialog extends StatefulWidget {
  final BenefitCardController controller;
  final UserBenefitCard card;
  final BenefitCardApiKeyDialogMode mode;

  /// The key being changed; null when creating.
  final BenefitCardApiKey? apiKey;

  const BenefitCardApiKeyFormDialog({
    super.key,
    required this.controller,
    required this.card,
    required this.mode,
    this.apiKey,
  }) : assert(
         (mode == BenefitCardApiKeyDialogMode.create) == (apiKey == null),
         'a key is needed to rename, re-quota or delete it, and none to create',
       );

  /// Resolves to the full key that was issued, or null when the dialog was cancelled.
  static Future<String?> showCreate(
    BuildContext context, {
    required BenefitCardController controller,
    required UserBenefitCard card,
  }) {
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BenefitCardApiKeyFormDialog(
        controller: controller,
        card: card,
        mode: BenefitCardApiKeyDialogMode.create,
      ),
    );
  }

  static Future<bool> showRename(
    BuildContext context, {
    required BenefitCardController controller,
    required UserBenefitCard card,
    required BenefitCardApiKey apiKey,
  }) => _showChange(
    context,
    controller,
    card,
    apiKey,
    BenefitCardApiKeyDialogMode.rename,
  );

  static Future<bool> showAdjustQuota(
    BuildContext context, {
    required BenefitCardController controller,
    required UserBenefitCard card,
    required BenefitCardApiKey apiKey,
  }) => _showChange(
    context,
    controller,
    card,
    apiKey,
    BenefitCardApiKeyDialogMode.quota,
  );

  static Future<bool> showDelete(
    BuildContext context, {
    required BenefitCardController controller,
    required UserBenefitCard card,
    required BenefitCardApiKey apiKey,
  }) => _showChange(
    context,
    controller,
    card,
    apiKey,
    BenefitCardApiKeyDialogMode.delete,
  );

  static Future<bool> _showChange(
    BuildContext context,
    BenefitCardController controller,
    UserBenefitCard card,
    BenefitCardApiKey apiKey,
    BenefitCardApiKeyDialogMode mode,
  ) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BenefitCardApiKeyFormDialog(
        controller: controller,
        card: card,
        mode: mode,
        apiKey: apiKey,
      ),
    );
    return saved ?? false;
  }

  @override
  State<BenefitCardApiKeyFormDialog> createState() =>
      _BenefitCardApiKeyFormDialogState();
}

class _BenefitCardApiKeyFormDialogState
    extends State<BenefitCardApiKeyFormDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.mode == BenefitCardApiKeyDialogMode.rename
        ? widget.apiKey!.name
        : '',
  );
  late final TextEditingController _amount = TextEditingController(
    text: widget.mode == BenefitCardApiKeyDialogMode.quota
        ? (fenToYuanString(widget.apiKey!.totalFen) ?? '')
        : '',
  );

  bool _submitting = false;

  /// Already translated, either a validation message or the one the server sent.
  String? _error;

  BenefitCardApiKeyDialogMode get _mode => widget.mode;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _fail(String messageKey) => setState(() => _error = messageKey.tr);

  Future<void> _submit() async {
    if (_submitting) return;
    switch (_mode) {
      case BenefitCardApiKeyDialogMode.create:
        return _create();
      case BenefitCardApiKeyDialogMode.rename:
        return _rename();
      case BenefitCardApiKeyDialogMode.quota:
        return _adjustQuota();
      case BenefitCardApiKeyDialogMode.delete:
        return _delete();
    }
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty) return _fail('acctKeyNameRequired');
    final total = parseYuanToFen(_amount.text);
    if (total == null) return _fail('acctKeyQuotaInvalid');
    if (total > _maxAdjustmentFen) return _fail('acctKeyQuotaTooLarge');

    setState(() {
      _submitting = true;
      _error = null;
    });
    final result = await widget.controller.createApiKey(
      widget.card.cardId,
      name: name,
      totalFen: total.toInt(),
    );
    if (!mounted) return;
    final apiKey = result.apiKey;
    if (apiKey != null) {
      Navigator.of(context).pop(apiKey);
    } else {
      setState(() {
        _submitting = false;
        _error = result.error;
      });
    }
  }

  Future<void> _rename() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      _fail('acctKeyNameRequired');
      return Future.value();
    }
    return _apply(
      () => widget.controller.renameApiKey(
        widget.card.cardId,
        widget.apiKey!.id,
        name,
      ),
    );
  }

  Future<void> _adjustQuota() async {
    final apiKey = widget.apiKey!;
    final newTotal = parseYuanToFen(_amount.text);
    if (newTotal == null) return _fail('acctKeyQuotaInvalid');
    if (newTotal > _maxTotalFen) return _fail('acctKeyQuotaTooLarge');
    final current = BigInt.tryParse(apiKey.totalFen);
    if (current == null) return _fail('acctKeyQuotaInvalid');

    final adjustment = newTotal - current;
    if (adjustment == BigInt.zero) {
      Navigator.of(context).pop(false);
      return;
    }
    if (adjustment.abs() > _maxAdjustmentFen) {
      return _fail('acctKeyQuotaTooLarge');
    }
    if (adjustment.isNegative) {
      // Lowering the total below what is already spent is refused by the server as well.
      final headroom = subtractDecimalStrings(newTotal.toString(), apiKey.usedFen);
      if (headroom != null && headroom.startsWith('-')) {
        return _fail('acctKeyQuotaBelowUsed');
      }
    }
    await _apply(
      () => widget.controller.adjustApiKeyQuota(
        widget.card.cardId,
        apiKey.id,
        adjustFen: adjustment.toInt(),
      ),
    );
  }

  Future<void> _delete() => _apply(
    () => widget.controller.deleteApiKey(widget.card.cardId, widget.apiKey!.id),
  );

  /// Runs a change that reports the server's message on refusal; closes with `true` on success.
  Future<void> _apply(Future<String?> Function() change) async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await change();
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

  String get _title => switch (_mode) {
    BenefitCardApiKeyDialogMode.create => 'acctKeyCreateTitle'.tr,
    BenefitCardApiKeyDialogMode.rename => 'acctKeyRenameTitle'.tr,
    BenefitCardApiKeyDialogMode.quota => 'acctKeyQuotaTitle'.tr,
    BenefitCardApiKeyDialogMode.delete => 'acctKeyDeleteTitle'.tr,
  };

  String get _submitLabel => switch (_mode) {
    BenefitCardApiKeyDialogMode.create => 'create'.tr,
    BenefitCardApiKeyDialogMode.rename => 'save'.tr,
    BenefitCardApiKeyDialogMode.quota => 'save'.tr,
    BenefitCardApiKeyDialogMode.delete => 'delete'.tr,
  };

  InputDecoration _decoration(String label, {String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      isDense: true,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
    );
  }

  Widget _nameField() {
    return TextField(
      key: const Key('apiKeyNameField'),
      controller: _name,
      enabled: !_submitting,
      autofocus: true,
      maxLength: _maxNameLength,
      decoration: _decoration('acctKeyNameLabel'.tr),
      onSubmitted: (_) => _submit(),
    );
  }

  Widget _amountField(String label, {String? hint, bool autofocus = false}) {
    return TextField(
      key: const Key('apiKeyAmountField'),
      controller: _amount,
      enabled: !_submitting,
      autofocus: autofocus,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
      decoration: _decoration(label, hint: hint),
      onSubmitted: (_) => _submit(),
    );
  }

  /// `label  value` line of the quota dialog.
  Widget _quotaFigure(SettingsPalette palette, String label, String fen) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: palette.secondaryText),
            ),
          ),
          Text(
            formatYuan(fen),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: palette.primaryText,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _fields(SettingsPalette palette) {
    switch (_mode) {
      case BenefitCardApiKeyDialogMode.create:
        return [
          _nameField(),
          const SizedBox(height: 4),
          _amountField('acctKeyInitialQuota'.tr, hint: '0.00'),
        ];
      case BenefitCardApiKeyDialogMode.rename:
        return [_nameField()];
      case BenefitCardApiKeyDialogMode.quota:
        final apiKey = widget.apiKey!;
        return [
          _quotaFigure(palette, 'acctKeyUsedQuota'.tr, apiKey.usedFen),
          _quotaFigure(palette, 'acctKeyCurrentTotal'.tr, apiKey.totalFen),
          const SizedBox(height: 8),
          _amountField('acctKeyNewTotal'.tr, autofocus: true),
        ];
      case BenefitCardApiKeyDialogMode.delete:
        return [
          Text(
            'acctKeyDeleteMsg'.trParams({'name': widget.apiKey!.name}),
            style: const TextStyle(fontSize: 14, height: 1.5),
          ),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final destructive = _mode == BenefitCardApiKeyDialogMode.delete;

    return AlertDialog(
      title: Text(
        _title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ..._fields(palette),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  key: const Key('apiKeyDialogError'),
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
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text('cancel'.tr),
        ),
        FilledButton(
          key: const Key('apiKeyDialogSubmit'),
          onPressed: _submitting ? null : _submit,
          style: FilledButton.styleFrom(
            backgroundColor: destructive
                ? SettingsPalette.red
                : SettingsPalette.blue,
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
              : Text(_submitLabel),
        ),
      ],
    );
  }
}
