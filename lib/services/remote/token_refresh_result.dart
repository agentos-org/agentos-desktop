/// Outcome of refreshing the OAuth2 access token.
///
/// The distinction matters: a network blip must not log the user out, while a refresh token the
/// server rejected really means the session is gone.
enum TokenRefreshResult {
  /// A new access token (and rotated refresh token) was obtained and persisted.
  refreshed,

  /// The refresh could not be completed right now (offline, DNS failure, timeout, server error).
  /// The session is kept and the refresh should be retried later.
  failedTemporarily,

  /// There is no usable session: the server rejected the refresh token or nothing is signed in.
  /// The user has to sign in again.
  sessionExpired,
}
