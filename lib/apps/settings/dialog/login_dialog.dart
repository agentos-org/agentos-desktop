import 'dart:async';

import 'package:agentos_auth/agentos_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../kernel/event/event_bus.dart';
import '../../../kernel/event/events.dart';
import '../../../services/remote/remote_api_service.dart';
import '../../../services/system/env_config_service.dart';
import '../../../services/system/notification_service.dart';

/// OAuth2 login dialog
class LoginDialog extends StatefulWidget {
  final AuthClient? authClient;
  final Function(AuthClient) onLoginSuccess;

  const LoginDialog({
    super.key,
    this.authClient,
    required this.onLoginSuccess,
  });

  static Future<void> show(
    BuildContext context, {
    AuthClient? authClient,
    required Function(AuthClient) onLoginSuccess,
  }) async {
    await showDialog(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black38,
      builder: (context) => LoginDialog(
        authClient: authClient,
        onLoginSuccess: onLoginSuccess,
      ),
    );
  }

  @override
  State<LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<LoginDialog> {
  final _customServerController = TextEditingController();
  bool _isLoading = false;
  bool _showAdvanced = false;
  bool _useCustomServer = false;
  AuthClient? _activeAuthClient;

  @override
  void initState() {
    super.initState();
    final config = EnvConfigService.instance;
    _useCustomServer = config.useCustomServer;
    _customServerController.text = config.customServerAddress;
    if (_useCustomServer) {
      _showAdvanced = true;
    }
  }

  @override
  void dispose() {
    if (_isLoading) {
      unawaited(_activeAuthClient?.cancelOAuthLogin());
    }
    _customServerController.dispose();
    super.dispose();
  }

  Future<void> _handleOAuthLogin() async {
    final serverAddress = EnvConfigService.instance.serverAddress;

    final authClient = widget.authClient ?? AuthClient();
    _activeAuthClient = authClient;

    setState(() => _isLoading = true);

    try {
      await authClient.loginWithOAuth(
        serverAddress: serverAddress,
        openAuthorizationUrl: (url) async {
          final uri = Uri.parse(url);
          final launched = await launchUrl(
            uri,
            mode: LaunchMode.externalApplication,
          );
          if (!launched) {
            throw Exception('cannotOpenBrowser'.tr);
          }
        },
      );

      RemoteApiService.instance.setAuthClient(authClient);

      if (mounted) {
        Navigator.of(context).pop();
        widget.onLoginSuccess(authClient);
        eventBus.emit<AuthEvent>(AuthLoginEvent());
        NotificationService.instance.success('loginSuccess'.tr, 'welcomeBack'.tr);
      }
    } catch (e) {
      if (e is OAuthLoginCancelledException) {
        return;
      }
      NotificationService.instance.error('loginFailed'.tr, e.toString());
    } finally {
      _activeAuthClient = null;
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _onUseCustomServerChanged(bool? value) {
    if (value == null) return;
    setState(() => _useCustomServer = value);
    EnvConfigService.instance.setUseCustomServer(value);
  }

  void _onCustomServerAddressChanged(String value) {
    EnvConfigService.instance.setCustomServerAddress(value.trim());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final titleColor = isDark ? Colors.white : null;
    final subtitleColor = isDark ? Colors.white70 : Colors.grey;
    final closeIconColor = isDark ? Colors.white70 : null;

    return PopScope(
      onPopInvokedWithResult: (didPop, result) {
        if (didPop && _isLoading) {
          unawaited(_activeAuthClient?.cancelOAuthLogin());
        }
      },
      child: Dialog(
        backgroundColor: bgColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        child: Container(
          width: 480,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF007AFF)
                          .withValues(alpha: isDark ? 0.25 : 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.person,
                      color: Color(0xFF007AFF),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'login'.tr,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: titleColor,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'oauthLoginHint'.tr,
                          style: TextStyle(
                            fontSize: 13,
                            color: subtitleColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, size: 20, color: closeIconColor),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _isLoading ? null : _handleOAuthLogin,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF007AFF),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    shape: const StadiumBorder(),
                    elevation: 0,
                  ),
                  icon: _isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        )
                      : const Icon(Icons.open_in_browser, size: 20),
                  label: Text(
                    _isLoading ? 'oauthLoggingIn'.tr : 'oauthLoginButton'.tr,
                  ),
                ),
              ),
              _buildAdvancedSection(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAdvancedSection() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final arrowColor = isDark ? Colors.white38 : Colors.grey.shade400;
    final labelColor = isDark ? Colors.white70 : Colors.grey.shade600;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        GestureDetector(
          onTap: () => setState(() => _showAdvanced = !_showAdvanced),
          behavior: HitTestBehavior.opaque,
          child: Center(
            child: AnimatedRotation(
              turns: _showAdvanced ? 0.5 : 0,
              duration: const Duration(milliseconds: 200),
              child: Icon(Icons.expand_more, size: 18, color: arrowColor),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: _showAdvanced
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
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
                              'customServer'.tr,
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
                        decoration: InputDecoration(
                          hintText: 'https://your-server.com',
                          hintStyle: TextStyle(
                            color:
                                isDark ? Colors.white54 : Colors.grey.shade400,
                          ),
                          prefixIcon: Icon(
                            Icons.dns_outlined,
                            size: 20,
                            color: isDark ? Colors.white54 : null,
                          ),
                          filled: true,
                          fillColor: isDark
                              ? const Color(0xFF1C1C1E)
                              : Colors.grey.shade100,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}
