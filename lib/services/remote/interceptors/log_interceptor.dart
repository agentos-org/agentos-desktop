import 'dart:convert';
import 'package:logging/logging.dart';

/// Request information
class RequestInfo {
  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final String? body;

  RequestInfo({
    required this.method,
    required this.uri,
    required this.headers,
    this.body,
  });
}

/// Response information
class ResponseInfo {
  final int statusCode;
  final Map<String, String> headers;
  final String body;
  final int? contentLength;
  final Duration duration;

  ResponseInfo({
    required this.statusCode,
    required this.headers,
    required this.body,
    this.contentLength,
    required this.duration,
  });
}

/// Log interceptor
/// 
/// Used to print detailed request and response logs
class LogInterceptor {
  final Logger logger;
  final bool logRequestHeaders;
  final bool logResponseHeaders;
  final bool logRequestBody;
  final bool logResponseBody;
  /// Maximum log body length; no truncation when null
  final int? maxBodyLength;

  LogInterceptor({
    required this.logger,
    this.logRequestHeaders = true,
    this.logResponseHeaders = false,
    this.logRequestBody = true,
    this.logResponseBody = true,
    this.maxBodyLength,
  });

  /// Intercept the request
  void onRequest(RequestInfo request) {
    final buffer = StringBuffer();
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    buffer.writeln('➤ ${request.method} ${request.uri}');
    
    if (logRequestHeaders && request.headers.isNotEmpty) {
      buffer.writeln('➤ Headers:');
      request.headers.forEach((key, value) {
        // Hide sensitive information
        if (key.toLowerCase() == 'authorization') {
          final token = value.length > 20 
              ? '${value.substring(0, 20)}...' 
              : value;
          buffer.writeln('  $key: $token');
        } else {
          buffer.writeln('  $key: $value');
        }
      });
    }
    
    if (logRequestBody && request.body != null && request.body!.isNotEmpty) {
      buffer.writeln('➤ Body:');
      final bodyStr = request.body!;
      if (maxBodyLength != null && bodyStr.length > maxBodyLength!) {
        buffer.writeln('  ${bodyStr.substring(0, maxBodyLength!)}...');
        buffer.writeln('  [Body length: ${bodyStr.length} chars, truncated]');
      } else {
        // Try to format as JSON
        try {
          final json = jsonDecode(bodyStr);
          final formatted = const JsonEncoder.withIndent('  ').convert(json);
          buffer.writeln('  $formatted');
        } catch (_) {
          buffer.writeln('  $bodyStr');
        }
      }
    }
    
    logger.info(buffer.toString());
  }

  /// Written to the log instead of a response body that carries a credential.
  static const String redactedBodyPlaceholder = '[redacted]';

  /// Whether the response of [request] contains a credential: creating an API key of a benefit
  /// card (`POST .../benefit-cards/{id}/api-keys`) answers with the full key. Listing the keys
  /// (`GET` on the same path) only returns masked previews and is logged as usual.
  static bool _carriesSecret(RequestInfo request) =>
      request.method == 'POST' && request.uri.path.endsWith('/api-keys');

  /// Intercept the response
  void onResponse(RequestInfo request, ResponseInfo response) {
    final buffer = StringBuffer();
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    buffer.writeln('✓ ${request.method} ${request.uri}');
    buffer.writeln('✓ Status: ${response.statusCode}');
    buffer.writeln('✓ Duration: ${response.duration.inMilliseconds}ms');
    
    if (response.contentLength != null) {
      buffer.writeln('✓ Content-Length: ${response.contentLength} bytes');
    }
    
    if (logResponseHeaders && response.headers.isNotEmpty) {
      buffer.writeln('✓ Response Headers:');
      response.headers.forEach((key, value) {
        buffer.writeln('  $key: $value');
      });
    }
    
    if (logResponseBody && response.body.isNotEmpty) {
      buffer.writeln('✓ Response Body:');
      final bodyStr = response.body;
      if (_carriesSecret(request)) {
        // The body holds a credential that is shown to the user only once; keep it out of the log.
        buffer.writeln('  $redactedBodyPlaceholder');
      } else if (maxBodyLength != null && bodyStr.length > maxBodyLength!) {
        buffer.writeln('  ${bodyStr.substring(0, maxBodyLength!)}...');
        buffer.writeln('  [Body length: ${bodyStr.length} chars, truncated]');
      } else {
        // Try to format as JSON
        try {
          final json = jsonDecode(bodyStr);
          final formatted = const JsonEncoder.withIndent('  ').convert(json);
          buffer.writeln('  $formatted');
        } catch (_) {
          buffer.writeln('  $bodyStr');
        }
      }
    }
    
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    logger.info(buffer.toString());
  }

  /// Intercept the error
  void onError(RequestInfo request, Object error, [StackTrace? stackTrace]) {
    final buffer = StringBuffer();
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    buffer.writeln('✗ ${request.method} ${request.uri}');
    buffer.writeln('✗ Error: $error');
    if (stackTrace != null) {
      buffer.writeln('✗ StackTrace:');
      buffer.writeln('  $stackTrace');
    }
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    logger.severe(buffer.toString());
  }
}
