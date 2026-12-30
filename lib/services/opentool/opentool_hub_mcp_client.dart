import 'dart:convert';

import 'package:http/http.dart' as http;

import 'opentool_hub_client.dart';
import 'opentool_hub_mcp_models.dart';

class OpenToolHubMcpClient {
  OpenToolHubMcpClient({
    required this.origin,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _client = client ?? http.Client();

  final Uri origin;
  final http.Client _client;
  final Duration timeout;

  Future<List<OpenToolHubMcpSummary>> listMcps({String? query}) async {
    final parameters = <String, String>{
      if (query?.trim().isNotEmpty == true) 'q': query!.trim(),
    };
    final value = await _getJson(
      origin.replace(
        pathSegments: const ['v1', 'mcp'],
        queryParameters: parameters.isEmpty ? null : parameters,
      ),
    );
    try {
      return OpenToolHubMcpList.fromJson(value as Map<String, dynamic>).items;
    } catch (_) {
      throw const OpenToolHubException(
        'HUB_INVALID_RESPONSE',
        'OpenTool Hub returned an invalid MCP list response',
      );
    }
  }

  Future<OpenToolHubMcp> getMcp(String namespace, String name) async {
    _validateName(namespace);
    _validateName(name);
    final value = await _getJson(
      origin.replace(pathSegments: ['v1', 'mcp', namespace, name]),
    );
    if (value is! Map<String, dynamic>) {
      throw const OpenToolHubException(
        'HUB_INVALID_RESPONSE',
        'OpenTool Hub returned an invalid MCP response',
      );
    }
    return OpenToolHubMcp.fromJson(value);
  }

  Future<Object?> _getJson(Uri uri) async {
    try {
      final response = await _client
          .get(uri, headers: const {'accept': 'application/json'})
          .timeout(timeout);
      final Object? decoded;
      try {
        decoded = jsonDecode(response.body);
      } catch (_) {
        throw OpenToolHubException(
          'HUB_INVALID_RESPONSE',
          'OpenTool Hub returned invalid JSON',
          statusCode: response.statusCode,
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final error = decoded is Map<String, dynamic> ? decoded['error'] : null;
        final body = error is Map<String, dynamic> ? error : null;
        throw OpenToolHubException(
          body?['code'] is String ? body!['code'] as String : 'HUB_UNAVAILABLE',
          body?['message'] is String
              ? body!['message'] as String
              : 'OpenTool Hub request failed',
          statusCode: response.statusCode,
        );
      }
      return decoded;
    } on OpenToolHubException {
      rethrow;
    } catch (_) {
      throw const OpenToolHubException(
        'HUB_UNAVAILABLE',
        'OpenTool Hub is unavailable',
      );
    }
  }

  static void _validateName(String value) {
    if (!RegExp(r'^[a-z0-9]+(?:[._-][a-z0-9]+)*$').hasMatch(value)) {
      throw const OpenToolHubException(
        'INVALID_REFERENCE',
        'Invalid OpenTool namespace or name',
      );
    }
  }

  void close() => _client.close();
}
