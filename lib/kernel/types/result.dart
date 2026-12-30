/// AgentOS core result type
/// 
/// Used to represent the result of an operation that may fail, replacing exception handling

/// Operation result wrapper
class Result<T, E> {
  final T? _value;
  final E? _error;
  final bool _isSuccess;

  const Result._success(this._value)
      : _error = null,
        _isSuccess = true;

  const Result._failure(this._error)
      : _value = null,
        _isSuccess = false;

  /// Create a success result
  static Result<T, E> success<T, E>(T value) => Result._success(value);

  /// Create a failure result
  static Result<T, E> failure<T, E>(E error) => Result._failure(error);

  /// Whether it succeeded
  bool get isSuccess => _isSuccess;

  /// Whether it failed
  bool get isFailure => !_isSuccess;

  /// Get the value (on success)
  T get value {
    if (!_isSuccess) {
      throw StateError('Cannot get value from failed result');
    }
    return _value as T;
  }

  /// Get the error (on failure)
  E get error {
    if (_isSuccess) {
      throw StateError('Cannot get error from successful result');
    }
    return _error as E;
  }

  /// Get the value or a default
  T getOrElse(T defaultValue) => _isSuccess ? _value as T : defaultValue;

  /// Get the value or null
  T? getOrNull() => _isSuccess ? _value : null;

  /// Map the success value
  Result<U, E> map<U>(U Function(T) transform) {
    if (_isSuccess) {
      return Result.success(transform(_value as T));
    }
    return Result.failure(_error as E);
  }

  /// Map the error
  Result<T, F> mapError<F>(F Function(E) transform) {
    if (_isSuccess) {
      return Result.success(_value as T);
    }
    return Result.failure(transform(_error as E));
  }

  /// Chained handling
  Result<U, E> flatMap<U>(Result<U, E> Function(T) transform) {
    if (_isSuccess) {
      return transform(_value as T);
    }
    return Result.failure(_error as E);
  }

  /// Match handling
  R when<R>({
    required R Function(T value) success,
    required R Function(E error) failure,
  }) {
    if (_isSuccess) {
      return success(_value as T);
    }
    return failure(_error as E);
  }

  @override
  String toString() {
    if (_isSuccess) {
      return 'Result.success($_value)';
    }
    return 'Result.failure($_error)';
  }
}

/// Simplified start result
class StartResult {
  final bool success;
  final String? error;
  final int? port;
  final int? pid;

  const StartResult({
    required this.success,
    this.error,
    this.port,
    this.pid,
  });

  /// Create a success result
  factory StartResult.ok({int? port, int? pid}) => StartResult(
        success: true,
        port: port,
        pid: pid,
      );

  /// Create a failure result
  factory StartResult.failed(String error) => StartResult(
        success: false,
        error: error,
      );
}
