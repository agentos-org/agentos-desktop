import 'package:agentos_auth/agentos_auth.dart';

/// Context path under which `agentos-web` is served on the AgentOS gateway.
const webConsoleBasePath = '/agentos-web';

/// Builds a link into the AgentOS web console of the given server.
///
/// [path] is relative to [webConsoleBasePath], e.g. `/user`. Returns null when [serverAddress]
/// is empty so callers can disable the entry instead of opening a broken link.
String? buildWebConsoleUrl(
  String? serverAddress, {
  String path = '/user',
  Map<String, String>? query,
}) {
  final base = serverAddress == null ? '' : trimServerAddress(serverAddress);
  if (base.isEmpty) return null;

  final normalizedPath = path.startsWith('/') ? path : '/$path';
  final uri = Uri.parse('$base$webConsoleBasePath$normalizedPath');
  if (query == null || query.isEmpty) return uri.toString();
  return uri.replace(queryParameters: query).toString();
}

/// What the finance section of the web console should open right after it is shown.
///
/// The values of [queryValue] are sent as the `action` of the web console deep link. The desktop
/// only asks: a web version that does not know an action simply shows the finance section.
enum FinanceWebAction {
  /// Only show the finance section.
  none(null),

  /// Open the "change plan" dialog with the list of plans.
  upgrade('upgrade'),

  /// Open the "top up" dialog. Web versions without this action just show the finance section,
  /// where the user can press the top-up button.
  recharge('recharge'),

  /// Open the account spending details dialog. Web versions without this action just show the
  /// finance section.
  usageDetails('usage-details');

  const FinanceWebAction(this.queryValue);

  /// Value of the `action` query parameter, or null when no action is requested.
  final String? queryValue;
}

/// What the account section of the web console should open right after it is shown.
///
/// Same contract as [FinanceWebAction]: an unknown action only shows the account section.
enum AccountWebAction {
  /// Only show the account section.
  none(null),

  /// Open the benefit card savings details dialog.
  savingsDetails('savings-details');

  const AccountWebAction(this.queryValue);

  /// Value of the `action` query parameter, or null when no action is requested.
  final String? queryValue;
}

/// Link to the finance section of the web settings, optionally opening a dialog right away.
///
/// The `/user` entry asks the user to log in on the web first when there is no web session yet and
/// then returns to this link.
String? buildFinanceWebUrl(
  String? serverAddress, {
  FinanceWebAction action = FinanceWebAction.none,
}) => _buildSettingsWebUrl(
  serverAddress,
  section: 'finance',
  action: action.queryValue,
);

/// Link to the account section of the web settings, optionally opening a dialog right away.
///
/// The benefit cards (and with them what they saved and the savings details) are shown there, not
/// in the finance section. The same web login rule as [buildFinanceWebUrl] applies.
String? buildAccountWebUrl(
  String? serverAddress, {
  AccountWebAction action = AccountWebAction.none,
}) => _buildSettingsWebUrl(
  serverAddress,
  section: 'account',
  action: action.queryValue,
);

String? _buildSettingsWebUrl(
  String? serverAddress, {
  required String section,
  String? action,
}) => buildWebConsoleUrl(
  serverAddress,
  path: '/user',
  query: {
    'app': 'settings',
    'section': section,
    if (action != null) 'action': action,
  },
);
