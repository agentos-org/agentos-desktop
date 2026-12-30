import 'package:http/http.dart' as http;

import '../../shared/logging/app_logger.dart';

/// Outbound callback delivery initiated by Desktop.
///
/// After the authorization decision is submitted, AgentOS Server returns a third-party callback address that already carries `code`+`state` (or
/// `error`+`state`), which Desktop opens actively. This way the third-party
/// Server does not need to be able to reach the intranet Desktop (guide section 6).
///
/// Security constraints (migration plan section 8):
/// - the target address can only come from the Server's submission response, and is not accepted from the Client / SDK
/// - logs only record scheme/host/path, not the query (which contains `code` and `state`)
class AuthKitCallbackDispatcher {
  AuthKitCallbackDispatcher({http.Client? client})
      : _client = client ?? http.Client(),
        _ownsClient = client == null;

  static final _logger =
      AppLogger.getLogger('AuthKitCallbackDispatcher');

  static const Duration _timeout = Duration(seconds: 15);

  final http.Client _client;
  final bool _ownsClient;

  /// Open [callbackUrl], returning whether it was received normally by the third-party Server.
  ///
  /// A failure does not throw: the authorization decision has already landed on the Server side and the callback only notifies the third party;
  /// the third-party Client still learns the result through its own Server's transaction state.
  Future<bool> dispatch(String callbackUrl) async {
    final uri = Uri.tryParse(callbackUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      _logger.warning('callback address unavailable, skipping delivery');
      return false;
    }

    final redacted = '${uri.scheme}://${uri.host}${uri.path}';
    try {
      final response = await _client.get(uri).timeout(_timeout);
      final ok = response.statusCode >= 200 && response.statusCode < 400;
      if (ok) {
        _logger.info('callback delivered $redacted (${response.statusCode})');
      } else {
        _logger.warning('callback rejected $redacted (${response.statusCode})');
      }
      return ok;
    } catch (e) {
      _logger.warning('callback delivery failed $redacted: $e');
      return false;
    }
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
