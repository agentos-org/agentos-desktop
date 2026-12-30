import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'log_interceptor.dart';

/// Error interceptor
/// 
/// Used to handle and log API request errors
class ErrorInterceptor {
  final Logger logger;

  ErrorInterceptor({required this.logger});

  /// Handle HTTP error responses
  void onHttpError(RequestInfo request, http.Response response) {
    final buffer = StringBuffer();
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    buffer.writeln('✗ HTTP Error: ${request.method} ${request.uri}');
    buffer.writeln('✗ Status Code: ${response.statusCode}');
    
    // Provide different error messages by status code
    String errorType;
    Level logLevel;
    
    switch (response.statusCode) {
      case 400:
        errorType = 'Bad Request - invalid request parameters';
        logLevel = Level.WARNING;
        break;
      case 401:
        errorType = 'Unauthorized - login required';
        logLevel = Level.WARNING;
        break;
      case 403:
        errorType = 'Forbidden - access denied';
        logLevel = Level.WARNING;
        break;
      case 404:
        errorType = 'Not Found - resource does not exist';
        logLevel = Level.WARNING;
        break;
      case 422:
        errorType = 'Unprocessable Entity - request validation failed';
        logLevel = Level.WARNING;
        break;
      case 500:
        errorType = 'Internal Server Error - server internal error';
        logLevel = Level.SEVERE;
        break;
      case 502:
        errorType = 'Bad Gateway - gateway error';
        logLevel = Level.SEVERE;
        break;
      case 503:
        errorType = 'Service Unavailable - service unavailable';
        logLevel = Level.SEVERE;
        break;
      default:
        errorType = 'HTTP Error - unknown error';
        logLevel = Level.WARNING;
    }
    
    buffer.writeln('✗ Error Type: $errorType');
    
    // Try to parse the error response body
    if (response.body.isNotEmpty) {
      try {
        final errorData = jsonDecode(response.body);
        if (errorData is Map<String, dynamic>) {
          final message = errorData['message'] as String?;
          final code = errorData['code'];
          if (message != null) {
            buffer.writeln('✗ Message: $message');
          }
          if (code != null) {
            buffer.writeln('✗ Code: $code');
          }
          
          // If there is detailed error information
          if (errorData.containsKey('errors') && errorData['errors'] is Map) {
            buffer.writeln('✗ Details:');
            (errorData['errors'] as Map).forEach((key, value) {
              buffer.writeln('  $key: $value');
            });
          }
        } else {
          buffer.writeln('✗ Response: ${response.body.substring(0, response.body.length > 500 ? 500 : response.body.length)}');
        }
      } catch (_) {
        buffer.writeln('✗ Response: ${response.body.substring(0, response.body.length > 500 ? 500 : response.body.length)}');
      }
    }
    
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    
    // Log by log level
    if (logLevel == Level.SEVERE) {
      logger.severe(buffer.toString());
    } else {
      logger.warning(buffer.toString());
    }
  }

  /// Handle network errors
  void onNetworkError(RequestInfo request, Object error, [StackTrace? stackTrace]) {
    final buffer = StringBuffer();
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    buffer.writeln('✗ Network Error: ${request.method} ${request.uri}');
    buffer.writeln('✗ Error: $error');
    
    // Provide a more detailed explanation by error type
    final errorStr = error.toString().toLowerCase();
    if (errorStr.contains('timeout')) {
      buffer.writeln('✗ Type: Request timeout');
      buffer.writeln('✗ Suggestion: Check the network connection or increase the timeout');
    } else if (errorStr.contains('connection') || errorStr.contains('socket')) {
      buffer.writeln('✗ Type: Connection error');
      buffer.writeln('✗ Suggestion: Check the server address and network connection');
    } else if (errorStr.contains('ssl') || errorStr.contains('certificate')) {
      buffer.writeln('✗ Type: SSL/TLS certificate error');
      buffer.writeln('✗ Suggestion: Check the server certificate configuration');
    } else {
      buffer.writeln('✗ Type: Network error');
    }
    
    if (stackTrace != null) {
      buffer.writeln('✗ StackTrace:');
      // Show only the first 10 lines of the stack trace
      final stackLines = stackTrace.toString().split('\n');
      for (var i = 0; i < stackLines.length && i < 10; i++) {
        buffer.writeln('  ${stackLines[i]}');
      }
      if (stackLines.length > 10) {
        buffer.writeln('  ... (${stackLines.length - 10} more lines)');
      }
    }
    
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    logger.severe(buffer.toString());
  }

  /// Handle parse errors
  void onParseError(RequestInfo request, Object error, String responseBody) {
    final buffer = StringBuffer();
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    buffer.writeln('✗ Parse Error: ${request.method} ${request.uri}');
    buffer.writeln('✗ Error: $error');
    buffer.writeln('✗ Response Body (first 500 chars):');
    buffer.writeln('  ${responseBody.substring(0, responseBody.length > 500 ? 500 : responseBody.length)}');
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    logger.severe(buffer.toString());
  }
}
