import 'dart:async';
import 'dart:io';

import 'package:agentos_runtime/agentos_runtime.dart'
    hide RuntimeTrString, AppLogger;
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../kernel/event/event_bus.dart';
import '../../../kernel/event/events.dart';
import '../../../services/authkit/authkit_models.dart';
import '../../../services/authkit/authkit_authorization_service.dart';
import '../../../services/remote/remote_api_service.dart';
import '../../../services/remote/remote_file_url.dart';
import '../../../services/system/notification_service.dart';
import '../dialog/app_auth_utils.dart'
    show resolveAppDisplayName, resolveAppIconPath;

class PrivacyPanel extends StatefulWidget {
  final Color color;

  const PrivacyPanel({super.key, required this.color});

  @override
  State<PrivacyPanel> createState() => _PrivacyPanelState();
}

class _PrivacyPanelState extends State<PrivacyPanel> {
  List<AuthKitGrant> _grants = [];
  bool _loading = true;
  String? _loadError;
  StreamSubscription<AuthEvent>? _authSub;

  @override
  void initState() {
    super.initState();
    _loadGrants();
    _authSub = eventBus.on<AuthEvent>().listen((event) {
      if (event is AuthLoginEvent || event is AuthLogoutEvent) {
        _loadGrants();
      }
    });
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  Future<void> _loadGrants() async {
    if (!RemoteApiService.instance.isAuthenticated) {
      if (mounted) {
        setState(() {
          _grants = [];
          _loading = false;
          _loadError = null;
        });
      }
      return;
    }

    setState(() {
      _loading = true;
      _loadError = null;
    });

    try {
      final grants = await AuthKitAuthorizationService.instance.listAuthorizedApps();
      if (mounted) {
        setState(() {
          _grants = grants;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _grants = [];
          _loading = false;
          _loadError = '$e';
        });
      }
    }
  }

  Future<void> _revokeGrant(AuthKitGrant grant) async {
    final displayName = _grantDisplayName(grant);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return AlertDialog(
          title: Text('revokeAccessConfirmTitle'.tr),
          content: Text(
            'revokeAccessConfirmMsg'.trParams({'appName': displayName}),
          ),
          backgroundColor: isDark ? const Color(0xFF2C2C2E) : Colors.white,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(
                'cancel'.tr,
                style: TextStyle(
                  color: isDark ? Colors.white70 : Colors.grey.shade600,
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(
                'revokeAccess'.tr,
                style: const TextStyle(
                  color: Color(0xFFFF3B30),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;

    try {
      await AuthKitAuthorizationService.instance
          .revokeAuthorizedApp(grant.clientId);
      NotificationService.instance
          .success('revokeAccessSuccess'.tr, displayName);
      await _loadGrants();
    } catch (e) {
      NotificationService.instance.error('error'.tr, '$e');
    }
  }

  String _grantDisplayName(AuthKitGrant grant) {
    if (grant.appName.trim().isNotEmpty) return grant.appName.trim();
    if (grant.bundleId != null && grant.bundleId!.trim().isNotEmpty) {
      return resolveAppDisplayName(grant.bundleId!);
    }
    return grant.clientId;
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} '
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  Widget _buildGrantIcon(AuthKitGrant grant, bool isDark) {
    final remoteUrl = resolveRemoteFileUrl(
      RemoteApiService.instance.authClient?.currentServerAddress,
      grant.appIconUrl,
    );
    if (remoteUrl != null &&
        (remoteUrl.startsWith('http://') || remoteUrl.startsWith('https://'))) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.network(
          remoteUrl,
          width: 36,
          height: 36,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _buildBundleIcon(grant.bundleId, isDark),
        ),
      );
    }
    return _buildBundleIcon(grant.bundleId, isDark);
  }

  Widget _buildBundleIcon(String? bundleId, bool isDark) {
    if (bundleId != null && bundleId.isNotEmpty) {
      final iconPath = resolveAppIconPath(bundleId);
      if (iconPath != null && File(iconPath).existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(
            File(iconPath),
            width: 36,
            height: 36,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _buildPlaceholderIcon(isDark),
          ),
        );
      }
    }
    return _buildPlaceholderIcon(isDark);
  }

  Widget _buildPlaceholderIcon(bool isDark) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: const Color(0xFF5856D6).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Icon(Icons.apps, size: 20, color: Color(0xFF5856D6)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: widget.color,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.shield, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 16),
            Text(
              'privacy'.tr,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 32),
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildAuthorizedAppsCard(isDark, titleColor, subtitleColor),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAuthorizedAppsCard(
    bool isDark,
    Color titleColor,
    Color subtitleColor,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: _panelDecoration(isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFFFF9500),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(Icons.verified_user,
                    color: Colors.white, size: 16),
              ),
              const SizedBox(width: 10),
              Text(
                'authorizedApps'.tr,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: titleColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'authorizedAppsDesc'.tr,
            style: TextStyle(fontSize: 13, color: subtitleColor),
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (_loadError != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  _loadError!,
                  style: TextStyle(fontSize: 13, color: subtitleColor),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          else if (_grants.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  'noAuthorizedApps'.tr,
                  style: TextStyle(fontSize: 13, color: subtitleColor),
                ),
              ),
            )
          else
            ...List.generate(_grants.length, (i) {
              final grant = _grants[i];
              final grantedAt = grant.grantedAt;
              return Column(
                children: [
                  if (i > 0)
                    Divider(
                      height: 1,
                      color: isDark
                          ? Colors.white10
                          : Colors.black.withValues(alpha: 0.06),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        _buildGrantIcon(grant, isDark),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _grantDisplayName(grant),
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: titleColor,
                                ),
                              ),
                              if (grantedAt != null)
                                Text(
                                  'authorizedAt'.trParams({
                                    'date': _formatDate(grantedAt),
                                  }),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: subtitleColor,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () => _revokeGrant(grant),
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFFFF3B30),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            'revokeAccess'.tr,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }),
        ],
      ),
    );
  }

  BoxDecoration _panelDecoration(bool isDark) {
    return BoxDecoration(
      color: isDark ? const Color(0xFF2C2C2E) : Colors.white,
      borderRadius: BorderRadius.circular(14),
      boxShadow: [
        BoxShadow(
          color: isDark
              ? Colors.black.withValues(alpha: 0.3)
              : Colors.black.withValues(alpha: 0.04),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }
}
