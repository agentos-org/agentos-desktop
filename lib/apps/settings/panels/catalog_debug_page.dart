import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/apps_catalog/apps_catalog_config.dart';
import '../../../services/system/notification_service.dart';
import '../../app_store/controllers/app_installer_controller.dart';

/// Agent Store catalog debug page
///
/// Shown in the "agent store" tab after entering the hidden settings by clicking the version text repeatedly on the "About" page.
class CatalogDebugPage extends StatefulWidget {
  const CatalogDebugPage({super.key});

  @override
  State<CatalogDebugPage> createState() => _CatalogDebugPageState();
}

class _CatalogDebugPageState extends State<CatalogDebugPage> {
  static const _accentColor = Color(0xFF007AFF);

  bool _loading = true;
  bool _saving = false;
  late final TextEditingController _apiUrlController;

  @override
  void initState() {
    super.initState();
    _apiUrlController = TextEditingController();
    _loadConfig();
  }

  @override
  void dispose() {
    _apiUrlController.dispose();
    super.dispose();
  }

  Future<void> _loadConfig() async {
    await AppsCatalogConfig.instance.initialize();
    if (!mounted) return;
    final cfg = AppsCatalogConfig.instance;
    setState(() {
      _apiUrlController.text = cfg.baseUrlApi;
      _loading = false;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await AppsCatalogConfig.instance.saveSettings(
        baseUrlApi: _apiUrlController.text.trim(),
      );
      if (Get.isRegistered<AppInstallerController>()) {
        await Get.find<AppInstallerController>().applyExternalCatalogConfig();
      }
      if (!mounted) return;
      final cfg = AppsCatalogConfig.instance;
      setState(() {
        _apiUrlController.text = cfg.baseUrlApi;
      });
      NotificationService.instance.success(
        'appCatalogSettings'.tr,
        'appsCatalogServerSaved'.tr,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final labelColor = isDark ? Colors.white70 : Colors.grey.shade600;

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'appsCatalogApiDesc'.tr,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
          const SizedBox(height: 16),
          _buildApiCard(
            isDark: isDark,
            cardColor: cardColor,
            textColor: textColor,
            subtitleColor: subtitleColor,
            labelColor: labelColor,
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 32,
            child: ElevatedButton(
              onPressed: _saving ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: _accentColor,
                foregroundColor: Colors.white,
                disabledBackgroundColor: isDark
                    ? const Color(0xFF3A3A3C)
                    : const Color(0xFFE5E5EA),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                elevation: 0,
              ),
              child: _saving
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      'save'.tr,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildApiCard({
    required bool isDark,
    required Color cardColor,
    required Color textColor,
    required Color subtitleColor,
    required Color labelColor,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'appsCatalogServerUrlApi'.tr,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: labelColor,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _apiUrlController,
            style: TextStyle(
              fontSize: 14,
              color: isDark ? Colors.white : null,
            ),
            decoration: _buildInputDecoration(
              isDark: isDark,
              hintText: AppsCatalogConfig.defaultApiBaseUrl,
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _buildInputDecoration({
    required bool isDark,
    required String hintText,
  }) {
    if (isDark) {
      return InputDecoration(
        hintText: hintText,
        hintStyle: const TextStyle(color: Colors.white54),
        prefixIcon:
            const Icon(Icons.link_outlined, size: 20, color: Colors.white54),
        filled: true,
        fillColor: const Color(0xFF1C1C1E),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Colors.white12),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Colors.white12),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: _accentColor, width: 2),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      );
    }

    return InputDecoration(
      hintText: hintText,
      hintStyle: TextStyle(color: Colors.grey.shade400),
      prefixIcon: const Icon(Icons.link_outlined, size: 20),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _accentColor, width: 2),
      ),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    );
  }
}
