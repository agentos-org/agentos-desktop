import 'dart:async';

import 'package:mcp_dart/mcp_dart.dart';

import '../opentool/npx_launcher.dart';
import '../opentool/opentool_hub_mcp_models.dart';
import 'mcp_attached_stdio_transport.dart';
import 'mcp_instance_registry.dart';
import 'mcp_instance_secrets.dart';
import 'mcp_probe_result.dart';

typedef McpSupervisorProbeOverride =
    Future<McpProbeResult> Function({
      required McpHubInstanceRecord record,
      required OpenToolHubMcp hubDetail,
    });

/// Lightweight MCP client used only for Hub instance probe (not LiteAgent).
class McpSupervisor {
  McpSupervisor({NpxLauncher? launcher})
    : _launcher = launcher ?? const NpxLauncher();

  final NpxLauncher _launcher;

  /// Set in tests to avoid real network or child processes.
  static McpSupervisorProbeOverride? debugProbeOverride;

  McpClient? _client;
  Transport? _transport;

  static const _probeTimeout = Duration(seconds: 90);

  static const _clientInfo = Implementation(
    name: 'agentos-desktop-opentool',
    version: '1.0.0',
  );

  Future<void> stop() async {
    final client = _client;
    final transport = _transport;
    _client = null;
    _transport = null;
    if (client != null) {
      try {
        await client.close();
      } catch (_) {}
    } else if (transport != null) {
      try {
        await transport.close();
      } catch (_) {}
    }
  }

  Future<McpProbeResult> probe({
    required McpHubInstanceRecord instance,
    required OpenToolHubMcp hubDetail,
  }) async {
    final override = debugProbeOverride;
    if (override != null) {
      return override(record: instance, hubDetail: hubDetail);
    }
    await stop();
    switch (instance.connectionKind) {
      case 'stdio':
        return _probeStdio(instance: instance, hubDetail: hubDetail);
      case 'http':
        return _probeHttp(instance: instance, hubDetail: hubDetail);
      default:
        return const McpProbeResult.failed('Unsupported connection kind');
    }
  }

  Future<McpProbeResult> _probeStdio({
    required McpHubInstanceRecord instance,
    required OpenToolHubMcp hubDetail,
  }) async {
    final pkg = hubDetail.stdioPackage;
    if (pkg == null) {
      return const McpProbeResult.failed('Missing stdio package metadata');
    }
    if (pkg.npmLaunchArg.isEmpty) {
      return const McpProbeResult.failed('Missing npm package identifier');
    }
    try {
      final env = await _stdioEnvironment(
        instanceId: instance.id,
        variableNames: pkg.environmentVariables,
      );
      final argv = buildNpxInstallArgv(pkg);
      final child = await _launcher.startNpxForMcpJobProbe(
        argv,
        environment: env,
      );
      final transport = McpAttachedStdioTransport(child);
      _transport = transport;
      return await _runHandshake(transport);
    } catch (error) {
      return McpProbeResult.failed('$error');
    } finally {
      await stop();
    }
  }

  Future<McpProbeResult> _probeHttp({
    required McpHubInstanceRecord instance,
    required OpenToolHubMcp hubDetail,
  }) async {
    final remote = hubDetail.httpRemote;
    if (remote == null) {
      return const McpProbeResult.failed('Missing HTTP remote metadata');
    }
    final urlText = remote.url.trim();
    if (urlText.isEmpty) {
      return const McpProbeResult.failed('Missing HTTP URL');
    }
    Uri url;
    try {
      url = Uri.parse(urlText);
    } catch (_) {
      return const McpProbeResult.failed('Invalid HTTP URL');
    }
    try {
      final headers = await _httpHeaders(
        instanceId: instance.id,
        remote: remote,
      );
      final transport = StreamableHttpClientTransport(
        url,
        opts: StreamableHttpClientTransportOptions(
          requestInit: headers.isEmpty ? null : {'headers': headers},
        ),
      );
      _transport = transport;
      return await _runHandshake(transport);
    } on UnauthorizedError catch (error) {
      return McpProbeResult.needsCredentials(message: error.message);
    } catch (error) {
      return McpProbeResult.failed('$error');
    } finally {
      await stop();
    }
  }

  Future<McpProbeResult> _runHandshake(Transport transport) async {
    final client = McpClient(
      _clientInfo,
      options: const McpClientOptions(
        capabilities: ClientCapabilities(),
      ),
    );
    _client = client;
    await client.connect(transport).timeout(_probeTimeout);
    final tools = await client.listTools().timeout(_probeTimeout);
    final names = tools.tools.map((tool) => tool.name).toList()..sort();
    return McpProbeResult.connected(toolNames: names);
  }

  static List<String> buildNpxInstallArgv(OpenToolHubMcpPackage pkg) {
    final launch = pkg.npmLaunchArg;
    return ['npx', '-y', launch, ...pkg.args];
  }

  static Future<Map<String, String>> _stdioEnvironment({
    required String instanceId,
    required List<String> variableNames,
  }) async {
    final env = <String, String>{};
    for (final name in variableNames) {
      final value = await McpInstanceSecrets.read(
        instanceId: instanceId,
        secretName: name,
      );
      if (value != null && value.isNotEmpty) {
        env[name] = value;
      }
    }
    return env;
  }

  static Future<Map<String, String>> _httpHeaders({
    required String instanceId,
    required OpenToolHubMcpRemote remote,
  }) async {
    if (remote.auth != 'api-key' || remote.headerInputs.isEmpty) {
      return const {};
    }
    final headers = <String, String>{};
    for (final entry in remote.headerInputs.entries) {
      final secretName = entry.value;
      if (secretName.isEmpty) continue;
      final value = await McpInstanceSecrets.read(
        instanceId: instanceId,
        secretName: secretName,
      );
      if (value != null && value.isNotEmpty) {
        headers[entry.key] = value;
      }
    }
    return headers;
  }
}

/// Minimal instance view for supervisor (decoupled from registry UI type).
class McpHubInstanceRecord {
  const McpHubInstanceRecord({
    required this.id,
    required this.hubRef,
    required this.connectionKind,
    required this.configRevision,
  });

  final String id;
  final String hubRef;
  final String connectionKind;
  final int configRevision;

  factory McpHubInstanceRecord.fromRegistry(McpHubInstance instance) =>
      McpHubInstanceRecord(
        id: instance.id,
        hubRef: instance.hubRef,
        connectionKind: instance.connectionKind,
        configRevision: instance.configRevision,
      );
}