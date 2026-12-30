import 'dart:convert';

import 'package:http/http.dart' as http;

import 'opentool_hub_models.dart';

class OpenToolHubException implements Exception {
  const OpenToolHubException(this.code, this.message, {this.statusCode});

  final String code;
  final String message;
  final int? statusCode;

  @override
  String toString() => '$code: $message';
}

class OpenToolHubClient {
  OpenToolHubClient({
    required this.origin,
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client ?? http.Client();

  final Uri origin;
  final http.Client _client;
  final Duration timeout;

  Future<OpenToolHubCatalog> listTools({
    String? query,
    String? category,
    String? os,
    String? arch,
    int page = 1,
    int pageSize = 20,
  }) async {
    final parameters = <String, String>{
      if (query?.trim().isNotEmpty == true) 'q': query!.trim(),
      if (category?.trim().isNotEmpty == true) 'category': category!.trim(),
      if (os?.trim().isNotEmpty == true) 'os': os!.trim(),
      if (arch?.trim().isNotEmpty == true) 'arch': arch!.trim(),
      'page': '$page',
      'pageSize': '$pageSize',
    };
    final value = await _get(
      origin.replace(
        pathSegments: const ['v1', 'tools'],
        queryParameters: parameters,
      ),
    );
    try {
      return OpenToolHubCatalog.fromJson(value as Map<String, dynamic>);
    } catch (_) {
      throw const OpenToolHubException(
        'HUB_INVALID_RESPONSE',
        'OpenTool Hub returned an invalid catalog response',
      );
    }
  }

  Future<List<OpenToolHubCategory>> listCategories({
    required String locale,
  }) async {
    final normalizedLocale = locale == 'zh-CN' ? 'zh-CN' : 'en';
    final value = await _get(
      origin.replace(
        pathSegments: const ['v1', 'categories'],
        queryParameters: {'locale': normalizedLocale},
      ),
    );
    try {
      return OpenToolHubCategoryList.fromJson(
        value as Map<String, dynamic>,
      ).items;
    } catch (_) {
      throw const OpenToolHubException(
        'HUB_INVALID_RESPONSE',
        'OpenTool Hub returned an invalid category response',
      );
    }
  }

  Future<OpenToolHubTool> getTool(String namespace, String name) async {
    _validateName(namespace);
    _validateName(name);
    final value = await _get(
      origin.replace(pathSegments: ['v1', 'tools', namespace, name]),
    );
    if (value is! Map<String, dynamic>) {
      throw const OpenToolHubException(
        'HUB_INVALID_RESPONSE',
        'OpenTool Hub returned an invalid Tool response',
      );
    }
    return OpenToolHubTool.fromJson(value);
  }

  Future<Object?> _get(Uri uri) async {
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
