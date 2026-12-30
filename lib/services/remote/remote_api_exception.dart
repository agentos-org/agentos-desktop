/// Error returned by the remote AgentOS server.
///
/// Carries the HTTP status and the business code (`code` in the `R` envelope) so callers can
/// react to specific outcomes, e.g. HTTP 404 when the server does not ship a commercial feature.
class RemoteApiException implements Exception {
  /// HTTP status code of the response (null when the error is not tied to an HTTP response).
  final int? httpStatus;

  /// Business code from the response body, when present.
  final int? code;

  /// Human readable message, safe to show to the user.
  final String message;

  const RemoteApiException({
    this.httpStatus,
    this.code,
    required this.message,
  });

  /// Whether the server answered "no such resource" (feature not available on this server).
  bool get isNotFound => httpStatus == 404;

  /// Parses an error response body of the form `{code, msg|message}`.
  ///
  /// Falls back to [fallbackMessage] when the body is not JSON or has no message.
  factory RemoteApiException.fromResponseBody({
    required int httpStatus,
    required Object? decodedBody,
    required String fallbackMessage,
  }) {
    int? code;
    var message = fallbackMessage;
    if (decodedBody is Map) {
      final rawCode = decodedBody['code'];
      if (rawCode is int) {
        code = rawCode;
      } else if (rawCode is num) {
        code = rawCode.toInt();
      }
      final rawMessage = decodedBody['msg'] ?? decodedBody['message'];
      if (rawMessage is String && rawMessage.trim().isNotEmpty) {
        message = rawMessage.trim();
      }
    }
    return RemoteApiException(
      httpStatus: httpStatus,
      code: code,
      message: message,
    );
  }

  @override
  String toString() => message;
}

/// Why a remote call failed for lack of a valid login.
enum RemoteAuthFailure {
  /// Nobody is signed in, or there is no server address to talk to.
  notAuthenticated,

  /// The session was refreshed or discarded and the server no longer accepts it.
  sessionExpired,

  /// The server answered 401 even after the access token was refreshed.
  unauthorized,
}

/// A remote call could not be made, or was refused, because the user is not (or no longer)
/// signed in.
///
/// Screens use [isAuthenticationFailure] to react to it by dropping data tied to the account
/// instead of showing it next to an error message.
class RemoteAuthException implements Exception {
  /// Why the call failed.
  final RemoteAuthFailure reason;

  /// Human readable message, safe to show to the user.
  final String message;

  const RemoteAuthException(this.reason, this.message);

  @override
  String toString() => message;
}

/// Whether [error] means "the user is not signed in (any more)", as opposed to a failure of
/// the request itself such as being offline or a server error.
bool isAuthenticationFailure(Object error) => error is RemoteAuthException;

/// User-facing text for any error thrown by a remote API call.
///
/// [RemoteApiException] and [RemoteAuthException] already carry a clean message; for other
/// exceptions the `Exception: ` prefix is stripped.
String describeRemoteError(Object error) {
  if (error is RemoteApiException) return error.message;
  if (error is RemoteAuthException) return error.message;
  final text = error.toString();
  return text.startsWith('Exception: ') ? text.substring(11) : text;
}
