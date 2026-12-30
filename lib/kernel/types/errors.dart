/// AgentOS system error definitions

/// System error base class
abstract class SystemError implements Exception {
  final String message;
  final String? code;
  final dynamic cause;

  const SystemError(this.message, {this.code, this.cause});

  @override
  String toString() => 'SystemError[$code]: $message';
}

/// Driver error
class DriverError extends SystemError {
  const DriverError(super.message, {super.code, super.cause});
}

/// Service error
class ServiceError extends SystemError {
  const ServiceError(super.message, {super.code, super.cause});
}

/// App error
class AppError extends SystemError {
  const AppError(super.message, {super.code, super.cause});
}

/// Network error
class NetworkError extends SystemError {
  const NetworkError(super.message, {super.code, super.cause});
}

/// Storage error
class StorageError extends SystemError {
  const StorageError(super.message, {super.code, super.cause});
}

/// Configuration error
class ConfigError extends SystemError {
  const ConfigError(super.message, {super.code, super.cause});
}
