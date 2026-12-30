import 'dart:convert';
import 'dart:io';

import 'package:agentos_api/agentos_api.dart' show AuthKitErrorCodes;
import 'package:http/http.dart' as http;

import 'authkit_api.dart';
import 'authkit_models.dart';

/// Interaction between Desktop and the AgentOS Server authorization request API (S3/S4).
///
/// See the third-party client OAuth2 login and trusted client authorization integration guide, section 4.2, for the contract.
abstract class AuthKitRemote {
  String get description;

  Future<AuthKitRequestDetails> fetchRequest(String requestId);

  Future<AuthKitSubmission> submitDecision({
    required String requestId,
    required bool approved,
  });

  Future<List<AuthKitGrant>> listGrants();

  Future<void> revokeGrant(String thirdPartyClientId);

  void dispose() {}
}

/// Connects to the real AgentOS Server.
///
/// Accessed with Desktop's own session credentials (`agentos-auth`), which must not leak to the SDK
/// or third parties (migration plan section 8).
class ServerAuthKitRemote implements AuthKitRemote {
  ServerAuthKitRemote({
    required this.baseUrlProvider,
    required this.accessTokenProvider,
    http.Client? client,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  static const Duration _timeout = Duration(seconds: 10);

  final String? Function() baseUrlProvider;
  final String? Function() accessTokenProvider;

  final http.Client _client;
  final bool _ownsClient;

  @override
  String get description => 'server(${baseUrlProvider() ?? 'not-logged-in'})';

  @override
  Future<AuthKitRequestDetails> fetchRequest(String requestId) async {
    final json = await _getJson(_requestUri(requestId), headers: _authHeaders());
    return AuthKitRequestDetails.fromJson(requestId, json);
  }

  @override
  Future<AuthKitSubmission> submitDecision({
    required String requestId,
    required bool approved,
  }) async {
    final json = await _postJson(
      _decisionUri(requestId, approved: approved),
      headers: _authHeaders(),
    );
    return AuthKitSubmission.fromJson(json);
  }

  @override
  Future<List<AuthKitGrant>> listGrants() async {
    final uri = _grantsUri();
    http.Response response;
    try {
      response = await _client
          .get(uri, headers: _jsonHeaders(_authHeaders()))
          .timeout(_timeout);
    } catch (e) {
      throw AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        '$e',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        'HTTP ${response.statusCode}',
      );
    }

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return _parseGrantListFromBody(decoded);
    } on AuthKitApiException catch (e) {
      throw AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        e.message,
      );
    } catch (e) {
      throw AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        'Malformed response: $e',
      );
    }
  }

  @override
  Future<void> revokeGrant(String thirdPartyClientId) async {
    await _delete(_grantUri(thirdPartyClientId), headers: _authHeaders());
  }

  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    Map<String, String>? headers,
  }) async {
    return _send(() => _client.get(uri, headers: _jsonHeaders(headers)));
  }

  Future<Map<String, dynamic>> _postJson(
    Uri uri, {
    Map<String, String>? headers,
  }) async {
    return _send(() => _client.post(uri, headers: _jsonHeaders(headers)));
  }

  Future<void> _delete(
    Uri uri, {
    Map<String, String>? headers,
  }) async {
    http.Response response;
    try {
      response = await _client
          .delete(uri, headers: _jsonHeaders(headers))
          .timeout(_timeout);
    } catch (e) {
      throw AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        '$e',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        'HTTP ${response.statusCode}',
      );
    }

    if (response.bodyBytes.isEmpty) return;

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) {
        AuthKitApi.parsePayload(Map<String, dynamic>.from(decoded));
      }
    } on AuthKitApiException catch (e) {
      throw AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        e.message,
      );
    }
  }

  List<AuthKitGrant> _parseGrantListFromBody(dynamic decoded) {
    if (decoded is List) {
      return _parseGrantList(decoded);
    }
    if (decoded is! Map) return const [];

    final root = Map<String, dynamic>.from(decoded);
    if (root.containsKey('data')) {
      final code = root['code'];
      if (code is int && code != 0 && code != 200) {
        final message = (root['msg'] as String?) ??
            (root['message'] as String?) ??
            'Server error $code';
        throw AuthKitApiException(message, businessCode: code);
      }
      return _parseGrantListFromBody(root['data']);
    }

    return _parseGrantList(root);
  }

  List<AuthKitGrant> _parseGrantList(dynamic raw) {
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((entry) => AuthKitGrant.fromJson(
                Map<String, dynamic>.from(entry),
              ))
          .where((grant) => grant.clientId.isNotEmpty)
          .toList();
    }
    if (raw is! Map) return const [];

    final map = Map<String, dynamic>.from(raw);
    if (map.containsKey('grants')) {
      return _parseGrantList(map['grants']);
    }
    if (map.containsKey('items')) {
      return _parseGrantList(map['items']);
    }
    return const [];
  }

  Future<Map<String, dynamic>> _send(
    Future<http.Response> Function() request,
  ) async {
    http.Response response;
    try {
      response = await request().timeout(_timeout);
    } catch (e) {
      throw AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        '$e',
      );
    }

    if (response.statusCode == 404) {
      throw const AuthKitException(
        AuthKitErrorCodes.authorizationNotFound,
      );
    }
    if (response.statusCode == 409 || response.statusCode == 410) {
      throw const AuthKitException(
        AuthKitErrorCodes.authorizationExpired,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        'HTTP ${response.statusCode}',
      );
    }

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final root = Map<String, dynamic>.from(decoded as Map);
      return AuthKitApi.parsePayload(root);
    } on AuthKitApiException catch (e) {
      throw AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        e.message,
      );
    } catch (e) {
      throw AuthKitException(
        AuthKitErrorCodes.serverUnavailable,
        'Malformed response: $e',
      );
    }
  }

  Map<String, String> _authHeaders() {
    final token = accessTokenProvider();
    if (token == null || token.isEmpty) {
      throw const AuthKitException(
        AuthKitErrorCodes.desktopNotLoggedIn,
      );
    }
    return {HttpHeaders.authorizationHeader: 'Bearer $token'};
  }

  Map<String, String> _jsonHeaders(Map<String, String>? extra) => {
        HttpHeaders.contentTypeHeader: 'application/json',
        HttpHeaders.acceptHeader: 'application/json',
        ...?extra,
      };

  Uri _requestUri(String requestId) => _resolve(
        AuthKitApi.requestPath(requestId),
      );

  Uri _decisionUri(String requestId, {required bool approved}) => _resolve(
        AuthKitApi.decisionPath(requestId, approved: approved),
      );

  Uri _grantsUri() => _resolve(AuthKitApi.grantsPrefix);

  Uri _grantUri(String thirdPartyClientId) =>
      _resolve(AuthKitApi.grantPath(thirdPartyClientId));

  Uri _resolve(String path) {
    final base = baseUrlProvider();
    if (base == null || base.isEmpty) {
      throw const AuthKitException(
        AuthKitErrorCodes.desktopNotLoggedIn,
      );
    }
    final normalized = base.endsWith('/') ? base : '$base/';
    return Uri.parse('$normalized$path');
  }

  @override
  void dispose() {
    if (_ownsClient) _client.close();
  }
}
