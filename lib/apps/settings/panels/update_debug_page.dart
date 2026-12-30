import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/system/notification_service.dart';
import '../../../services/update/app_update_service.dart';
import '../../../services/update/update_config_service.dart';

/// Version debug page
///
/// Entered by clicking the version text repeatedly on the "About" page.
/// Supports a custom update server address, viewing the internal state of the updater and clearing the update cache.
class UpdateDebugPage extends StatefulWidget {
  final VoidCallback? onBack;

  const UpdateDebugPage({super.key, this.onBack});

  @override
  State<UpdateDebugPage> createState() => _UpdateDebugPageState();
}

class _UpdateDebugPageState extends State<UpdateDebugPage> {
  final _customServerController = TextEditingController();
  bool _useCustomServer = false;
  bool _clearing = false;

  bool _loadingCacheParams = false;
  Map<String, String> _cacheParams = {};

  @override
  void initState() {
    super.initState();
    final svc = UpdateConfigService.instance;
    _useCustomServer = svc.useCustomServer;
    _customServerController.text = svc.customServerAddress;
    _loadCacheParams();
  }

  @override
  void dispose() {
    _customServerController.dispose();
    super.dispose();
  }

  void _onUseCustomServerChanged(bool? value) {
    if (value == null) return;
    setState(() => _useCustomServer = value);
    UpdateConfigService.instance.setUseCustomServer(value);
    NotificationService.instance.info(
      'updateServerConfig'.tr,
      'restartToApply'.tr,
    );
  }

  void _onCustomServerAddressChanged(String value) {
    UpdateConfigService.instance.setCustomServerAddress(value.trim());
  }

  /// Read the settings and directory information persisted by the updater
  Future<void> _loadCacheParams() async {
    if (_loadingCacheParams) return;
    setState(() => _loadingCacheParams = true);
    try {
      final svc = AppUpdateService.instance;
      final s = svc.settings;
      final params = <String, String>{};
      if (s != null) {
        params['autoCheck'] = '${s.autoCheck}';
        params['autoDownload'] = '${s.autoDownload}';
        params['checkIntervalSeconds'] = '${s.checkIntervalSeconds}';
        params['lastCheckTime'] =
            s.lastCheckTime?.toLocal().toString() ?? 'notSet'.tr;
        params['skippedVersion'] = s.skippedVersion ?? 'notSet'.tr;
        params['phasedGroup'] = '${s.phasedGroup ?? 'notSet'.tr}';
        params['allowedChannels'] = s.allowedChannels.isEmpty
            ? 'notSet'.tr
            : s.allowedChannels.join(', ');
        params['legacyImported'] = '${s.legacyImported}';
      }
      final dir = svc.stateDir;
      if (dir != null) params['stateDir'] = dir.path;
      final store = svc.store;
      if (store != null) {
        params['installLog'] = store.installLogFile.path;
      }
      _cacheParams = params;
    } catch (e) {
      _cacheParams = {'Error': '$e'};
    } finally {
      if (mounted) setState(() => _loadingCacheParams = false);
    }
  }

  /// Open the updater directory in the system file manager
  Future<void> _openUpdateCacheFolder() async {
    final dir = AppUpdateService.instance.stateDir;
    if (dir != null && await dir.exists()) {
      if (Platform.isMacOS) {
        await Process.run('open', [dir.path]);
      } else if (Platform.isWindows) {
        await Process.run('explorer', [dir.path]);
      }
    } else {
      NotificationService.instance.info(
        'openUpdateCacheFolder'.tr,
        'updateCacheFolderNotExist'.tr,
      );
    }
  }

  Future<void> _clearUpdateCache() async {
    if (_clearing) return;
    setState(() => _clearing = true);

    try {
      if (!AppUpdateService.platformSupported) {
        NotificationService.instance.info(
          'clearUpdateCache'.tr,
          'platformNotSupported'.tr,
        );
        return;
      }
      if (!AppUpdateService.instance.feedEnabled) {
        // No updater was created in this build, so there is no cache to clear
        NotificationService.instance.info(
          'clearUpdateCache'.tr,
          'updatesDisabledInThisBuild'.tr,
        );
        return;
      }
      await AppUpdateService.instance.clearCache();
      NotificationService.instance.success(
        'clearUpdateCache'.tr,
        'updateCacheCleared'.tr,
      );
    } catch (e) {
      NotificationService.instance.error(
        'clearUpdateCache'.tr,
        '$e',
      );
    } finally {
      if (mounted) setState(() => _clearing = false);
      _loadCacheParams();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final labelColor = isDark ? Colors.white70 : Colors.grey.shade600;

    return Container(
      color: bgColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                if (widget.onBack != null)
                  IconButton(
                    icon: Icon(Icons.arrow_back, color: textColor, size: 20),
                    onPressed: widget.onBack,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                  ),
                if (widget.onBack != null) const SizedBox(width: 4),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Update state machine
                  Obx(() {
                    final svc = AppUpdateService.instance;
                    final status = svc.updateStatus.value;
                    final info = svc.updateInfo.value;
                    final error = svc.updateError.value;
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
                            'Update State Machine',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: textColor,
                            ),
                          ),
                          const SizedBox(height: 12),
                          _buildInfoRow(
                            'Status',
                            status.name,
                            textColor,
                            subtitleColor,
                          ),
                          if (info != null) ...[
                            _buildInfoRow(
                              'Version',
                              info.displayVersion,
                              textColor,
                              subtitleColor,
                            ),
                          ],
                          if (svc.progress.value != null)
                            _buildInfoRow(
                              'Progress',
                              '${svc.progress.value!.receivedBytes} / '
                                  '${svc.progress.value!.totalBytes}',
                              textColor,
                              subtitleColor,
                            ),
                          if (svc.updateErrorCode.value != null)
                            _buildInfoRow(
                              'ErrorCode',
                              svc.updateErrorCode.value!.name,
                              textColor,
                              subtitleColor,
                            ),
                          if (error != null)
                            _buildInfoRow(
                              'Error',
                              error,
                              textColor,
                              subtitleColor,
                            ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 16),

                  // Custom update server
                  Container(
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
                          'customUpdateServer'.tr,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: textColor,
                          ),
                        ),
                        const SizedBox(height: 12),
                        GestureDetector(
                          onTap: () =>
                              _onUseCustomServerChanged(!_useCustomServer),
                          behavior: HitTestBehavior.opaque,
                          child: Row(
                            children: [
                              SizedBox(
                                width: 20,
                                height: 20,
                                child: Checkbox(
                                  value: _useCustomServer,
                                  onChanged: _onUseCustomServerChanged,
                                  activeColor: const Color(0xFF007AFF),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'enableCustomUpdateServer'.tr,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: labelColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _customServerController,
                          enabled: _useCustomServer,
                          onChanged: _onCustomServerAddressChanged,
                          style: TextStyle(
                            fontSize: 14,
                            color: isDark ? Colors.white : null,
                          ),
                          decoration: _buildInputDecoration(
                            isDark: isDark,
                            enabled: _useCustomServer,
                            hintText: 'http://your-update-server:8080',
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Icon(
                              Icons.info_outline,
                              size: 14,
                              color: subtitleColor,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'restartToApply'.tr,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: subtitleColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Cache parameter query
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: cardColor,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'updateStoreParams'.tr,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: textColor,
                                ),
                              ),
                            ),
                            SizedBox(
                              height: 28,
                              child: TextButton.icon(
                                onPressed:
                                    _loadingCacheParams ? null : _loadCacheParams,
                                icon: _loadingCacheParams
                                    ? SizedBox(
                                        width: 12,
                                        height: 12,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.5,
                                          color: subtitleColor,
                                        ),
                                      )
                                    : Icon(Icons.refresh, size: 14,
                                        color: subtitleColor),
                                label: Text(
                                  'refreshCacheParams'.tr,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: subtitleColor,
                                  ),
                                ),
                                style: TextButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 8),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'updateStoreParamsDesc'.tr,
                          style: TextStyle(
                            fontSize: 12,
                            color: subtitleColor,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (_cacheParams.isEmpty && !_loadingCacheParams)
                          Text(
                            'notSet'.tr,
                            style: TextStyle(
                              fontSize: 13,
                              color: subtitleColor,
                              fontStyle: FontStyle.italic,
                            ),
                          )
                        else
                          ..._cacheParams.entries.map(
                            (e) => _buildInfoRow(
                              e.key,
                              e.value,
                              textColor,
                              subtitleColor,
                            ),
                          ),
                        if (Platform.isMacOS || Platform.isWindows) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 32,
                            child: OutlinedButton.icon(
                              onPressed: _openUpdateCacheFolder,
                              icon: const Icon(Icons.folder_open, size: 16),
                              label: Text(
                                'openUpdateCacheFolder'.tr,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor:
                                    const Color(0xFF007AFF),
                                side: const BorderSide(
                                  color: Color(0xFF007AFF),
                                  width: 0.5,
                                ),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Clear the update settings
                  Container(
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
                          'clearUpdateCache'.tr,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: textColor,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'clearUpdateCacheDesc'.tr,
                          style: TextStyle(
                            fontSize: 12,
                            color: subtitleColor,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 32,
                          child: ElevatedButton.icon(
                            onPressed: _clearing ? null : _clearUpdateCache,
                            icon: _clearing
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.delete_sweep, size: 16),
                            label: Text(
                              'clearUpdateCacheBtn'.tr,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.red,
                              foregroundColor: Colors.white,
                              disabledBackgroundColor: isDark
                                  ? const Color(0xFF3A3A3C)
                                  : const Color(0xFFE5E5EA),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              elevation: 0,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(
    String label,
    String value,
    Color textColor,
    Color subtitleColor,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 200,
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: subtitleColor),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                fontFamily: 'monospace',
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _buildInputDecoration({
    required bool isDark,
    required bool enabled,
    required String hintText,
  }) {
    if (isDark) {
      return InputDecoration(
        hintText: hintText,
        hintStyle: const TextStyle(color: Colors.white54),
        prefixIcon:
            const Icon(Icons.dns_outlined, size: 20, color: Colors.white54),
        filled: true,
        fillColor: enabled
            ? const Color(0xFF1C1C1E)
            : const Color(0xFF1C1C1E).withValues(alpha: 0.5),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Colors.white12),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Colors.white12),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide:
              const BorderSide(color: Color(0xFF007AFF), width: 2),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      );
    }

    return InputDecoration(
      hintText: hintText,
      hintStyle: TextStyle(color: Colors.grey.shade400),
      prefixIcon: Icon(
        Icons.dns_outlined,
        size: 20,
        color: enabled ? null : Colors.grey.shade400,
      ),
      filled: !enabled,
      fillColor: Colors.grey.shade100,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: Colors.grey.shade200),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFF007AFF), width: 2),
      ),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    );
  }
}
