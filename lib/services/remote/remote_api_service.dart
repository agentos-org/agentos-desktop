import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:agentos_auth/agentos_auth.dart';
import '../../shared/logging/app_logger.dart';
import '../../kernel/event/event_bus.dart';
import '../../kernel/event/events.dart';
import '../system/env_config_service.dart';
import 'remote_api_exception.dart';
import 'token_refresh_result.dart';
import 'model/base_response.dart';
import 'model/account.dart';
import 'model/remote_model_dto.dart';
import 'interceptors/log_interceptor.dart';
import 'interceptors/error_interceptor.dart';

/// Remote API service
/// 
/// Sends requests using the server address and token from the auth project
/// If not authenticated or there is no server address, the request fails
class RemoteApiService {
  static RemoteApiService? _instance;
  static RemoteApiService get instance => _instance ??= RemoteApiService._();

  RemoteApiService._();

  /// Remote server address (AgentOS gateway), without a trailing slash, convenient for joining paths.
  /// Read from EnvConfigService; the default address or a user-defined address.
  static String get serverAddress => EnvConfigService.instance.serverAddress;

  static final Logger _logger = AppLogger.getLogger('RemoteApiService');

  /// Log interceptor
  late final LogInterceptor _logInterceptor = LogInterceptor(
    logger: _logger,
    logRequestHeaders: true,
    logResponseHeaders: false,
    logRequestBody: true,
    logResponseBody: true,
  );

  /// Error interceptor
  late final ErrorInterceptor _errorInterceptor = ErrorInterceptor(
    logger: _logger,
  );

  /// Token refresh lock, to prevent concurrent refreshes
  Completer<TokenRefreshResult>? _refreshCompleter;

  /// AuthClient instance
  AuthClient? _authClient;

  /// AuthClient currently in use (may be null)
  AuthClient? get authClient => _authClient;

  /// Set the AuthClient
  void setAuthClient(AuthClient client) {
    _authClient = client;
    final serverAddress = client.currentServerAddress;
    _logger.info('Set AuthClient${serverAddress != null ? ': $serverAddress' : ''}');
  }

  /// Clear the AuthClient
  void clearAuthClient() {
    _authClient = null;
    _logger.info('Clear AuthClient');
  }

  /// Whether authenticated
  bool get isAuthenticated => 
      _authClient != null && 
      _authClient!.isAuthenticated && 
      _authClient!.currentServerAddress != null;

  /// Get the API base address
  ///
  /// If not authenticated or there is no server address, throw a [RemoteAuthException]
  String get apiBaseUrl {
    if (!isAuthenticated || _authClient!.currentServerAddress == null) {
      throw RemoteAuthException(
        RemoteAuthFailure.notAuthenticated,
        'notAuthenticatedOrServerUnavailable'.tr,
      );
    }

    return serverApiBase(_authClient!.currentServerAddress!);
  }

  /// baseUrl used when writing platform remote models to the Kernel.
  ///
  /// The server `/modelkit/system/models` does not send baseUrl, so the client assembles the OpenAI-compatible root path `{apiBaseUrl}/v1`
  /// from the current logged-in gateway address; ModelKit / AgentKit
  /// then append `/chat/completions`, `/embeddings`, etc. by task.
  String get platformRemoteModelBaseUrl => '$apiBaseUrl/v1';

  /// Get the request headers with authentication
  Map<String, String> get jsonHeaders {
    final headers = <String, String>{
      HttpHeaders.contentTypeHeader: 'application/json',
      HttpHeaders.acceptHeader: 'application/json',
    };
    
    // If authenticated, add the Authorization header
    if (isAuthenticated && _authClient!.currentToken != null) {
      headers[HttpHeaders.authorizationHeader] = 
          'Bearer ${_authClient!.currentToken!.accessToken}';
    }
    
    return headers;
  }

  /// Root address of the remote agentos-server API (including `/agentos-server`)
  String get _oauthServerBaseUrl => apiBaseUrl;

  /// Get the remote server address (if authenticated)
  String? get remoteServerAddress =>
      isAuthenticated ? _authClient!.currentServerAddress : null;


  /// Refresh access_token actively or passively (shared by the 401 retry and the scheduled refresh).
  ///
  /// Only [TokenRefreshResult.sessionExpired] discards the login. A temporary failure (offline,
  /// DNS, timeout, server error) keeps the session so a later attempt can succeed.
  Future<TokenRefreshResult> refreshAccessToken() => _tryRefreshToken();

  /// Try to refresh the Token
  ///
  /// Use a Completer to prevent concurrent refreshes: when several requests hit 401 at the same time,
  /// only the first triggers the refresh and the rest wait for the same result.
  Future<TokenRefreshResult> _tryRefreshToken() async {
    if (_refreshCompleter != null) {
      return _refreshCompleter!.future;
    }

    final completer = _refreshCompleter = Completer<TokenRefreshResult>();

    try {
      final client = _authClient;
      if (client == null || !client.isAuthenticated) {
        completer.complete(TokenRefreshResult.sessionExpired);
        return TokenRefreshResult.sessionExpired;
      }

      _logger.info('Refreshing access token...');
      await client.refreshToken();
      _logger.info('Token refreshed successfully');

      eventBus.emit<AuthEvent>(AuthTokenRefreshedEvent());
      completer.complete(TokenRefreshResult.refreshed);
      return TokenRefreshResult.refreshed;
    } catch (e) {
      final TokenRefreshResult result;
      if (e is AuthException && e.requiresLogin) {
        // The server rejected the refresh token (e.g. invalid_grant): the session is really gone.
        _logger.warning('Token refresh rejected, session expired: $e');
        clearAuthClient();
        eventBus.emit<AuthEvent>(AuthSessionExpiredEvent());
        result = TokenRefreshResult.sessionExpired;
      } else {
        // Offline, DNS failure, timeout, server error or anything unexpected: the refresh token
        // is most likely still valid, so keep the session and let the caller retry later.
        _logger.warning('Token refresh failed temporarily, keeping the session: $e');
        result = TokenRefreshResult.failedTemporarily;
      }

      completer.complete(result);
      return result;
    } finally {
      _refreshCompleter = null;
    }
  }

  /// Runs [retry] after a request got 401, once the access token has been refreshed.
  ///
  /// Throws a [RemoteAuthException] when the user is not (or no longer) signed in, and a
  /// [RemoteApiException] when the refresh failed only temporarily.
  Future<T> _retryAfterUnauthorized<T>(Future<T> Function() retry) async {
    if (!isAuthenticated) {
      throw RemoteAuthException(
        RemoteAuthFailure.notAuthenticated,
        'notAuthenticatedOrServerUnavailable'.tr,
      );
    }

    switch (await _tryRefreshToken()) {
      case TokenRefreshResult.refreshed:
        break;
      case TokenRefreshResult.sessionExpired:
        throw RemoteAuthException(
          RemoteAuthFailure.sessionExpired,
          'sessionExpiredPleaseReLogin'.tr,
        );
      case TokenRefreshResult.failedTemporarily:
        throw RemoteApiException(message: 'tokenRefreshTemporarilyFailed'.tr);
    }

    try {
      return await retry();
    } on _UnauthorizedException {
      // Still rejected with a fresh token: the account can no longer be used.
      throw RemoteAuthException(
        RemoteAuthFailure.unauthorized,
        'sessionExpiredPleaseReLogin'.tr,
      );
    }
  }

  // ============ Generic API request methods ============

  /// GET request
  Future<BaseResponse<T>> get<T>(
    String path, {
    Map<String, String>? queryParameters,
    Duration? timeout,
    T Function(dynamic)? fromJsonT,
  }) async {
    return _executeWithTokenRefresh(
      () => _doGet<T>(path,
          queryParameters: queryParameters,
          timeout: timeout,
          fromJsonT: fromJsonT),
      retryOnRefresh: () => _doGet<T>(path,
          queryParameters: queryParameters,
          timeout: timeout,
          fromJsonT: fromJsonT),
    );
  }

  Future<BaseResponse<T>> _doGet<T>(
    String path, {
    Map<String, String>? queryParameters,
    Duration? timeout,
    T Function(dynamic)? fromJsonT,
  }) async {
    final startTime = DateTime.now();
    var uri = Uri.parse('$apiBaseUrl$path');
    if (queryParameters != null && queryParameters.isNotEmpty) {
      uri = uri.replace(queryParameters: queryParameters);
    }

    final requestInfo = RequestInfo(
      method: 'GET',
      uri: uri,
      headers: jsonHeaders,
    );

    _logInterceptor.onRequest(requestInfo);

    try {
      final response = await http
          .get(uri, headers: jsonHeaders)
          .timeout(timeout ?? const Duration(seconds: 10));

      final duration = DateTime.now().difference(startTime);
      final responseInfo = ResponseInfo(
        statusCode: response.statusCode,
        headers: response.headers,
        body: response.body,
        contentLength: response.contentLength,
        duration: duration,
      );

      _logInterceptor.onResponse(requestInfo, responseInfo);

      return _handleResponse<T>(response, fromJsonT, requestInfo);
    } on _UnauthorizedException {
      rethrow;
    } on RemoteApiException {
      rethrow;
    } catch (e, stackTrace) {
      _errorInterceptor.onNetworkError(requestInfo, e, stackTrace);
      _logInterceptor.onError(requestInfo, e, stackTrace);
      throw Exception('GET request failed: $e');
    }
  }

  /// POST request
  Future<BaseResponse<T>> post<T>(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    Duration? timeout,
    T Function(dynamic)? fromJsonT,
  }) async {
    return _executeWithTokenRefresh(
      () => _doPost<T>(path,
          body: body,
          queryParameters: queryParameters,
          timeout: timeout,
          fromJsonT: fromJsonT),
      retryOnRefresh: () => _doPost<T>(path,
          body: body,
          queryParameters: queryParameters,
          timeout: timeout,
          fromJsonT: fromJsonT),
    );
  }

  Future<BaseResponse<T>> _doPost<T>(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    Duration? timeout,
    T Function(dynamic)? fromJsonT,
  }) async {
    final startTime = DateTime.now();
    var uri = Uri.parse('$apiBaseUrl$path');
    if (queryParameters != null && queryParameters.isNotEmpty) {
      uri = uri.replace(queryParameters: queryParameters);
    }

    final bodyStr = body != null ? jsonEncode(body) : null;
    final requestInfo = RequestInfo(
      method: 'POST',
      uri: uri,
      headers: jsonHeaders,
      body: bodyStr,
    );

    _logInterceptor.onRequest(requestInfo);

    try {
      final response = await http
          .post(
            uri,
            headers: jsonHeaders,
            body: bodyStr,
          )
          .timeout(timeout ?? const Duration(seconds: 30));

      final duration = DateTime.now().difference(startTime);
      final responseInfo = ResponseInfo(
        statusCode: response.statusCode,
        headers: response.headers,
        body: response.body,
        contentLength: response.contentLength,
        duration: duration,
      );

      _logInterceptor.onResponse(requestInfo, responseInfo);

      return _handleResponse<T>(response, fromJsonT, requestInfo);
    } on _UnauthorizedException {
      rethrow;
    } on RemoteApiException {
      rethrow;
    } catch (e, stackTrace) {
      _errorInterceptor.onNetworkError(requestInfo, e, stackTrace);
      _logInterceptor.onError(requestInfo, e, stackTrace);
      throw Exception('POST request failed: $e');
    }
  }

  /// PUT request
  Future<BaseResponse<T>> put<T>(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    Duration? timeout,
    T Function(dynamic)? fromJsonT,
  }) async {
    return _executeWithTokenRefresh(
      () => _doPut<T>(path,
          body: body,
          queryParameters: queryParameters,
          timeout: timeout,
          fromJsonT: fromJsonT),
      retryOnRefresh: () => _doPut<T>(path,
          body: body,
          queryParameters: queryParameters,
          timeout: timeout,
          fromJsonT: fromJsonT),
    );
  }

  Future<BaseResponse<T>> _doPut<T>(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    Duration? timeout,
    T Function(dynamic)? fromJsonT,
  }) async {
    final startTime = DateTime.now();
    var uri = Uri.parse('$apiBaseUrl$path');
    if (queryParameters != null && queryParameters.isNotEmpty) {
      uri = uri.replace(queryParameters: queryParameters);
    }

    final bodyStr = body != null ? jsonEncode(body) : null;
    final requestInfo = RequestInfo(
      method: 'PUT',
      uri: uri,
      headers: jsonHeaders,
      body: bodyStr,
    );

    _logInterceptor.onRequest(requestInfo);

    try {
      final response = await http
          .put(
            uri,
            headers: jsonHeaders,
            body: bodyStr,
          )
          .timeout(timeout ?? const Duration(seconds: 30));

      final duration = DateTime.now().difference(startTime);
      final responseInfo = ResponseInfo(
        statusCode: response.statusCode,
        headers: response.headers,
        body: response.body,
        contentLength: response.contentLength,
        duration: duration,
      );

      _logInterceptor.onResponse(requestInfo, responseInfo);

      return _handleResponse<T>(response, fromJsonT, requestInfo);
    } on _UnauthorizedException {
      rethrow;
    } on RemoteApiException {
      rethrow;
    } catch (e, stackTrace) {
      _errorInterceptor.onNetworkError(requestInfo, e, stackTrace);
      _logInterceptor.onError(requestInfo, e, stackTrace);
      throw Exception('PUT request failed: $e');
    }
  }

  /// PATCH request
  Future<BaseResponse<T>> patch<T>(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    Duration? timeout,
    T Function(dynamic)? fromJsonT,
  }) async {
    return _executeWithTokenRefresh(
      () => _doPatch<T>(path,
          body: body,
          queryParameters: queryParameters,
          timeout: timeout,
          fromJsonT: fromJsonT),
      retryOnRefresh: () => _doPatch<T>(path,
          body: body,
          queryParameters: queryParameters,
          timeout: timeout,
          fromJsonT: fromJsonT),
    );
  }

  Future<BaseResponse<T>> _doPatch<T>(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    Duration? timeout,
    T Function(dynamic)? fromJsonT,
  }) async {
    final startTime = DateTime.now();
    var uri = Uri.parse('$apiBaseUrl$path');
    if (queryParameters != null && queryParameters.isNotEmpty) {
      uri = uri.replace(queryParameters: queryParameters);
    }

    final bodyStr = body != null ? jsonEncode(body) : null;
    final requestInfo = RequestInfo(
      method: 'PATCH',
      uri: uri,
      headers: jsonHeaders,
      body: bodyStr,
    );

    _logInterceptor.onRequest(requestInfo);

    try {
      final response = await http
          .patch(
            uri,
            headers: jsonHeaders,
            body: bodyStr,
          )
          .timeout(timeout ?? const Duration(seconds: 30));

      final duration = DateTime.now().difference(startTime);
      final responseInfo = ResponseInfo(
        statusCode: response.statusCode,
        headers: response.headers,
        body: response.body,
        contentLength: response.contentLength,
        duration: duration,
      );

      _logInterceptor.onResponse(requestInfo, responseInfo);

      return _handleResponse<T>(response, fromJsonT, requestInfo);
    } on _UnauthorizedException {
      rethrow;
    } on RemoteApiException {
      rethrow;
    } catch (e, stackTrace) {
      _errorInterceptor.onNetworkError(requestInfo, e, stackTrace);
      _logInterceptor.onError(requestInfo, e, stackTrace);
      throw Exception('PATCH request failed: $e');
    }
  }

  /// DELETE request
  Future<BaseResponse<T>> delete<T>(
    String path, {
    Map<String, String>? queryParameters,
    Duration? timeout,
    T Function(dynamic)? fromJsonT,
  }) async {
    return _executeWithTokenRefresh(
      () => _doDelete<T>(path,
          queryParameters: queryParameters,
          timeout: timeout,
          fromJsonT: fromJsonT),
      retryOnRefresh: () => _doDelete<T>(path,
          queryParameters: queryParameters,
          timeout: timeout,
          fromJsonT: fromJsonT),
    );
  }

  Future<BaseResponse<T>> _doDelete<T>(
    String path, {
    Map<String, String>? queryParameters,
    Duration? timeout,
    T Function(dynamic)? fromJsonT,
  }) async {
    final startTime = DateTime.now();
    var uri = Uri.parse('$apiBaseUrl$path');
    if (queryParameters != null && queryParameters.isNotEmpty) {
      uri = uri.replace(queryParameters: queryParameters);
    }

    final requestInfo = RequestInfo(
      method: 'DELETE',
      uri: uri,
      headers: jsonHeaders,
    );

    _logInterceptor.onRequest(requestInfo);

    try {
      final response = await http
          .delete(uri, headers: jsonHeaders)
          .timeout(timeout ?? const Duration(seconds: 10));

      final duration = DateTime.now().difference(startTime);
      final responseInfo = ResponseInfo(
        statusCode: response.statusCode,
        headers: response.headers,
        body: response.body,
        contentLength: response.contentLength,
        duration: duration,
      );

      _logInterceptor.onResponse(requestInfo, responseInfo);

      return _handleResponse<T>(response, fromJsonT, requestInfo);
    } on _UnauthorizedException {
      rethrow;
    } on RemoteApiException {
      rethrow;
    } catch (e, stackTrace) {
      _errorInterceptor.onNetworkError(requestInfo, e, stackTrace);
      _logInterceptor.onError(requestInfo, e, stackTrace);
      throw Exception('DELETE request failed: $e');
    }
  }

  /// Request executor with automatic Token refresh
  ///
  /// When the first request hits 401, it automatically refreshes the token and retries.
  /// If the retried request gets 401 again, an exception is thrown directly.
  Future<BaseResponse<T>> _executeWithTokenRefresh<T>(
    Future<BaseResponse<T>> Function() execute, {
    required Future<BaseResponse<T>> Function() retryOnRefresh,
  }) async {
    try {
      return await execute();
    } on _UnauthorizedException {
      return _retryAfterUnauthorized(retryOnRefresh);
    }
  }

  /// Handle the response
  BaseResponse<T> _handleResponse<T>(
    http.Response response,
    T Function(dynamic)? fromJsonT,
    RequestInfo requestInfo,
  ) {
    if (response.statusCode >= 400) {
      _errorInterceptor.onHttpError(requestInfo, response);
      
      if (response.statusCode == 401) {
        throw _UnauthorizedException();
      }

      // The server error envelope is `{code, msg}`; older endpoints use `message`.
      Object? decodedBody;
      try {
        decodedBody = jsonDecode(response.body);
      } catch (_) {}
      throw RemoteApiException.fromResponseBody(
        httpStatus: response.statusCode,
        decodedBody: decodedBody,
        fallbackMessage: response.statusCode == 403
            ? '禁止访问'
            : '请求失败: ${response.statusCode}',
      );
    }

    if (response.body.isEmpty) {
      return BaseResponse<T>(
        code: response.statusCode,
        message: 'Success',
        data: null,
      );
    }

    try {
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final baseResponse = BaseResponse.fromJson(json, fromJsonT);
      
      if (!baseResponse.isSuccess) {
        _logger.warning('API returned a business error: code=${baseResponse.code}, message=${baseResponse.message}');
      }
      
      return baseResponse;
    } catch (e) {
      _errorInterceptor.onParseError(requestInfo, e, response.body);
      throw Exception('Failed to parse response: $e');
    }
  }

  // ============ AgentOS model list API ============

  /// Get the remote model list
  ///
  /// GET /agentos-server/modelkit/system/models
  ///
  /// The API returns the model array `[...]` directly, not wrapped as `{code, data}`.
  Future<List<RemoteModelDto>> getAgentOSModels() async {
    try {
      return await _fetchAgentOSModels();
    } on _UnauthorizedException {
      return _retryAfterUnauthorized(_fetchAgentOSModels);
    }
  }

  Future<List<RemoteModelDto>> _fetchAgentOSModels() async {
    const path = '/modelkit/system/models';
    final startTime = DateTime.now();
    final uri = Uri.parse('$apiBaseUrl$path');

    final requestInfo = RequestInfo(
      method: 'GET',
      uri: uri,
      headers: jsonHeaders,
    );

    _logInterceptor.onRequest(requestInfo);

    http.Response? response;
    try {
      response = await http
          .get(uri, headers: jsonHeaders)
          .timeout(const Duration(seconds: 10));

      final duration = DateTime.now().difference(startTime);
      final responseInfo = ResponseInfo(
        statusCode: response.statusCode,
        headers: response.headers,
        body: response.body,
        contentLength: response.contentLength,
        duration: duration,
      );

      _logInterceptor.onResponse(requestInfo, responseInfo);

      if (response.statusCode == 401) {
        throw _UnauthorizedException();
      }
      if (response.statusCode >= 400) {
        _errorInterceptor.onHttpError(requestInfo, response);
        throw Exception('Failed to fetch model list: ${response.statusCode}');
      }

      if (response.body.isEmpty) {
        return const [];
      }

      final decoded = jsonDecode(response.body);
      return RemoteModelDto.listFromResponseBody(decoded);
    } on _UnauthorizedException {
      rethrow;
    } on FormatException catch (e, stackTrace) {
      _errorInterceptor.onParseError(
        requestInfo,
        e,
        response?.body ?? '',
      );
      _logInterceptor.onError(requestInfo, e, stackTrace);
      throw Exception('Failed to parse remote model response: $e');
    } catch (e, stackTrace) {
      _errorInterceptor.onNetworkError(requestInfo, e, stackTrace);
      _logInterceptor.onError(requestInfo, e, stackTrace);
      throw Exception('GET request failed: $e');
    }
  }

  // ============ User related APIs ============

  /// Get the current user's information
  ///
  /// GET /agentos-server/api/v1/auth/user/info (OAuth2 document)
  Future<Account> getUserInfo() async {
    final response = await _executeWithTokenRefresh(
      () => _doGetOnOAuthServer<Account>(
        OAuthDefaults.userInfoPath,
        fromJsonT: (json) => Account.fromJson(json as Map<String, dynamic>),
      ),
      retryOnRefresh: () => _doGetOnOAuthServer<Account>(
        OAuthDefaults.userInfoPath,
        fromJsonT: (json) => Account.fromJson(json as Map<String, dynamic>),
      ),
    );

    if (response.isSuccess && response.data != null) {
      return response.data!;
    }
    throw Exception(
      response.message.isNotEmpty ? response.message : 'Failed to fetch user info',
    );
  }

  Future<BaseResponse<T>> _doGetOnOAuthServer<T>(
    String path, {
    Map<String, String>? queryParameters,
    Duration? timeout,
    T Function(dynamic)? fromJsonT,
  }) async {
    final startTime = DateTime.now();
    var uri = Uri.parse('$_oauthServerBaseUrl$path');
    if (queryParameters != null && queryParameters.isNotEmpty) {
      uri = uri.replace(queryParameters: queryParameters);
    }

    final requestInfo = RequestInfo(
      method: 'GET',
      uri: uri,
      headers: jsonHeaders,
    );

    _logInterceptor.onRequest(requestInfo);

    try {
      final response = await http
          .get(uri, headers: jsonHeaders)
          .timeout(timeout ?? const Duration(seconds: 10));

      final duration = DateTime.now().difference(startTime);
      final responseInfo = ResponseInfo(
        statusCode: response.statusCode,
        headers: response.headers,
        body: response.body,
        contentLength: response.contentLength,
        duration: duration,
      );

      _logInterceptor.onResponse(requestInfo, responseInfo);

      return _handleResponse<T>(response, fromJsonT, requestInfo);
    } on _UnauthorizedException {
      rethrow;
    } on RemoteApiException {
      rethrow;
    } catch (e, stackTrace) {
      _errorInterceptor.onNetworkError(requestInfo, e, stackTrace);
      _logInterceptor.onError(requestInfo, e, stackTrace);
      throw Exception('GET request failed: $e');
    }
  }
}

/// 401 unauthorized exception (internal use, triggers the token refresh flow)
class _UnauthorizedException implements Exception {
  @override
  String toString() => 'Unauthorized (401)';
}
