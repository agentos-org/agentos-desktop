/// Auth event definitions
///
/// Provides the event types for auth state changes such as login/logout, used for cross-module notification.

/// Auth event base class
abstract class AuthEvent {
  final DateTime timestamp;

  AuthEvent() : timestamp = DateTime.now();
}

/// Login success event
class AuthLoginEvent extends AuthEvent {}

/// Logout event
class AuthLogoutEvent extends AuthEvent {}

/// Token refreshed event
class AuthTokenRefreshedEvent extends AuthEvent {}

/// Session expired event (token refresh failed, login is required again)
class AuthSessionExpiredEvent extends AuthEvent {}

