import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../services/finance/finance_models.dart';
import '../../../services/finance/finance_repository.dart';
import '../../../services/finance/remote_finance_repository.dart';
import '../../../services/remote/model/account.dart';
import '../../../services/remote/web_console_url.dart';
import '../../../services/system/notification_service.dart';
import '../controllers/benefit_card_controller.dart';
import '../controllers/finance_controller.dart';
import '../dialog/pay_as_you_go_dialog.dart';
import '../widgets/account_avatar.dart';
import '../widgets/account_card_parts.dart';
import '../widgets/pay_as_you_go_text.dart';
import '../widgets/settings_card.dart';
import 'account_balance_card.dart';
import 'account_benefit_card.dart';
import 'account_plan_card.dart';

/// Opens a link in the system browser; returns false when it could not be opened.
typedef ExternalUrlOpener = Future<bool> Function(Uri uri);

Future<bool> _openInSystemBrowser(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// The "Account" page of the settings, shown while logged in.
///
/// Layout, top to bottom:
/// 1. a compact identity card (avatar, name, contact, a link to the web version, log out),
/// 2. the balance card (balance, spending, pay-as-you-go),
/// 3. the plan card (plan, quota, auto-renew),
/// 4. the benefit card (what the benefit cards saved, BaseUrl, models and the API keys, which can
///    be created, renamed, re-quota-ed and deleted in place), shown only while the user has
///    benefit cards or savings.
///
/// Changing the plan, topping up and the detail lists (spending, savings) are done on the web;
/// those buttons open the web console in the browser, straight at the final dialog when the web
/// version supports it: the plan and top-up buttons and the spending details open the matching
/// dialog of the finance section, and the savings details open the savings dialog of the account
/// section, which is where the web version shows the benefit cards. A web version that does not
/// know the requested dialog just shows the section. The icon in the identity card opens the
/// finance section without asking for a dialog.
/// The billing data is reloaded when the user comes back from the web.
/// When the connected server has no billing API (self-hosted), only the identity card is shown.
/// The benefit card loads on its own: a failure there never hides the balance or the plan.
class AccountPanel extends StatefulWidget {
  final Account? account;
  final bool isLoadingAccount;

  /// Server the user is logged in to; used for the avatar and for the web links.
  final String? serverAddress;
  final String? accessToken;

  final VoidCallback onLogout;

  /// Retries loading the account profile after a failure.
  final VoidCallback onReloadAccount;

  /// Called once, the first time the balance and plan cards are shown for this panel. The settings
  /// app uses it to give the window the height those cards need.
  final VoidCallback? onBillingReady;

  /// Billing data source; defaults to the remote server. Overridable for tests.
  final FinanceRepository? repository;

  /// Browser launcher; overridable for tests.
  final ExternalUrlOpener? openUrl;

  const AccountPanel({
    super.key,
    required this.account,
    required this.isLoadingAccount,
    required this.serverAddress,
    required this.accessToken,
    required this.onLogout,
    required this.onReloadAccount,
    this.onBillingReady,
    this.repository,
    this.openUrl,
  });

  @override
  State<AccountPanel> createState() => _AccountPanelState();
}

class _AccountPanelState extends State<AccountPanel>
    with WidgetsBindingObserver {
  late final FinanceRepository _repository;
  late final FinanceController _finance;
  late final BenefitCardController _benefitCards;

  /// Set after sending the user to the web; the data is reloaded when the app is focused again.
  bool _awaitingWebReturn = false;

  /// Whether [AccountPanel.onBillingReady] has been called for this panel.
  bool _billingReadyNotified = false;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? RemoteFinanceRepository();
    _finance = FinanceController(_repository);
    _benefitCards = BenefitCardController(_repository);
    _finance.addListener(_notifyBillingReady);
    WidgetsBinding.instance.addObserver(this);
    _reload();
  }

  /// Loads everything the page shows below the identity card.
  void _reload() {
    _finance.load();
    _benefitCards.load();
  }

  void _notifyBillingReady() {
    if (_billingReadyNotified || _finance.state != FinanceLoadState.ready) {
      return;
    }
    _billingReadyNotified = true;
    widget.onBillingReady?.call();
  }

  @override
  void didUpdateWidget(covariant AccountPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.serverAddress != widget.serverAddress) {
      _reload();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingWebReturn) {
      _awaitingWebReturn = false;
      _reload();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _finance.removeListener(_notifyBillingReady);
    _finance.dispose();
    _benefitCards.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- actions

  /// Opens the finance section of the web settings, optionally asking for a dialog.
  Future<void> _openFinancePage(FinanceWebAction action) =>
      _openWebUrl(buildFinanceWebUrl(widget.serverAddress, action: action));

  /// Opens the account section of the web settings (where it shows the benefit cards),
  /// optionally asking for a dialog.
  Future<void> _openAccountPage(AccountWebAction action) =>
      _openWebUrl(buildAccountWebUrl(widget.serverAddress, action: action));

  /// Opens [url] in the browser; null means there is no server to link to.
  ///
  /// On success the data is reloaded once the user is back in the app, on failure a toast says
  /// the page could not be opened.
  Future<void> _openWebUrl(String? url) async {
    var opened = false;
    if (url != null) {
      try {
        opened = await (widget.openUrl ?? _openInSystemBrowser)(Uri.parse(url));
      } catch (_) {
        opened = false;
      }
    }
    if (opened) {
      _awaitingWebReturn = true;
    } else {
      NotificationService.instance.error(
        'acctOpenWebFailed'.tr,
        'cannotOpenBrowser'.tr,
      );
    }
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String okText,
    bool danger = false,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Text(
            message,
            style: const TextStyle(fontSize: 14, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('cancel'.tr),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: danger
                  ? SettingsPalette.red
                  : SettingsPalette.blue,
              foregroundColor: Colors.white,
            ),
            child: Text(okText),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _onAutoRenewChanged(bool enabled) async {
    final confirmed = await _confirm(
      title: enabled
          ? 'acctAutoRenewEnableTitle'.tr
          : 'acctAutoRenewDisableTitle'.tr,
      message: enabled
          ? 'acctAutoRenewEnableMsg'.tr
          : 'acctAutoRenewDisableMsg'.tr,
      okText: enabled
          ? 'acctAutoRenewEnableOk'.tr
          : 'acctAutoRenewDisableOk'.tr,
      danger: !enabled,
    );
    if (!confirmed || !mounted) return;

    final error = await _finance.setAutoRenew(enabled);
    if (error == null) {
      NotificationService.instance.success(
        'acctAutoRenew'.tr,
        enabled ? 'acctAutoRenewOnMsg'.tr : 'acctAutoRenewOffMsg'.tr,
      );
    } else {
      NotificationService.instance.error('acctUpdateFailed'.tr, error);
    }
  }

  Future<void> _showPayAsYouGoDialog(PayAsYouGoStrategy initial) async {
    final changed = await PayAsYouGoDialog.show(
      context,
      controller: _finance,
      initial: initial,
    );
    if (!changed) return;

    final strategy = _finance.payAsYouGo?.strategy ?? PayAsYouGoStrategy.off;
    NotificationService.instance.success(
      'acctPayAsYouGo'.tr,
      strategy.isEnabled
          ? 'acctPaygEnabledMsg'.trParams({
              'strategy': payAsYouGoStrategyName(strategy),
            })
          : 'acctPaygDisabledMsg'.tr,
    );
  }

  void _onPayAsYouGoChanged(bool enabled) {
    _showPayAsYouGoDialog(
      enabled ? PayAsYouGoStrategy.defaultSelection : PayAsYouGoStrategy.off,
    );
  }

  void _onPayAsYouGoStrategyTap() {
    final current = _finance.payAsYouGo?.strategy ?? PayAsYouGoStrategy.off;
    _showPayAsYouGoDialog(
      current.isEnabled ? current : PayAsYouGoStrategy.defaultSelection,
    );
  }

  Future<void> _copyBaseUrl(String baseUrl) async {
    await Clipboard.setData(ClipboardData(text: baseUrl));
    NotificationService.instance.success(
      'acctBenefitTitle'.tr,
      'acctBenefitBaseUrlCopied'.tr,
    );
  }

  /// Copies the name of a benefit card model (without its vendor) and just says it worked.
  Future<void> _copyModelName(String name) async {
    await Clipboard.setData(ClipboardData(text: name));
    NotificationService.instance.success(
      'acctBenefitTitle'.tr,
      'acctBenefitModelCopied'.tr,
    );
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ListenableBuilder(
            listenable: Listenable.merge([_finance, _benefitCards]),
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _AccountHeaderCard(
                  account: widget.account,
                  isLoading: widget.isLoadingAccount,
                  serverAddress: widget.serverAddress,
                  accessToken: widget.accessToken,
                  onLogout: widget.onLogout,
                  onReload: widget.onReloadAccount,
                  // The web version only has something to show while the billing cards are.
                  onOpenWeb: _finance.state == FinanceLoadState.ready
                      ? () => _openFinancePage(FinanceWebAction.none)
                      : null,
                  isReloadingBilling: _finance.isRefreshing,
                ),
                ..._buildBilling(context),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildBilling(BuildContext context) {
    switch (_finance.state) {
      case FinanceLoadState.unsupported:
        return const [];
      case FinanceLoadState.idle:
      case FinanceLoadState.loading:
        return const [
          SizedBox(height: 16),
          SettingsCard(
            child: SizedBox(
              height: 96,
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
        ];
      case FinanceLoadState.error:
        return [
          const SizedBox(height: 16),
          _FinanceErrorCard(
            message: _finance.errorMessage ?? '',
            onRetry: _reload,
          ),
        ];
      case FinanceLoadState.ready:
        return _buildReady(context);
    }
  }

  /// Balance first (what you can spend), then the plan (what you get for it), then the benefit
  /// cards (what the plan's extras save).
  List<Widget> _buildReady(BuildContext context) {
    final notice =
        _finance.refreshError ??
        (_finance.hasPartialFailure ? 'acctPartialFailed'.tr : null);

    return [
      if (notice != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            notice,
            style: const TextStyle(fontSize: 12, color: SettingsPalette.orange),
          ),
        ),
      const SizedBox(height: 16),
      AccountBalanceCard(
        controller: _finance,
        onRecharge: () => _openFinancePage(FinanceWebAction.recharge),
        onOpenUsageDetails: () =>
            _openFinancePage(FinanceWebAction.usageDetails),
        onPayAsYouGoChanged: _onPayAsYouGoChanged,
        onPayAsYouGoStrategyTap: _onPayAsYouGoStrategyTap,
      ),
      const SizedBox(height: 16),
      AccountPlanCard(
        controller: _finance,
        onChangePlan: () => _openFinancePage(FinanceWebAction.upgrade),
        onAutoRenewChanged: _onAutoRenewChanged,
      ),
      if (_benefitCards.isVisible) ...[
        const SizedBox(height: 16),
        AccountBenefitCard(
          controller: _benefitCards,
          serverAddress: widget.serverAddress,
          onOpenSavingsDetails: () =>
              _openAccountPage(AccountWebAction.savingsDetails),
          onRetry: _benefitCards.load,
          onCopyBaseUrl: _copyBaseUrl,
          onCopyModelName: _copyModelName,
        ),
      ],
    ];
  }
}

/// Compact identity card: who is logged in, plus the log out button.
class _AccountHeaderCard extends StatelessWidget {
  final Account? account;
  final bool isLoading;
  final String? serverAddress;
  final String? accessToken;
  final VoidCallback onLogout;
  final VoidCallback onReload;

  /// Opens the web version; null hides the icon.
  final VoidCallback? onOpenWeb;

  /// While the billing data reloads, a spinner takes the place of the web icon.
  final bool isReloadingBilling;

  const _AccountHeaderCard({
    required this.account,
    required this.isLoading,
    required this.serverAddress,
    required this.accessToken,
    required this.onLogout,
    required this.onReload,
    required this.onOpenWeb,
    required this.isReloadingBilling,
  });

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Row(
        children: [
          Expanded(child: _buildIdentity(context)),
          const SizedBox(width: 16),
          if (onOpenWeb != null) ...[
            _buildWebLink(),
            const SizedBox(width: 8),
          ],
          OutlinedButton.icon(
            onPressed: onLogout,
            icon: const Icon(Icons.logout, size: 16),
            label: Text('logout'.tr),
            style: OutlinedButton.styleFrom(
              foregroundColor: SettingsPalette.red,
              side: BorderSide(
                color: SettingsPalette.red.withValues(alpha: 0.45),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              minimumSize: Size.zero,
              textStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The one icon next to log out: opens the web version (same icon as "Top up" and "Change plan").
  Widget _buildWebLink() {
    if (isReloadingBilling) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    return WebLinkIconButton(
      tooltip: 'acctOpenWebVersion'.tr,
      onPressed: onOpenWeb,
    );
  }

  Widget _buildIdentity(BuildContext context) {
    final palette = SettingsPalette.of(context);
    final profile = account;

    if (isLoading) {
      return Row(
        children: [
          AccountAvatar(
            avatarPath: null,
            serverAddress: serverAddress,
            accessToken: accessToken,
          ),
          const SizedBox(width: 14),
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ],
      );
    }

    if (profile == null) {
      return Row(
        children: [
          AccountAvatar(
            avatarPath: null,
            serverAddress: serverAddress,
            accessToken: accessToken,
          ),
          const SizedBox(width: 14),
          Flexible(
            child: Text(
              'loadUserInfoFailed'.tr,
              style: TextStyle(fontSize: 14, color: palette.secondaryText),
            ),
          ),
          TextButton(onPressed: onReload, child: Text('retry'.tr)),
        ],
      );
    }

    final mobile = profile.mobile?.trim() ?? '';
    final email = profile.email.trim();
    final displayName = profile.name.trim().isNotEmpty
        ? profile.name.trim()
        : (email.isNotEmpty ? email : mobile);

    return Row(
      children: [
        AccountAvatar(
          avatarPath: profile.avatar,
          serverAddress: serverAddress,
          accessToken: accessToken,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: palette.primaryText,
                ),
              ),
              if (email.isNotEmpty || mobile.isNotEmpty) ...[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 16,
                  runSpacing: 2,
                  children: [
                    if (email.isNotEmpty)
                      _ContactItem(icon: Icons.email_outlined, text: email),
                    if (mobile.isNotEmpty)
                      _ContactItem(icon: Icons.phone_outlined, text: mobile),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ContactItem extends StatelessWidget {
  final IconData icon;
  final String text;

  const _ContactItem({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: palette.tertiaryText),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: palette.secondaryText),
          ),
        ),
      ],
    );
  }
}

class _FinanceErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _FinanceErrorCard({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final palette = SettingsPalette.of(context);
    return SettingsCard(
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: SettingsPalette.red, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'acctFinanceLoadFailed'.tr,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: palette.primaryText,
                  ),
                ),
                if (message.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      message,
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.tertiaryText,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          TextButton(onPressed: onRetry, child: Text('retry'.tr)),
        ],
      ),
    );
  }
}
