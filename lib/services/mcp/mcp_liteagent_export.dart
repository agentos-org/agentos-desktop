import 'dart:convert';

import '../../apps/liteagent/models/agent_model.dart';
import '../opentool/opentool_hub_mcp_models.dart';
import 'mcp_instance_registry.dart';

/// Builds [OpenSpecConfig] entries for LiteAgent from Hub MCP + local instance.
abstract final class McpLiteAgentExport {
  static OpenSpecConfig? buildOpenSpec({
    required OpenToolHubMcp hubDetail,
    required McpHubInstance instance,
  }) {
    if (instance.hubRef != hubDetail.identity) return null;
    return switch (instance.connectionKind) {
      'stdio' => _buildStdio(hubDetail),
      'http' => _buildHttp(hubDetail),
      _ => null,
    };
  }

  static OpenSpecConfig? _buildStdio(OpenToolHubMcp hubDetail) {
    final snippet = hubDetail.cursorConfigFor(kind: 'stdio');
    if (snippet == null || snippet.trim().isEmpty) return null;
    return OpenSpecConfig(
      openSpec: snippet.trim(),
      protocol: Protocol.mcpStdio,
    );
  }

  static OpenSpecConfig? _buildHttp(OpenToolHubMcp hubDetail) {
    final remote = hubDetail.httpRemote;
    final url = remote?.url.trim() ?? '';
    if (url.isEmpty) return null;
    final openSpec = jsonEncode({'name': hubDetail.identity});
    return OpenSpecConfig(
      openSpec: openSpec,
      protocol: Protocol.mcpHttp,
      serverUrl: url,
    );
  }

  /// Returns false if any stored secret value appears in exported JSON.
  static bool openSpecLeaksSecretValues({
    required OpenSpecConfig config,
    required Iterable<String> secretValues,
  }) {
    final blob = '${config.openSpec}\n${config.serverUrl ?? ''}';
    for (final value in secretValues) {
      final trimmed = value.trim();
      if (trimmed.length < 4) continue;
      if (blob.contains(trimmed)) return true;
    }
    return false;
  }

  static bool agentAlreadyHasSpec(
    List<OpenSpecConfig>? existing,
    OpenSpecConfig candidate,
  ) {
    if (existing == null || existing.isEmpty) return false;
    return existing.any((item) => _sameExport(item, candidate));
  }

  static bool _sameExport(OpenSpecConfig a, OpenSpecConfig b) {
    if (a.protocol != b.protocol) return false;
    if (a.openSpec.trim() != b.openSpec.trim()) return false;
    if (a.protocol == Protocol.mcpHttp) {
      return (a.serverUrl ?? '').trim() == (b.serverUrl ?? '').trim();
    }
    return true;
  }

  static List<OpenSpecConfig> appendToAgent(
    List<OpenSpecConfig>? existing,
    OpenSpecConfig candidate,
  ) {
    final list = existing != null ? List<OpenSpecConfig>.from(existing) : <OpenSpecConfig>[];
    if (!agentAlreadyHasSpec(list, candidate)) {
      list.add(candidate);
    }
    return list;
  }
}