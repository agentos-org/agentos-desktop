import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../../services/system/notification_service.dart';
import '../widgets/settings_card.dart';

/// Shows the API key that was just issued for a benefit card.
///
/// The server returns the key only once, so the dialog says so and offers to copy it. Copying
/// keeps the dialog open: the key is gone for good once it is closed.
class BenefitCardApiKeyDialog extends StatelessWidget {
  final String cardName;
  final String apiKey;

  const BenefitCardApiKeyDialog({
    super.key,
    required this.cardName,
    required this.apiKey,
  });

  static Future<void> show(
    BuildContext context, {
    required String cardName,
    required String apiKey,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => BenefitCardApiKeyDialog(cardName: cardName, apiKey: apiKey),
    );
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: apiKey));
    NotificationService.instance.success(
      'acctBenefitNewKeyTitle'.tr,
      'acctBenefitKeyCopied'.tr,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);

    return AlertDialog(
      title: Text(
        'acctBenefitNewKeyTitle'.tr,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'acctBenefitNewKeyNote'.trParams({'card': cardName}),
              style: const TextStyle(fontSize: 14, height: 1.5),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: palette.subtleFill,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                apiKey,
                style: TextStyle(
                  fontSize: 13,
                  fontFamily: 'monospace',
                  color: palette.primaryText,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: _copy,
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: Text('acctBenefitCopyKey'.tr),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          style: FilledButton.styleFrom(backgroundColor: SettingsPalette.blue),
          child: Text('close'.tr),
        ),
      ],
    );
  }
}
