import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../../services/apps_catalog/apps_catalog_config.dart';

class CatalogSettingsFields {
  CatalogSettingsFields({
    required String initialApiUrl,
  }) : apiUrlController = TextEditingController(text: initialApiUrl);

  final TextEditingController apiUrlController;

  void dispose() {
    apiUrlController.dispose();
  }
}

/// Agent Store API server address setting.
class CatalogSettingsSection extends StatelessWidget {
  const CatalogSettingsSection({
    super.key,
    required this.fields,
    required this.titleColor,
    required this.isDark,
  });

  final CatalogSettingsFields fields;
  final Color titleColor;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final hint = isDark ? Colors.white38 : const Color(0xFFC7C7CC);
    final fieldFill = isDark ? const Color(0xFF2C2C2E) : Colors.white;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'appsCatalogApiDesc'.tr,
          style: TextStyle(fontSize: 12, color: hint, height: 1.5),
        ),
        const SizedBox(height: 12),
        Text(
          'appsCatalogServerUrlApi'.tr,
          style: TextStyle(fontSize: 14, color: titleColor),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: fields.apiUrlController,
          style: TextStyle(color: titleColor),
          decoration: InputDecoration(
            hintText: AppsCatalogConfig.defaultApiBaseUrl,
            hintStyle: TextStyle(color: hint),
            filled: true,
            fillColor: fieldFill,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      ],
    );
  }
}
