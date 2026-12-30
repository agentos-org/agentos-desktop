/// Trusted client authorization API paths and response parsing of AgentOS Server.
///
/// Contract source: the third-party client OAuth2 login and trusted client authorization integration guide (an external document),
/// section 4.2 (Desktop/Mobile query and confirm).
class AuthKitApi {
  AuthKitApi._();

  /// Path prefix relative to [RemoteApiService.apiBaseUrl].
  static const String requestsPrefix =
      'api/v1/third/oauth2/app-authorization-requests';

  static String requestPath(String requestId) =>
      '$requestsPrefix/${Uri.encodeComponent(requestId)}';

  static String decisionPath(String requestId, {required bool approved}) {
    final base = '$requestsPrefix/${Uri.encodeComponent(requestId)}/decision';
    return '$base?approved=$approved';
  }

  static const String grantsPrefix = 'api/v1/third/oauth2/app-grants';

  static String grantPath(String thirdPartyClientId) =>
      '$grantsPrefix/${Uri.encodeComponent(thirdPartyClientId)}';

  /// Parse the AgentOS unified response `{code, msg|message, data}`.
  ///
  /// When [unwrapEnvelope] is false it is handled as flat JSON (compatible with the old harness format).
  static Map<String, dynamic> parsePayload(
    Map<String, dynamic> json, {
    bool unwrapEnvelope = true,
  }) {
    if (!unwrapEnvelope) return json;

    if (!json.containsKey('data')) {
      return json;
    }

    final code = json['code'];
    if (code is int && code != 0 && code != 200) {
      final message = (json['msg'] as String?) ??
          (json['message'] as String?) ??
          'Server error $code';
      throw AuthKitApiException(message, businessCode: code);
    }

    final data = json['data'];
    if (data is Map<String, dynamic>) {
      return data;
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return const <String, dynamic>{};
  }
}

/// Thrown when the business layer returns a non-success `code` (HTTP is still 2xx).
class AuthKitApiException implements Exception {
  const AuthKitApiException(this.message, {this.businessCode});

  final String message;
  final int? businessCode;

  @override
  String toString() =>
      'AuthKitApiException($businessCode: $message)';
}
