import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'opentool_hub_client.dart';
import 'opentool_hub_skill_models.dart';

class OpenToolHubSkillClient {
  OpenToolHubSkillClient({
    required this.origin,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _client = client ?? http.Client();

  final Uri origin;
  final http.Client _client;
  final Duration timeout;

  Future<List<OpenToolHubSkillSummary>> listSkills({String? query}) async {
    final parameters = <String, String>{
      if (query?.trim().isNotEmpty == true) 'q': query!.trim(),
    };
    final value = await _getJson(
      origin.replace(
        pathSegments: const ['v1', 'skills'],
        queryParameters: parameters.isEmpty ? null : parameters,
      ),
    );
    try {
      return OpenToolHubSkillList.fromJson(value as Map<String, dynamic>).items;
    } catch (_) {
      throw const OpenToolHubException(
        'HUB_INVALID_RESPONSE',
        'OpenTool Hub returned an invalid skill list response',
      );
    }
  }

  Future<OpenToolHubSkill> getSkill(String namespace, String name) async {
    _validateName(namespace);
    _validateName(name);
    final value = await _getJson(
      origin.replace(pathSegments: ['v1', 'skills', namespace, name]),
    );
    if (value is! Map<String, dynamic>) {
      throw const OpenToolHubException(
        'HUB_INVALID_RESPONSE',
        'OpenTool Hub returned an invalid skill response',
      );
    }
    return OpenToolHubSkill.fromJson(value);
  }

  /// [downloadUrl] is the Hub-relative path from skill detail, e.g.
  /// `/v1/skills/{namespace}/{name}/versions/{version}/download`.
  Future<Uint8List> downloadSkill(String downloadUrl) async {
    final trimmed = downloadUrl.trim();
    if (trimmed.isEmpty) {
      throw const OpenToolHubException(
        'INVALID_REFERENCE',
        'Skill download URL is empty',
      );
    }
    final uri = _resolveDownloadUri(trimmed);
    try {
      final response = await _client
          .get(uri, headers: const {'accept': 'application/zip'})
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        Object? decoded;
        try {
          decoded = jsonDecode(response.body);
        } catch (_) {
          decoded = null;
        }
        final error = decoded is Map<String, dynamic> ? decoded['error'] : null;
        final body = error is Map<String, dynamic> ? error : null;
        throw OpenToolHubException(
          body?['code'] is String ? body!['code'] as String : 'HUB_UNAVAILABLE',
          body?['message'] is String
              ? body!['message'] as String
              : 'OpenTool Hub skill download failed',
          statusCode: response.statusCode,
        );
      }
      return Uint8List.fromList(response.bodyBytes);
    } on OpenToolHubException {
      rethrow;
    } catch (_) {
      throw const OpenToolHubException(
        'HUB_UNAVAILABLE',
        'OpenTool Hub is unavailable',
      );
    }
  }

  Uri _resolveDownloadUri(String downloadUrl) {
    final parsed = Uri.parse(downloadUrl);
    if (parsed.hasScheme) return parsed;
    return origin.resolve(downloadUrl);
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
