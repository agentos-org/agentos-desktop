import 'dart:async';

import 'package:agentos_api/agentos_api.dart' show AuthKitErrorCodes;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';

import '../../../services/authkit/authkit_models.dart';
import '../../../services/authkit/authkit_authorization_service.dart';
import '../../../services/remote/remote_api_service.dart';
import '../../../services/remote/remote_file_url.dart';
import '../../../services/system/notification_service.dart';
import 'app_auth_utils.dart' show activateAppByBundleId;
import 'login_dialog.dart';

/// Authorization confirmation page of the new AuthKit flow.
///
/// Key difference from the old `AuthKitConfirmDialog`: the displayed app name, icon and scope all come from
/// the authoritative party of the authorization request (Mock or AgentOS Server), and information self-reported by third parties is not read; this dialog is only responsible for
/// collecting the user's choice, while submission and the callback are completed by [AuthKitAuthorizationService].
class AuthKitConfirmDialog extends StatelessWidget {
  const AuthKitConfirmDialog({super.key, required this.details});

  final AuthKitRequestDetails details;

  static Future<AuthKitDecision> show(
    BuildContext context, {
    required AuthKitRequestDetails details,
  }) async {
    final result = await showDialog<AuthKitDecision>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AuthKitConfirmDialog(details: details),
    );
    return result ?? AuthKitDecision.dismissed;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _AppIcon(iconUrl: details.appIconUrl),
              const SizedBox(height: 16),
              Text(
                'appAuthRequestTitle'.tr,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              Text(
                'appAuthRequestMsg'.trParams({'appName': details.appName}),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              if (details.clientId.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'appAuthClientId'.trParams({'clientId': details.clientId}),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (details.scopes.isNotEmpty) ...[
                const SizedBox(height: 16),
                _ScopeList(
                  scopes: details.scopes,
                  scopeDescriptions: details.scopeDescriptions,
                ),
              ],
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context, rootNavigator: true)
                        .pop(AuthKitDecision.denied),
                    child: Text('authkitDeny'.tr),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: () => Navigator.of(context, rootNavigator: true)
                        .pop(AuthKitDecision.approved),
                    child: Text('authkitApprove'.tr),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Remote icon; degrades to a generic security icon when loading fails or none is provided.
class _AppIcon extends StatelessWidget {
  const _AppIcon({this.iconUrl});

  final String? iconUrl;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final fallback = Icon(Icons.security, size: 48, color: colorScheme.primary);

    final raw = iconUrl?.trim();
    if (raw == null || raw.isEmpty) return fallback;

    final resolved = resolveRemoteFileUrl(
      RemoteApiService.instance.authClient?.currentServerAddress,
      raw,
    );
    final displayUrl = resolved ?? raw;

    if (!displayUrl.startsWith('http://') &&
        !displayUrl.startsWith('https://')) {
      return fallback;
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.network(
        displayUrl,
        width: 48,
        height: 48,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => fallback,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return const SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ScopeList extends StatelessWidget {
  const _ScopeList({
    required this.scopes,
    required this.scopeDescriptions,
  });

  final List<String> scopes;
  final Map<String, String> scopeDescriptions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'appAuthScopesTitle'.tr,
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          for (final scope in scopes)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check, size: 16, color: colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      describeScope(
                        scope,
                        serverDescription: scopeDescriptions[scope],
                      ),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// scope identifier -> human-readable text; the display description returned by the Server is preferred.
String describeScope(String scope, {String? serverDescription}) {
  final fromServer = serverDescription?.trim();
  if (fromServer != null && fromServer.isNotEmpty) {
    return fromServer;
  }

  switch (scope.trim().toLowerCase()) {
    case 'openid':
      return 'appAuthScopeOpenid'.tr;
    case 'profile':
      return 'appAuthScopeProfile'.tr;
    case 'email':
      return 'appAuthScopeEmail'.tr;
    case 'phone':
      return 'appAuthScopePhone'.tr;
    case 'agentos.read':
      return 'appAuthScopeAgentosRead'.tr;
    case 'agentos.write':
      return 'appAuthScopeAgentosWrite'.tr;
    default:
      return 'appAuthScopeUnknown'.trParams({'scope': scope});
  }
}

/// Desktop implementation of [AuthKitPresenter].
class DesktopAuthKitPresenter implements AuthKitPresenter {
  const DesktopAuthKitPresenter();

  @override
  Future<void> bringToForeground() async {
    try {
      await windowManager.show();
      await windowManager.focus();
    } catch (_) {
      // A failed precondition does not affect the authorization flow itself
    }
  }

  @override
  Future<bool> ensureLoggedIn() async {
    if (RemoteApiService.instance.isAuthenticated) return true;

    final context = Get.overlayContext;
    if (context == null) return false;

    await LoginDialog.show(
      context,
      authClient: RemoteApiService.instance.authClient,
      onLoginSuccess: (_) {},
    );
    return RemoteApiService.instance.isAuthenticated;
  }

  @override
  Future<AuthKitDecision> confirm(
    AuthKitRequestDetails details,
  ) async {
    final context = Get.overlayContext;
    if (context == null) return AuthKitDecision.dismissed;
    return AuthKitConfirmDialog.show(context, details: details);
  }

  @override
  void notifyFailure(String errorCode) {
    NotificationService.instance.error(
      'appAuthRequestTitle'.tr,
      _describeError(errorCode),
    );
  }

  @override
  Future<void> activateApp(String bundleId) => activateAppByBundleId(bundleId);

  static String _describeError(String errorCode) {
    switch (errorCode) {
      case AuthKitErrorCodes.authorizationExpired:
        return 'appAuthErrorExpired'.tr;
      case AuthKitErrorCodes.authorizationNotFound:
        return 'appAuthErrorNotFound'.tr;
      case AuthKitErrorCodes.serverUnavailable:
        return 'appAuthErrorServerUnavailable'.tr;
      case AuthKitErrorCodes.desktopNotLoggedIn:
        return 'appAuthErrorNotLoggedIn'.tr;
      default:
        return 'appAuthErrorGeneric'.tr;
    }
  }
}
